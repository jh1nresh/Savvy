import Foundation
import ZIPFoundation

enum GoogleTakeoutImportError: LocalizedError {
    case unsupportedFile
    case unreadableFile
    case emptyImport

    var errorDescription: String? {
        switch self {
        case .unsupportedFile:
            return "Choose a .zip, .csv, .json, .geojson, or .kml export from Google Takeout."
        case .unreadableFile:
            return "Savvy could not read this file."
        case .emptyImport:
            return "No places were found in this export."
        }
    }
}

/// Bulk importer for user-selected Google Takeout exports.
/// Do not route Google Maps saved-list share links through this service.
final class GoogleTakeoutImportService {
    static let shared = GoogleTakeoutImportService()
    static let maxInnerFileBytes = 15_000_000
    static let maxTotalExtractedBytes = 50_000_000

    // Exact entity pin (`!3d!4d`) or explicit coordinate query (`?q=lat,lng`) only; never treat viewport `@lat,lng,zoom` as a place pin.
    private static let coordPatterns: [NSRegularExpression] = [
        #"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)"#,
        #"[?&](?:q|query)=(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)(?:&|$)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let placeSlugRegex = try? NSRegularExpression(pattern: #"(?i)/maps/place/([^/?#]+)"#)
    private static let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s<>"]+"#)
    private static let htmlTagRegex = try? NSRegularExpression(pattern: #"(?is)<[^>]+>"#)
    private static let whitespaceRegex = try? NSRegularExpression(pattern: #"\s+"#)

    func parse(fileAt url: URL) async throws -> GoogleTakeoutImportResult {
        let fileName = url.lastPathComponent
        let entries = try readableEntries(from: url)
        var drafts: [ImportedPlaceDraft] = []

        for entry in entries {
            drafts.append(contentsOf: parse(data: entry.data, fileName: entry.fileName))
        }

        let deduped = deduplicate(drafts)
        guard !deduped.isEmpty else { throw GoogleTakeoutImportError.emptyImport }
        return GoogleTakeoutImportResult(fileName: fileName, parsedAt: Date(), drafts: deduped)
    }

    private func readableEntries(from url: URL) throws -> [(fileName: String, data: Data)] {
        let ext = url.pathExtension.lowercased()

        if ext == "zip" {
            guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil) else {
                throw GoogleTakeoutImportError.unreadableFile
            }

            var entries: [(String, Data)] = []
            var totalExtracted = 0
            for entry in archive where entry.type == .file && isSupportedInnerFile(entry.path) {
                guard entry.uncompressedSize <= UInt64(Self.maxInnerFileBytes),
                      totalExtracted < Self.maxTotalExtractedBytes else {
                    continue
                }
                let remaining = Self.maxTotalExtractedBytes - totalExtracted
                let entryLimit = min(Self.maxInnerFileBytes, remaining)
                var data = Data()
                var overflowed = false
                _ = try? archive.extract(entry) { chunk in
                    guard !overflowed else { return }
                    if data.count + chunk.count > entryLimit {
                        overflowed = true
                        return
                    }
                    data.append(chunk)
                }
                guard !overflowed, !data.isEmpty else { continue }
                totalExtracted += data.count
                entries.append((entry.path, data))
            }
            return entries
        }

        guard isSupportedInnerFile(url.lastPathComponent) else {
            throw GoogleTakeoutImportError.unsupportedFile
        }

        return [(url.lastPathComponent, try Data(contentsOf: url))]
    }

    private func isSupportedInnerFile(_ path: String) -> Bool {
        let base = URL(fileURLWithPath: path).lastPathComponent
        if base.hasPrefix("._") || path.contains("__MACOSX/") { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["json", "geojson", "kml", "csv"].contains(ext)
    }

    private func parse(data: Data, fileName: String) -> [ImportedPlaceDraft] {
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        switch ext {
        case "geojson":
            return parseGeoJSON(data: data, fileName: fileName)
        case "json":
            return parseJSON(data: data, fileName: fileName)
        case "kml":
            return parseKML(data: data, fileName: fileName)
        case "csv":
            return parseCSV(data: data, fileName: fileName)
        default:
            return []
        }
    }

    private func parseGeoJSON(data: Data, fileName: String) -> [ImportedPlaceDraft] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        return parseGeoJSONObject(object, fileName: fileName, sourceFormat: "geojson")
    }

    private func parseJSON(data: Data, fileName: String) -> [ImportedPlaceDraft] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }

        if let dict = object as? [String: Any],
           let type = string(in: dict, keys: ["type"]),
           type.lowercased() == "featurecollection" {
            return parseGeoJSONObject(dict, fileName: fileName, sourceFormat: "geojson")
        }

        var objects: [[String: Any]] = []
        collectJSONObjectCandidates(object, into: &objects)
        return objects.compactMap { draft(from: $0, fileName: fileName, sourceFormat: "json") }
    }

    private func parseGeoJSONObject(_ object: Any, fileName: String, sourceFormat: String) -> [ImportedPlaceDraft] {
        guard let dict = object as? [String: Any] else { return [] }
        let features = dict["features"] as? [[String: Any]] ?? []

        return features.compactMap { feature in
            let properties = feature["properties"] as? [String: Any] ?? [:]
            let geometry = feature["geometry"] as? [String: Any]
            let coordinates = geometry?["coordinates"] as? [Any]

            let longitude = coordinates?.first.flatMap(doubleValue)
            let latitude = coordinates?.dropFirst().first.flatMap(doubleValue)

            let merged = properties.merging([
                "latitude": latitude as Any,
                "longitude": longitude as Any,
            ]) { current, _ in current }

            return draft(from: merged, fileName: fileName, sourceFormat: sourceFormat)
        }
    }

    private func parseKML(data: Data, fileName: String) -> [ImportedPlaceDraft] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }

        let placemarkPattern = #"(?is)<Placemark\b[^>]*>(.*?)</Placemark>"#
        let placemarks = regexMatches(in: xml, pattern: placemarkPattern)

        return placemarks.compactMap { placemark in
            let name = firstCapture(in: placemark, pattern: #"(?is)<name\b[^>]*>(.*?)</name>"#)
            let description = firstCapture(in: placemark, pattern: #"(?is)<description\b[^>]*>(.*?)</description>"#)
            let coordinates = firstCapture(in: placemark, pattern: #"(?is)<coordinates\b[^>]*>(.*?)</coordinates>"#)
            let parts = coordinates?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: ",")
                .map(String.init)

            let longitude = parts?.first.flatMap(Double.init)
            let latitude = parts?.dropFirst().first.flatMap(Double.init)
            let title = cleanText(name ?? "").nilIfEmpty ?? "Untitled place"
            let cleanedDescription = cleanText(description ?? "")

            return makeDraft(
                name: title,
                address: cleanedDescription,
                latitude: latitude,
                longitude: longitude,
                sourceURL: googleMapsURL(from: cleanedDescription),
                sourceFile: fileName,
                sourceFormat: "kml",
                rawSnippet: cleanedDescription
            )
        }
    }

    private func collectJSONObjectCandidates(_ object: Any, into candidates: inout [[String: Any]]) {
        if let dict = object as? [String: Any] {
            if looksLikePlace(dict) {
                candidates.append(dict)
            }
            for value in dict.values {
                collectJSONObjectCandidates(value, into: &candidates)
            }
        } else if let array = object as? [Any] {
            for value in array {
                collectJSONObjectCandidates(value, into: &candidates)
            }
        }
    }

    private func looksLikePlace(_ dict: [String: Any]) -> Bool {
        let hasName = string(in: dict, keys: ["name", "title", "Name", "Title"])?.nilIfEmpty != nil
        let hasCoordinates = coordinatePair(in: dict) != nil
        let hasAddress = string(in: dict, keys: ["address", "Address", "location", "Location"])?.nilIfEmpty != nil
        let hasMapsURL = string(in: dict, keys: ["url", "URL", "googleMapsUrl", "Google Maps URL"]).flatMap(googleMapsURL(from:)) != nil
        return hasName && (hasCoordinates || hasAddress || hasMapsURL)
    }

    private func draft(from dict: [String: Any], fileName: String, sourceFormat: String) -> ImportedPlaceDraft? {
        let name = string(in: dict, keys: ["name", "title", "Name", "Title", "place_name", "placeName"])
            ?? string(in: dict, keys: ["Location", "location"])
            ?? "Untitled place"

        let address = string(in: dict, keys: ["address", "Address", "formatted_address", "formattedAddress", "Location", "location"]) ?? ""
        let coordinates = coordinatePair(in: dict)
        let sourceURL = string(in: dict, keys: ["url", "URL", "googleMapsUrl", "Google Maps URL", "mapsUrl"])
            .flatMap(googleMapsURL(from:))
            ?? googleMapsURL(from: address)

        return makeDraft(
            name: cleanText(name),
            address: cleanText(address),
            latitude: coordinates?.latitude,
            longitude: coordinates?.longitude,
            sourceURL: sourceURL,
            sourceFile: fileName,
            sourceFormat: sourceFormat,
            rawSnippet: rawSnippet(from: dict)
        )
    }

    private func parseCSV(data: Data, fileName: String) -> [ImportedPlaceDraft] {
        guard let rawText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let rows = parseCSVRows(rawText)
        guard let headerRow = rows.first, !headerRow.isEmpty else { return [] }

        let headerMap = csvHeaderIndices(headerRow)
        guard headerMap.title != nil || headerMap.url != nil || headerMap.address != nil else {
            return []
        }

        let listName = collectionName(fromFilePath: fileName)
        var drafts: [ImportedPlaceDraft] = []

        for row in rows.dropFirst() {
            guard row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                continue
            }

            let rawTitle = csvField(in: row, at: headerMap.title) ?? ""
            let rawURL = csvField(in: row, at: headerMap.url) ?? ""
            let rawNote = csvField(in: row, at: headerMap.note) ?? ""
            let rawComment = csvField(in: row, at: headerMap.comment) ?? ""
            let rawTags = csvField(in: row, at: headerMap.tags) ?? ""
            let rawAddress = csvField(in: row, at: headerMap.address) ?? ""
            let csvLat = csvField(in: row, at: headerMap.latitude).flatMap(doubleValue)
            let csvLng = csvField(in: row, at: headerMap.longitude).flatMap(doubleValue)

            let mapsURL = googleMapsPlaceURL(from: rawURL) ?? googleMapsPlaceURL(from: rawNote)
            let explicitCoords = validatedCoordinate(latitude: csvLat, longitude: csvLng)
            let urlCoords = mapsURL.flatMap(coordinateFromGoogleMapsURL)
            let coordinates = explicitCoords ?? urlCoords

            // Google Saved Takeout CSVs mix Maps places with Search web pages/images.
            // Only ingest place-bearing rows (explicit coordinates, a Google Maps place URL, or an address column).
            let cleanedAddress = cleanText(rawAddress)
            guard coordinates != nil || mapsURL != nil || !cleanedAddress.isEmpty else {
                continue
            }

            let fallbackName = mapsURL.flatMap(placeNameFromGoogleMapsURL)
            let resolvedName = cleanText(rawTitle).nilIfEmpty ?? fallbackName
            guard let name = resolvedName, !name.isEmpty else { continue }

            let snippetParts: [String] = [
                cleanText(rawNote).nilIfEmpty,
                cleanText(rawComment).nilIfEmpty,
                cleanText(rawTags).nilIfEmpty.map { "Tags: \($0)" },
                listName.map { "List: \($0)" }
            ].compactMap { $0 }
            let snippet = snippetParts.isEmpty ? nil : snippetParts.joined(separator: " · ")

            drafts.append(makeDraft(
                name: name,
                address: cleanedAddress,
                latitude: coordinates?.latitude,
                longitude: coordinates?.longitude,
                listName: listName,
                sourceURL: mapsURL,
                sourceFile: fileName,
                sourceFormat: "csv",
                rawSnippet: snippet
            ))
        }

        return drafts
    }

    private struct CSVHeaderMap {
        var title: Int?
        var note: Int?
        var url: Int?
        var tags: Int?
        var comment: Int?
        var address: Int?
        var latitude: Int?
        var longitude: Int?
    }

    private func csvHeaderIndices(_ headerRow: [String]) -> CSVHeaderMap {
        var map = CSVHeaderMap()
        for (index, rawHeader) in headerRow.enumerated() {
            let key = rawHeader
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch key {
            case "title", "name", "place", "place name", "place_name", "標題", "标题", "名稱", "名称":
                if map.title == nil { map.title = index }
            case "note", "notes", "description", "備註", "备注", "附註", "附注":
                if map.note == nil { map.note = index }
            case "url", "link", "google maps url", "maps url", "google_maps_url", "網址", "网址", "連結", "链接":
                if map.url == nil { map.url = index }
            case "tags", "tag", "label", "labels", "標籤", "标签":
                if map.tags == nil { map.tags = index }
            case "comment", "comments", "評論", "评论":
                if map.comment == nil { map.comment = index }
            case "address", "formatted_address", "formatted address", "location", "地址":
                if map.address == nil { map.address = index }
            case "latitude", "lat", "緯度", "纬度":
                if map.latitude == nil { map.latitude = index }
            case "longitude", "lng", "lon", "long", "經度", "经度":
                if map.longitude == nil { map.longitude = index }
            default:
                break
            }
        }
        return map
    }

    private func csvField(in row: [String], at index: Int?) -> String? {
        guard let index, index >= 0, index < row.count else { return nil }
        return row[index]
    }

    /// RFC 4180 CSV parser iterating over `unicodeScalars` so `\r\n` CRLF is never coalesced into
    /// a single Swift `Character` grapheme cluster, while supporting UTF-8 BOM, LF/CR/CRLF,
    /// quoted multiline fields, and escaped `""` quotes.
    func parseCSVRows(_ rawText: String) -> [[String]] {
        let scalars = rawText.unicodeScalars
        var index = scalars.startIndex
        if index < scalars.endIndex, scalars[index] == "\u{FEFF}" {
            index = scalars.index(after: index)
        }

        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false

        while index < scalars.endIndex {
            let scalar = scalars[index]
            if inQuotes {
                if scalar == "\"" {
                    let next = scalars.index(after: index)
                    if next < scalars.endIndex, scalars[next] == "\"" {
                        currentField.unicodeScalars.append("\"")
                        index = scalars.index(after: next)
                        continue
                    }
                    inQuotes = false
                } else {
                    currentField.unicodeScalars.append(scalar)
                }
            } else {
                switch scalar {
                case "\"":
                    if currentField.isEmpty {
                        inQuotes = true
                    } else {
                        currentField.unicodeScalars.append(scalar)
                    }
                case ",":
                    currentRow.append(currentField)
                    currentField = ""
                case "\r":
                    let next = scalars.index(after: index)
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                    if next < scalars.endIndex, scalars[next] == "\n" {
                        index = scalars.index(after: next)
                        continue
                    }
                case "\n":
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                default:
                    currentField.unicodeScalars.append(scalar)
                }
            }
            index = scalars.index(after: index)
        }

        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    private func collectionName(fromFilePath path: String) -> String? {
        let stem = URL(fileURLWithPath: path)
            .deletingPathExtension()
            .lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return nil }
        let genericNames: Set<String> = ["saved", "saved places", "default list", "all saved items"]
        if genericNames.contains(stem.lowercased()) {
            return nil
        }
        return stem
    }

    private func parsedURL(from candidate: String) -> URL? {
        URL(string: candidate) ?? URL(string: candidate.replacingOccurrences(of: "'", with: "%27"))
    }

    private func googleMapsPlaceURL(from value: String) -> String? {
        guard let candidate = googleMapsURL(from: value),
              let url = parsedURL(from: candidate),
              let host = url.host?.lowercased() else {
            return nil
        }
        let path = url.path.lowercased()
        let query = url.query?.lowercased() ?? ""
        if host == "maps.app.goo.gl" { return candidate }
        if host == "goo.gl" && path.hasPrefix("/maps") { return candidate }
        if host.hasPrefix("maps.google.") { return candidate }
        if GoogleMapsPublicListLoader.isTrustedGoogleHost(host) {
            if path.hasPrefix("/maps") || query.contains("cid=") || query.contains("ftid=") || query.contains("query_place_id=") {
                return candidate
            }
        }
        return nil
    }

    private func coordinateFromGoogleMapsURL(_ urlString: String) -> (latitude: Double, longitude: Double)? {
        let nsText = urlString as NSString
        let range = NSRange(location: 0, length: nsText.length)
        for regex in Self.coordPatterns {
            guard let match = regex.firstMatch(in: urlString, range: range),
                  match.numberOfRanges > 2 else { continue }
            let lat = Double(nsText.substring(with: match.range(at: 1)))
            let lng = Double(nsText.substring(with: match.range(at: 2)))
            if let valid = validatedCoordinate(latitude: lat, longitude: lng) {
                return valid
            }
        }
        return nil
    }

    private func placeNameFromGoogleMapsURL(_ urlString: String) -> String? {
        guard let regex = Self.placeSlugRegex else { return nil }
        let nsText = urlString as NSString
        guard let match = regex.firstMatch(in: urlString, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges > 1 else { return nil }
        let raw = nsText.substring(with: match.range(at: 1))
        let spaced = raw.replacingOccurrences(of: "+", with: " ")
        let decoded = spaced.removingPercentEncoding ?? spaced
        return cleanText(decoded).nilIfEmpty
    }

    private func validatedCoordinate(latitude: Double?, longitude: Double?) -> (latitude: Double, longitude: Double)? {
        guard let latitude, let longitude,
              latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude),
              (-180...180).contains(longitude),
              abs(latitude) > 0.000001 || abs(longitude) > 0.000001 else {
            return nil
        }
        return (latitude, longitude)
    }

    private func makeDraft(
        name: String,
        address: String,
        latitude: Double?,
        longitude: Double?,
        listName: String? = nil,
        sourceURL: String?,
        sourceFile: String,
        sourceFormat: String,
        rawSnippet: String?
    ) -> ImportedPlaceDraft {
        let trimmedName = cleanText(name).nilIfEmpty ?? "Untitled place"
        let trimmedAddress = cleanText(address)
        let validCoord = validatedCoordinate(latitude: latitude, longitude: longitude)
        let state: ImportedPlaceDraft.ReviewState = validCoord != nil
            ? .readyToSave
            : .needsReview("No reliable coordinates in export")

        return ImportedPlaceDraft(
            name: trimmedName,
            address: trimmedAddress,
            latitude: validCoord?.latitude,
            longitude: validCoord?.longitude,
            listName: listName,
            sourceURL: sourceURL,
            sourceFile: sourceFile,
            sourceFormat: sourceFormat,
            rawSnippet: rawSnippet,
            reviewState: state
        )
    }

    private func coordinatePair(in dict: [String: Any]) -> (latitude: Double, longitude: Double)? {
        if let latitude = value(in: dict, keys: ["latitude", "lat", "Latitude"]),
           let longitude = value(in: dict, keys: ["longitude", "lng", "lon", "Longitude"]) {
            return (latitude, longitude)
        }

        if let location = dict["location"] as? [String: Any],
           let latitude = value(in: location, keys: ["latitude", "lat"]),
           let longitude = value(in: location, keys: ["longitude", "lng", "lon"]) {
            return (latitude, longitude)
        }

        if let geometry = dict["geometry"] as? [String: Any],
           let location = geometry["location"] as? [String: Any],
           let latitude = value(in: location, keys: ["lat", "latitude"]),
           let longitude = value(in: location, keys: ["lng", "longitude"]) {
            return (latitude, longitude)
        }

        return nil
    }

    private func value(in dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let value = dict[key].flatMap(doubleValue) {
                return value
            }
        }
        return nil
    }

    private func string(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty {
                return value
            }
            if let value = dict[key] {
                let text = String(describing: value)
                if !text.isEmpty, text != "<null>" {
                    return text
                }
            }
        }
        return nil
    }

    private func doubleValue(_ value: Any) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let string = value as? String { return Double(string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func rawSnippet(from dict: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return String(text.prefix(800))
    }

    private func googleMapsURL(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if (lower.hasPrefix("https://") || lower.hasPrefix("http://")),
           !trimmed.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" }),
           let host = parsedURL(from: trimmed)?.host?.lowercased(),
           host.contains("google") || host.contains("goo.gl") {
            return trimmed
        }
        guard let regex = Self.urlRegex else { return nil }
        let nsText = value as NSString
        guard let match = regex.firstMatch(in: value, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        var url = nsText.substring(with: match.range)
        // If embedded inside single quotes (e.g. HTML href='...'), stop before the closing `'`.
        if match.range.location > 0,
           nsText.character(at: match.range.location - 1) == 39,
           let closing = url.firstIndex(of: "'") {
            url = String(url[..<closing])
        }
        guard let host = parsedURL(from: url)?.host?.lowercased(),
              host.contains("google") || host.contains("goo.gl") else {
            return nil
        }
        return url
    }

    private func cleanText(_ value: String) -> String {
        var result = value
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{200D}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        if result.contains("<"), let tagRegex = Self.htmlTagRegex {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = tagRegex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
        }
        if result.contains("&") {
            result = result
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
        }
        if let wsRegex = Self.whitespaceRegex {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = wsRegex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func regexMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text) else {
                return nil
            }
            return String(text[valueRange])
        }
    }

    private func firstCapture(in text: String, pattern: String) -> String? {
        regexMatches(in: text, pattern: pattern).first
    }

    private func deduplicate(_ drafts: [ImportedPlaceDraft]) -> [ImportedPlaceDraft] {
        var indexByKey: [String: Int] = [:]
        var result: [ImportedPlaceDraft] = []
        for draft in drafts where !draft.name.isEmpty {
            let key = draft.deduplicationKey
            if let existingIndex = indexByKey[key] {
                let existing = result[existingIndex]
                // Prefer whichever duplicate actually has reliable coordinates so ZIP entry order never drops coordinates,
                // while preserving user-authored CSV notes/list metadata over raw JSON serialization snippets.
                if !existing.hasReliableCoordinate, draft.hasReliableCoordinate {
                    var upgraded = draft
                    if upgraded.listName == nil { upgraded.listName = existing.listName }
                    upgraded.rawSnippet = mergedSnippet(primary: draft, secondary: existing)
                    result[existingIndex] = upgraded
                } else {
                    if existing.listName == nil, let listName = draft.listName {
                        result[existingIndex].listName = listName
                    }
                    result[existingIndex].rawSnippet = mergedSnippet(primary: existing, secondary: draft)
                }
                continue
            }
            indexByKey[key] = result.count
            result.append(draft)
        }
        return result
    }

    private func mergedSnippet(primary: ImportedPlaceDraft, secondary: ImportedPlaceDraft) -> String? {
        let primaryNote = primary.rawSnippet?.nilIfEmpty
        let secondaryNote = secondary.rawSnippet?.nilIfEmpty
        // User-authored CSV notes/comments/tags take precedence over machine-serialized JSON snippets.
        if secondary.sourceFormat == "csv", let secondaryNote,
           primary.sourceFormat != "csv" || primaryNote == nil {
            return secondaryNote
        }
        return primaryNote ?? secondaryNote
    }
}

struct GoogleTakeoutLocationResolutionSummary: Equatable {
    var attempted: Int
    var matched: Int
    var unresolved: Int
    var skippedByCap: Int
}

/// Bounded, user-triggered place matcher for coordinate-less Google Takeout `Saved/*.csv` drafts.
/// Never runs automatically during offline file parsing; verifies name consistency before promoting a draft.
enum GoogleTakeoutLocationResolver {
    static let maxBatchSize = 50

    private static let genericListNames: Set<String> = [
        "favorites", "favorite places", "want to go", "starred places",
        "travel plans", "saved", "saved places", "default list",
        "想去的地方", "最愛", "最爱", "已加星號的地點", "已加星标的地点",
        "行きたい", "お気に入り", "가고 싶은 곳", "즐겨찾기"
    ]

    static func resolve(
        drafts: [ImportedPlaceDraft],
        resolver: PlaceResolverServiceProtocol = PlaceResolverService.shared,
        maxBatch: Int = maxBatchSize,
        onProgress: (@MainActor (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async -> (drafts: [ImportedPlaceDraft], summary: GoogleTakeoutLocationResolutionSummary) {
        let resolvableIndices = drafts.indices.filter { drafts[$0].canResolveLocation }
        let boundedIndices = Array(resolvableIndices.prefix(max(0, maxBatch)))
        let skippedByCap = max(0, resolvableIndices.count - boundedIndices.count)

        var updated = drafts
        var matched = 0
        var unresolved = 0
        let total = boundedIndices.count

        for (step, index) in boundedIndices.enumerated() {
            if Task.isCancelled { break }
            let draft = updated[index]
            switch await matchSingle(draft, using: resolver) {
            case .matched(let verified):
                updated[index] = verified
                matched += 1
            case .noVerifiedMatch:
                updated[index].reviewState = .needsReview(ImportedPlaceDraft.unresolvedLocationReason)
                unresolved += 1
            case .transientFailure:
                // Leave reviewState retryable so user can re-run matching once connectivity/provider recovers.
                unresolved += 1
            }
            if let onProgress {
                await onProgress(step + 1, total)
            }
        }

        return (
            drafts: updated,
            summary: GoogleTakeoutLocationResolutionSummary(
                attempted: matched + unresolved,
                matched: matched,
                unresolved: unresolved,
                skippedByCap: skippedByCap
            )
        )
    }

    private enum SingleMatchOutcome {
        case matched(ImportedPlaceDraft)
        case noVerifiedMatch
        case transientFailure
    }

    private static func matchSingle(
        _ draft: ImportedPlaceDraft,
        using resolver: PlaceResolverServiceProtocol
    ) async -> SingleMatchOutcome {
        var hadCompletedSearch = false
        var hadProviderFailure = false
        for query in searchQueries(for: draft) {
            if Task.isCancelled { return .transientFailure }
            let candidates: [PlaceProviderMatch]
            do {
                candidates = try await resolver.searchPlace(query: query, near: nil)
                hadCompletedSearch = true
            } catch is CancellationError {
                return .transientFailure
            } catch GooglePlacesError.noResults, BackendPlaceResolverError.noResults {
                hadCompletedSearch = true
                continue
            } catch {
                hadProviderFailure = true
                continue
            }
            let verified = candidates.filter { isVerifiedMatch($0, for: draft) }
            guard let best = verified.first else { continue }
            // When the export has no address/place_id anchor and multiple distant venues pass name agreement,
            // leave the draft in review instead of guessing between branches.
            if verified.count > 1,
               draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               expectedGooglePlaceID(from: draft.sourceURL) == nil,
               verified.dropFirst().contains(where: { approxDistanceMeters(best, $0) > 500 }) {
                continue
            }
            let wgs84 = normalizedWGS84Coordinate(for: best)
            guard wgs84.latitude.isFinite, wgs84.longitude.isFinite,
                  (-90...90).contains(wgs84.latitude),
                  (-180...180).contains(wgs84.longitude),
                  abs(wgs84.latitude) > 0.000001 || abs(wgs84.longitude) > 0.000001 else {
                continue
            }
            var promoted = draft
            promoted.latitude = wgs84.latitude
            promoted.longitude = wgs84.longitude
            if promoted.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                promoted.address = best.address
            }
            if best.provider == .googlePlaces, !best.id.isEmpty {
                promoted.googlePlaceId = best.id
            }
            promoted.reviewState = .readyToSave
            return .matched(promoted)
        }
        return (hadProviderFailure && !hadCompletedSearch) ? .transientFailure : .noVerifiedMatch
    }

    static func searchQueries(for draft: ImportedPlaceDraft) -> [String] {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return [] }
        var queries: [String] = []

        let address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            queries.append("\(name) \(address)")
        }
        if let listName = draft.listName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !listName.isEmpty,
           !genericListNames.contains(listName.lowercased()) {
            queries.append("\(name) \(listName)")
        }
        queries.append(name)

        var seen = Set<String>()
        return queries.filter { seen.insert($0.lowercased()).inserted }
    }

    private static let genericVenueStopWords: Set<String> = [
        "cafe", "coffee", "bar", "restaurant", "hotel", "kitchen", "bakery", "tea",
        "shop", "house", "club", "store", "bistro", "grill", "pizza", "ramen", "sushi",
        "place", "spot", "the", "and",
        "咖啡", "咖啡廳", "咖啡厅", "咖啡店", "餐廳", "餐厅", "酒吧", "飯店", "饭店",
        "酒店", "小吃", "麵店", "面店", "茶館", "茶馆", "夜市", "食堂", "居酒屋"
    ]

    static func isVerifiedMatch(_ match: PlaceProviderMatch, for draft: ImportedPlaceDraft) -> Bool {
        guard match.latitude.isFinite, match.longitude.isFinite,
              (-90...90).contains(match.latitude),
              (-180...180).contains(match.longitude),
              abs(match.latitude) > 0.000001 || abs(match.longitude) > 0.000001 else {
            return false
        }

        // If the source URL already pins an explicit Google Place ID, require an exact ID match.
        if let expectedPlaceID = expectedGooglePlaceID(from: draft.sourceURL) {
            guard match.provider == .googlePlaces, match.id == expectedPlaceID else {
                return false
            }
        }

        // If the export includes an address, require concrete address agreement with the candidate.
        let trimmedAddress = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAddress.isEmpty {
            guard addressAgrees(exportAddress: trimmedAddress, candidateAddress: match.address) else {
                return false
            }
        }

        let lhs = normalizedNameForMatch(draft.name)
        let rhs = normalizedNameForMatch(match.name)
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }

        let lhsTokens = distinctiveTokens(from: lhs)
        let rhsTokens = distinctiveTokens(from: rhs)
        if !lhsTokens.isEmpty, !rhsTokens.isEmpty {
            // Require full distinctive-token subset agreement so sibling names like
            // "Blue Bottle Coffee" vs "Blue Mountain Coffee" never false-positive on a single shared word.
            if lhsTokens.isSubset(of: rhsTokens) || rhsTokens.isSubset(of: lhsTokens) {
                return true
            }
        }

        let lhsCJK = distinctiveCJKScalars(from: lhs)
        let rhsCJK = distinctiveCJKScalars(from: rhs)
        if lhsCJK.count >= 2, rhsCJK.count >= 2,
           (lhsCJK.isSubset(of: rhsCJK) || rhsCJK.isSubset(of: lhsCJK)) {
            return true
        }

        return false
    }

    private static func expectedGooglePlaceID(from rawURL: String?) -> String? {
        guard let rawURL,
              let components = URLComponents(string: rawURL),
              let items = components.queryItems else {
            return nil
        }
        if let direct = items.first(where: { $0.name.lowercased() == "query_place_id" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !direct.isEmpty {
            return direct
        }
        if let query = items.first(where: { ["q", "query"].contains($0.name.lowercased()) })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           query.lowercased().hasPrefix("place_id:") {
            let id = String(query.dropFirst("place_id:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return id.isEmpty ? nil : id
        }
        return nil
    }

    private static func addressAgrees(exportAddress: String, candidateAddress: String) -> Bool {
        let lhs = normalizedNameForMatch(exportAddress)
        let rhs = normalizedNameForMatch(candidateAddress)
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs || lhs.contains(rhs) || rhs.contains(lhs) { return true }
        let lhsTokens = Set(lhs.split(separator: " ").map(String.init).filter { $0.count >= 2 })
        let rhsTokens = Set(rhs.split(separator: " ").map(String.init).filter { $0.count >= 2 })
        if !lhsTokens.isEmpty, !rhsTokens.isEmpty {
            let overlap = lhsTokens.intersection(rhsTokens).count
            let denom = min(lhsTokens.count, rhsTokens.count)
            if overlap >= 2 || (denom > 0 && Double(overlap) / Double(denom) >= 0.6) {
                return true
            }
        }
        let lhsCJK = Set(lhs.unicodeScalars.filter { (0x4E00...0x9FFF).contains(Int($0.value)) })
        let rhsCJK = Set(rhs.unicodeScalars.filter { (0x4E00...0x9FFF).contains(Int($0.value)) })
        return lhsCJK.count >= 2 && rhsCJK.count >= 2 && lhsCJK.intersection(rhsCJK).count >= 2
    }

    private static func normalizedWGS84Coordinate(for match: PlaceProviderMatch) -> ChinaCoordinateTransform.Coordinate {
        ChinaCoordinateTransform.wgs84Coordinate(
            latitude: match.latitude,
            longitude: match.longitude,
            coordinateSystem: match.coordinateSystem.rawValue
        )
    }

    private static func approxDistanceMeters(_ a: PlaceProviderMatch, _ b: PlaceProviderMatch) -> Double {
        let lhs = normalizedWGS84Coordinate(for: a)
        let rhs = normalizedWGS84Coordinate(for: b)
        let dLat = (lhs.latitude - rhs.latitude) * 111_000
        let avgLatRad = ((lhs.latitude + rhs.latitude) * 0.5) * .pi / 180
        let dLng = (lhs.longitude - rhs.longitude) * 111_000 * cos(avgLatRad)
        return hypot(dLat, dLng)
    }

    private static func distinctiveTokens(from normalized: String) -> Set<String> {
        Set(normalized.split(separator: " ").map(String.init).filter { token in
            token.count >= 2 && !genericVenueStopWords.contains(token)
        })
    }

    private static func distinctiveCJKScalars(from normalized: String) -> Set<UnicodeScalar> {
        var stripped = normalized
        for stop in genericVenueStopWords where stop.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains(Int($0.value)) }) {
            stripped = stripped.replacingOccurrences(of: stop, with: " ")
        }
        return Set(stripped.unicodeScalars.filter { (0x4E00...0x9FFF).contains(Int($0.value)) })
    }

    private static func normalizedNameForMatch(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
        let cleaned = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(cleaned)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
