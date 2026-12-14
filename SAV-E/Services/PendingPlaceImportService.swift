import Foundation
import MapKit

/// Prospective import mapping only. Never reinterpret an existing saved note.
enum ImportedLinkNote {
    static func normalizedURL(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              var components = URLComponents(string: value),
              ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
              components.host?.isEmpty == false, components.user == nil, components.password == nil else { return nil }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        // Map and post identity may live in query/fragment; sharing sanitizers
        // intentionally strip these and therefore cannot normalize this note.
        return components.url?.absoluteString
    }

    private static func sourceRecord(in evidence: [String]) -> String? {
        let records = evidence.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.contains("\n") && !$0.contains("\r") }
        return records.first { $0.lowercased().hasPrefix("source url:") }
            ?? records.first { $0.lowercased().hasPrefix("source:") }
    }

    static func hasExplicitSource(in evidence: [String]) -> Bool { sourceRecord(in: evidence) != nil }

    static func explicitURL(in evidence: [String]) -> String? {
        guard let record = sourceRecord(in: evidence), let colon = record.firstIndex(of: ":") else { return nil }
        return normalizedURL(String(record[record.index(after: colon)...]))
    }

    static func evidencePreservingProse(_ classified: (note: String?, additional: [String])) -> [String] {
        var evidence = classified.additional
        for raw in (classified.note ?? "").components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty, !evidence.contains(line) { evidence.append(line) }
        }
        return evidence
    }


}

struct PendingSharedPlace: Codable {
    var ownerSubject: String? = nil
    var googlePlaceId: String? = nil
    var name: String
    var address: String
    var category: String
    var latitude: Double
    var longitude: Double
    var dishes: [String]
    var priceRange: String?
    var sourceURL: String?
    var sourceText: String?
    var savedAt: Date
    var coordinateSystem: String? = nil
    var locationProvider: String? = nil
    var providerPlaceId: String? = nil
    var providerMapUrl: String? = nil
    var visitStatus: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil
}

struct RecommendedItem: Codable, Hashable {
    var name: String
    var price: String?

    var displayText: String {
        guard let price, !price.isEmpty else { return name }
        return "\(name) \(price)"
    }
}

struct SocialPlaceStructuredHighlights: Codable, Hashable {
    var placeHighlights: [String] = []
    var recommendedItems: [RecommendedItem] = []
    var vibeTags: [String] = []
    var accessNotes: [String] = []
    var sourceHandle: String? = nil

    static let empty = SocialPlaceStructuredHighlights()

    static func extracted(from evidence: [String], sourceURL: String? = nil) -> SocialPlaceStructuredHighlights {
        var result = SocialPlaceStructuredHighlights(sourceHandle: sourceHandle(from: evidence, sourceURL: sourceURL))
        for rawLine in evidence.flatMap({ $0.components(separatedBy: .newlines) }) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if let item = recommendedItem(from: line) ?? rawRecommendedItem(from: line) {
                result.recommendedItems.append(item)
                continue
            }
            if let vibe = labeledValue(line, prefix: "Vibe:") {
                result.vibeTags.append(vibe)
                continue
            }
            if let access = labeledValue(line, prefix: "Access:") {
                result.accessNotes.append(access)
                continue
            }
            if let highlight = highlight(from: line) ?? rawHighlight(from: line) {
                result.placeHighlights.append(highlight)
                result.vibeTags.append(contentsOf: vibeTags(from: highlight))
                result.accessNotes.append(contentsOf: accessNotes(from: highlight))
            }
        }
        result.placeHighlights = unique(result.placeHighlights)
        result.recommendedItems = uniqueItems(result.recommendedItems)
        result.vibeTags = unique(result.vibeTags)
        result.accessNotes = unique(result.accessNotes)
        return result
    }

    private static func labeledValue(_ line: String, prefix: String) -> String? {
        guard let range = line.range(of: prefix, options: [.anchored, .caseInsensitive]) else { return nil }
        let value = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func recommendedItem(from line: String) -> RecommendedItem? {
        let prefix = "Highlight: Recommended item:"
        guard line.localizedCaseInsensitiveContains(prefix) else { return nil }
        let value = line.replacingOccurrences(of: prefix, with: "", options: [.caseInsensitive]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let range = value.range(of: #"[$＄]\s*\d+(?:[,，]?\d+)*(?:\.\d+)?"#, options: .regularExpression) {
            let name = value[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let price = String(value[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            return RecommendedItem(name: name.isEmpty ? value : name, price: price)
        }
        return RecommendedItem(name: value, price: nil)
    }

    private static func rawRecommendedItem(from line: String) -> RecommendedItem? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("*") || trimmed.hasPrefix("＊") else { return nil }
        let value = trimmed
            .dropFirst()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let range = value.range(of: #"[$＄]\s*\d+(?:[,，]?\d+)*(?:\.\d+)?"#, options: .regularExpression) {
            let name = value[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let price = String(value[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            return RecommendedItem(name: name.isEmpty ? String(value) : name, price: price)
        }
        return nil
    }

    private static func highlight(from line: String) -> String? {
        let prefix = "Highlight:"
        guard line.localizedCaseInsensitiveContains(prefix) else { return nil }
        let value = line.replacingOccurrences(of: prefix, with: "", options: [.caseInsensitive]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.localizedCaseInsensitiveContains("Recommended item:") else { return nil }
        return value
    }

    private static func rawHighlight(from line: String) -> String? {
        let ignoredPrefixes = ["#", "@", "<", "《", "【", "店名", "地址", "地點", "地点", "🏠", "📍"]
        guard !ignoredPrefixes.contains(where: { line.hasPrefix($0) }) else { return nil }
        if line.range(of: #"捷運|地鐵|地铁|步行|station|metro|mrt"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return line
        }
        if line.range(of: #"深夜|咖啡廳|咖啡厅|小餐館|小餐馆|份量|環境|环境|舒適|舒适|暖色|大推|好吃"#, options: .regularExpression) != nil {
            return line
        }
        return nil
    }

    private static func vibeTags(from highlight: String) -> [String] {
        let pairs: [(String, String)] = [
            ("深夜", "Late night"), ("咖啡", "Cafe"), ("小餐館", "Bistro"), ("舒適", "Cozy"),
            ("暖色", "Warm interior"), ("開放式廚房", "Open kitchen"), ("份量", "Large portions"),
            ("好吃", "Recommended"), ("大推", "Highly recommended"), ("甜點", "Dessert")
        ]
        return pairs.compactMap { highlight.localizedCaseInsensitiveContains($0.0) ? $0.1 : nil }
    }

    private static func accessNotes(from highlight: String) -> [String] {
        let keywords = ["捷運", "步行", "station", "metro", "mrt", "transit"]
        guard keywords.contains(where: { highlight.localizedCaseInsensitiveContains($0) }) else { return [] }
        return [highlight]
    }

    private static func sourceHandle(from evidence: [String], sourceURL: String?) -> String? {
        if let labeled = labeledSourceHandle(in: evidence) {
            return labeled
        }
        let regex = try? NSRegularExpression(pattern: #"@([\p{L}0-9._]{1,64})"#)
        for line in evidence.flatMap({ $0.components(separatedBy: .newlines) }) {
            let nsLine = line as NSString
            let matches = regex?.matches(in: line, range: NSRange(location: 0, length: nsLine.length)) ?? []
            for match in matches {
                guard match.numberOfRanges > 1 else { continue }
                let token = nsLine.substring(with: match.range(at: 1))
                if let handle = SaveSourceHandle.displayable(token) {
                    return handle
                }
            }
        }
        if let sourceURL, let components = URLComponents(string: sourceURL), components.host?.contains("instagram") == true {
            let parts = components.path.split(separator: "/")
            if let first = parts.first, first != "reel", first != "p" {
                return SaveSourceHandle.displayable(String(first))
            }
        }
        return nil
    }

    private static func labeledSourceHandle(in evidence: [String]) -> String? {
        let prefixes = ["Creator handle:", "Source handle:"]
        for line in evidence.flatMap({ $0.components(separatedBy: .newlines) }) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in prefixes {
                guard let range = trimmed.range(of: prefix, options: [.anchored, .caseInsensitive]) else { continue }
                let value = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let handle = SaveSourceHandle.displayable(value) { return handle }
            }
        }
        return nil
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func uniqueItems(_ values: [RecommendedItem]) -> [RecommendedItem] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.displayText).inserted }
    }
}

/// Stored source handles stay as written. Coordinate-looking values are
/// filtered at display time and when extracting from evidence, never on decode.
enum SaveSourceHandle {
    static func resolved(_ explicit: String?, extracted: String? = nil) -> String? {
        displayable(explicit) ?? displayable(extracted)
    }

    static func normalized(_ raw: String?) -> String? {
        displayable(raw)
    }

    static func stored(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.hasPrefix("@") { value = String(value.dropFirst()) }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func displayable(_ raw: String?) -> String? {
        guard let value = stored(raw), !looksLikeCoordinate(value), !looksLikeURL(value) else {
            return nil
        }
        return value
    }

    static func looksLikeCoordinate(_ raw: String) -> Bool {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("@") { value = String(value.dropFirst()) }
        return value.range(
            of: #"^[+-]?\d+\.\d+(?:\s*,\s*[+-]?\d+(?:\.\d+)?)?(?:,\d+z.*)?$"#,
            options: .regularExpression
        ) != nil
    }

    static func looksLikeURL(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value.hasPrefix("http://") || value.hasPrefix("https://") || value.hasPrefix("www.")
    }

    /// Extracts the first explicit `http://` or `https://` URL with a valid dotted host
    /// anywhere in `raw` (including mixed IG/Threads/XHS/Google Maps share text).
    /// Rejects bare domain-like text without an explicit `http(s)://` scheme and non-HTTP schemes.
    static func firstHTTPURL(in raw: String) -> String? {
        guard !raw.isEmpty, let detector = sharedHTTPLinkDetector else { return nil }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        for match in detector.matches(in: raw, options: [], range: range) {
            guard let url = match.url,
                  let matchedRange = Range(match.range, in: raw) else { continue }
            let matchedText = raw[matchedRange].lowercased()
            guard matchedText.hasPrefix("http://") || matchedText.hasPrefix("https://"),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host,
                  !host.isEmpty else { continue }
            let hostLabels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard hostLabels.count >= 2, hostLabels.allSatisfy({ !$0.isEmpty }) else { continue }
            return url.absoluteString
        }
        return nil
    }

    static func containsHTTPURL(_ raw: String) -> Bool {
        firstHTTPURL(in: raw) != nil
    }
}

struct SocialPlaceEvidenceDiagnostic: Codable, Hashable {
    var found: [String]
    var attempts: [String]
    var missingFields: [String]
    var nextBestClue: String
    var suggestedSearchQueries: [String]? = nil
    var recoveryPlan: SocialPlaceEvidenceRecoveryPlan? = nil
    var rejectedEvidence: [SocialPlaceRejectedEvidence]? = nil

    var statusLabel: String {
        if canSaveAsMapStamp { return "Ready to save" }
        if found.joined(separator: "\n").lowercased().contains("place-bearing source") { return "Possible place" }
        if lowercasedMissingFields.contains(where: { $0.contains("place name") }) { return "Saved for later" }
        if lowercasedMissingFields.contains(where: { $0.contains("address") || $0.contains("coordinates") }) { return "Review candidate" }
        return "Review candidate"
    }

    var primaryActionLabel: String {
        if canSaveAsMapStamp { return "Save place" }
        if statusLabel == "Possible place" { return "Review options" }
        if statusLabel == "Saved for later" { return "Add details" }
        if lowercasedMissingFields.contains(where: { $0.contains("address") || $0.contains("coordinates") }) { return "Confirm place" }
        return "Review"
    }

    var canSaveAsMapStamp: Bool {
        let foundText = found.joined(separator: "\n").lowercased()
        return foundText.contains("google places match") &&
            foundText.contains("verified coordinates") &&
            !lowercasedMissingFields.contains(where: { $0.contains("coordinate") })
    }

    private var lowercasedMissingFields: [String] {
        missingFields.map { $0.lowercased() }
    }

    /// Attempt logs are pipeline-written. Mark them at origin so confirming a
    /// clue keeps user caption text and drops only app-generated diagnostics.
    func candidateEvidence(extras: [String] = []) -> [String] {
        found + attempts.map(SavvyGeneratedLine.marking) + extras
    }
}

struct SocialPlaceEvidenceRecoveryPlan: Codable, Hashable {
    var sourceURL: String?
    var evidenceAtoms: [String]
    var queriesToTry: [String]
    var blockedResultHints: [String]
    var requiredEvidence: [String]
    var decision: SocialPlaceResolverDecisionKind
    var allowsDirectSave: Bool
}

struct SocialPlaceRejectedEvidence: Codable, Hashable {
    var value: String
    var reason: String
}

nonisolated struct SemanticSourceIdentity: Codable, Hashable, Sendable {
    var name: String
    var branch: String?
    var address: String

    @MainActor func matches(_ other: Self) -> Bool {
        !name.isEmpty && !address.isEmpty
            && SaveSourceIdentity.text(name) == SaveSourceIdentity.text(other.name)
            && SaveSourceIdentity.text(branch ?? "") == SaveSourceIdentity.text(other.branch ?? "")
            && SaveSourceIdentity.text(address) == SaveSourceIdentity.text(other.address)
    }
}

struct PendingReviewCandidate: Codable {
    var ownerSubject: String? = nil
    // Local queue identity survives remote failures; never part of place evidence.
    var localVaultRecordID: UUID? = nil
    var candidateName: String
    var address: String
    var category: String
    var latitude: Double? = nil
    var longitude: Double? = nil
    var semanticSource: SemanticSourceIdentity? = nil
    var googlePlaceId: String? = nil
    var googleTypes: [String] = []
    var sourceURL: String?
    var sourceText: String?
    var evidence: [String]
    var confidence: Double
    var missingInfo: [String]
    var savedAt: Date
    var evidenceDiagnostic: SocialPlaceEvidenceDiagnostic? = nil
    var isSourceOnly: Bool = false
    var reviewState: String? = nil
    var placeHighlights: [String] = []
    var recommendedItems: [RecommendedItem] = []
    var vibeTags: [String] = []
    var accessNotes: [String] = []
    var sourceHandle: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil

    init(
        ownerSubject: String? = nil,
        candidateName: String,
        address: String,
        category: String,
        latitude: Double? = nil,
        longitude: Double? = nil,
        sourceURL: String?,
        sourceText: String?,
        evidence: [String],
        confidence: Double,
        missingInfo: [String],
        savedAt: Date,
        evidenceDiagnostic: SocialPlaceEvidenceDiagnostic? = nil,
        isSourceOnly: Bool = false,
        reviewState: String? = nil,
        placeHighlights: [String] = [],
        recommendedItems: [RecommendedItem] = [],
        vibeTags: [String] = [],
        accessNotes: [String] = [],
        sourceHandle: String? = nil,
        localVaultRecordID: UUID? = nil,
        googlePlaceId: String? = nil,
        googleTypes: [String] = [],
        semanticSource: SemanticSourceIdentity? = nil,
        openingHours: String? = nil,
        weekdayHours: [String]? = nil,
        openingPeriods: [SavePlaceOpeningPeriod]? = nil,
        reservable: Bool? = nil,
        bookingUrl: String? = nil,
        bookingProvider: String? = nil,
        hoursRefreshedAt: Date? = nil
    ) {
        self.ownerSubject = ownerSubject
        self.semanticSource = semanticSource
        self.googlePlaceId = googlePlaceId
        self.googleTypes = googleTypes
        self.localVaultRecordID = localVaultRecordID
        self.candidateName = candidateName
        self.address = address
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.sourceURL = sourceURL
        self.sourceText = sourceText
        self.evidence = evidence
        self.confidence = confidence
        self.missingInfo = missingInfo
        self.savedAt = savedAt
        self.evidenceDiagnostic = evidenceDiagnostic
        self.isSourceOnly = isSourceOnly
        self.reviewState = reviewState
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence + [sourceText ?? ""], sourceURL: sourceURL)
        self.placeHighlights = placeHighlights.isEmpty ? extracted.placeHighlights : placeHighlights
        self.recommendedItems = recommendedItems.isEmpty ? extracted.recommendedItems : recommendedItems
        self.vibeTags = vibeTags.isEmpty ? extracted.vibeTags : vibeTags
        self.accessNotes = accessNotes.isEmpty ? extracted.accessNotes : accessNotes
        self.sourceHandle = SaveSourceHandle.stored(sourceHandle) ?? extracted.sourceHandle
        self.openingHours = openingHours
        self.weekdayHours = weekdayHours
        self.openingPeriods = openingPeriods
        self.reservable = reservable
        self.bookingUrl = bookingUrl
        self.bookingProvider = bookingProvider
        self.hoursRefreshedAt = hoursRefreshedAt
    }

    private enum CodingKeys: String, CodingKey {
        case ownerSubject
        case semanticSource
        case googlePlaceId
        case googleTypes
        case localVaultRecordID
        case candidateName
        case address
        case category
        case latitude
        case longitude
        case sourceURL
        case sourceText
        case evidence
        case confidence
        case missingInfo
        case savedAt
        case evidenceDiagnostic
        case isSourceOnly
        case reviewState
        case placeHighlights
        case recommendedItems
        case vibeTags
        case accessNotes
        case sourceHandle
        case openingHours
        case weekdayHours
        case openingPeriods
        case reservable
        case bookingUrl
        case bookingProvider
        case hoursRefreshedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ownerSubject = try container.decodeIfPresent(String.self, forKey: .ownerSubject)
        semanticSource = try container.decodeIfPresent(SemanticSourceIdentity.self, forKey: .semanticSource)
        googlePlaceId = try container.decodeIfPresent(String.self, forKey: .googlePlaceId)
        googleTypes = try container.decodeIfPresent([String].self, forKey: .googleTypes) ?? []
        localVaultRecordID = try container.decodeIfPresent(UUID.self, forKey: .localVaultRecordID)
        candidateName = try container.decode(String.self, forKey: .candidateName)
        address = try container.decode(String.self, forKey: .address)
        category = try container.decode(String.self, forKey: .category)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        sourceText = try container.decodeIfPresent(String.self, forKey: .sourceText)
        evidence = try container.decode([String].self, forKey: .evidence)
        confidence = try container.decode(Double.self, forKey: .confidence)
        missingInfo = try container.decode([String].self, forKey: .missingInfo)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        evidenceDiagnostic = try container.decodeIfPresent(SocialPlaceEvidenceDiagnostic.self, forKey: .evidenceDiagnostic)
        isSourceOnly = try container.decodeIfPresent(Bool.self, forKey: .isSourceOnly) ?? false
        reviewState = try container.decodeIfPresent(String.self, forKey: .reviewState)
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence + [sourceText ?? ""], sourceURL: sourceURL)
        placeHighlights = try container.decodeIfPresent([String].self, forKey: .placeHighlights) ?? extracted.placeHighlights
        recommendedItems = try container.decodeIfPresent([RecommendedItem].self, forKey: .recommendedItems) ?? extracted.recommendedItems
        vibeTags = try container.decodeIfPresent([String].self, forKey: .vibeTags) ?? extracted.vibeTags
        accessNotes = try container.decodeIfPresent([String].self, forKey: .accessNotes) ?? extracted.accessNotes
        sourceHandle = SaveSourceHandle.stored(
            try container.decodeIfPresent(String.self, forKey: .sourceHandle)
        ) ?? extracted.sourceHandle
        openingHours = try container.decodeIfPresent(String.self, forKey: .openingHours)
        weekdayHours = try container.decodeIfPresent([String].self, forKey: .weekdayHours)
        openingPeriods = try container.decodeIfPresent([SavePlaceOpeningPeriod].self, forKey: .openingPeriods)
        reservable = try container.decodeIfPresent(Bool.self, forKey: .reservable)
        bookingUrl = try container.decodeIfPresent(String.self, forKey: .bookingUrl)
        bookingProvider = try container.decodeIfPresent(String.self, forKey: .bookingProvider)
        hoursRefreshedAt = try container.decodeIfPresent(Date.self, forKey: .hoursRefreshedAt)
    }

    var shouldRecoverSourceOnServer: Bool {
        isSourceOnly && (reviewState != "analysis_pending" || missingInfo.contains("Source text unavailable"))
    }

    var hasReliableCoordinates: Bool {
        guard let latitude, let longitude else { return false }
        return SaveChromeNavigation.isTrustworthyMapCoordinate(
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        )
    }

    var isPlaceBearingSource: Bool {
        reviewState == "place_bearing_source"
    }

    /// A thin venue stem split off a caption location pin ("📍Ulaman, Bali,
    /// Indonesia" → "Ulaman"): a real place anchor, but only a stem with no
    /// address/coordinates, so it should trigger public-search recovery for the
    /// official name rather than being treated as a confirmed venue.
    var isCaptionPinVenueStem: Bool {
        missingInfo.contains("Venue stem from caption pin; confirm exact name/address before saving")
    }
}

struct ReviewImportSummary {
    let candidateCount: Int
    let sourceCount: Int
    let pendingCount: Int

    init(candidateIDs: Set<UUID>, candidates: [PlaceReviewCandidate]) {
        let imported = candidates.filter { candidateIDs.contains($0.id) }
        candidateCount = imported.filter { $0.status != "source_only" && $0.hasReliableCoordinates }.count
        sourceCount = imported.count - candidateCount
        pendingCount = imported.filter(\.isAnalysisPending).count
    }
}

struct PlaceReviewCandidate: Identifiable, Codable, Hashable {
    var correctionScopeKey: String? = nil
    // Transient projection metadata. Recompute from account-owned evidence after reload.
    var correctionLearningPlaceID: UUID? = nil
    var correctionLearningUserID: String? = nil
    var isAnalysisPending: Bool {
        status == "source_only" && missingInfo.contains { $0.caseInsensitiveCompare("Analysis pending") == .orderedSame }
    }

    /// Parked at the free 50-place cap. Review keeps the item; it is not a Map Stamp.
    nonisolated static let unplacedInboxMarker = SAVEProAccessPolicy.unplacedInboxMarker
    var isUnplacedInbox: Bool {
        missingInfo.contains { $0.caseInsensitiveCompare(Self.unplacedInboxMarker) == .orderedSame }
    }

    mutating func stripUnplacedInboxMarker() {
        missingInfo.removeAll {
            $0.caseInsensitiveCompare(Self.unplacedInboxMarker) == .orderedSame
        }
    }

    // Transient display state; excluded from Codable/evidence/share payloads.
    var sourceFailureReason: SourceSearchFailureReason? = nil
    var supersededByCandidateID: UUID? = nil
    var supersededByCandidateIDs: [UUID] = []
    var replacementCandidateIDs: [UUID] {
        supersededByCandidateIDs.isEmpty ? supersededByCandidateID.map { [$0] } ?? [] : supersededByCandidateIDs
    }
    var id: UUID
    var captureId: UUID?
    var workflowRunId: UUID?
    var name: String
    var address: String
    var city: String?
    var latitude: Double?
    var longitude: Double?
    var evidence: [String]
    var confidence: Double?
    var missingInfo: [String]
    var status: String
    var createdAt: Date
    var placeHighlights: [String]
    var recommendedItems: [RecommendedItem]
    var vibeTags: [String]
    var accessNotes: [String]
    var sourceHandle: String?
    var semanticSource: SemanticSourceIdentity? = nil
    var googlePlaceId: String? = nil
    var category: PlaceCategory? = nil
    var ownerSubject: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil

    init(
        id: UUID,
        captureId: UUID?,
        workflowRunId: UUID? = nil,
        name: String,
        address: String,
        city: String?,
        latitude: Double?,
        longitude: Double?,
        evidence: [String],
        confidence: Double?,
        missingInfo: [String],
        status: String,
        createdAt: Date,
        placeHighlights: [String] = [],
        recommendedItems: [RecommendedItem] = [],
        vibeTags: [String] = [],
        accessNotes: [String] = [],
        sourceHandle: String? = nil,
        googlePlaceId: String? = nil,
        category: PlaceCategory? = nil,
        semanticSource: SemanticSourceIdentity? = nil,
        ownerSubject: String? = nil,
        openingHours: String? = nil,
        weekdayHours: [String]? = nil,
        openingPeriods: [SavePlaceOpeningPeriod]? = nil,
        reservable: Bool? = nil,
        bookingUrl: String? = nil,
        bookingProvider: String? = nil,
        hoursRefreshedAt: Date? = nil
    ) {
        self.semanticSource = semanticSource
        self.googlePlaceId = googlePlaceId
        self.category = category
        self.ownerSubject = ownerSubject
        self.openingHours = openingHours
        self.weekdayHours = weekdayHours
        self.openingPeriods = openingPeriods
        self.reservable = reservable
        self.bookingUrl = bookingUrl
        self.bookingProvider = bookingProvider
        self.hoursRefreshedAt = hoursRefreshedAt
        self.id = id
        self.captureId = captureId
        self.workflowRunId = workflowRunId
        self.name = name
        self.address = address
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
        self.evidence = evidence
        self.confidence = confidence
        self.missingInfo = missingInfo
        self.status = status
        self.createdAt = createdAt
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence)
        self.placeHighlights = placeHighlights.isEmpty ? extracted.placeHighlights : placeHighlights
        self.recommendedItems = recommendedItems.isEmpty ? extracted.recommendedItems : recommendedItems
        self.vibeTags = vibeTags.isEmpty ? extracted.vibeTags : vibeTags
        self.accessNotes = accessNotes.isEmpty ? extracted.accessNotes : accessNotes
        self.sourceHandle = SaveSourceHandle.stored(sourceHandle) ?? extracted.sourceHandle
    }

    private enum CodingKeys: String, CodingKey {
        case correctionScopeKey
        case supersededByCandidateID
        case supersededByCandidateIDs
        case id
        case captureId
        case workflowRunId
        case name
        case address
        case city
        case latitude
        case longitude
        case evidence
        case confidence
        case missingInfo
        case status
        case createdAt
        case placeHighlights
        case recommendedItems
        case vibeTags
        case accessNotes
        case sourceHandle
        case semanticSource
        case googlePlaceId
        case category
        case ownerSubject
        case openingHours
        case weekdayHours
        case openingPeriods
        case reservable
        case bookingUrl
        case bookingProvider
        case hoursRefreshedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        correctionScopeKey = try container.decodeIfPresent(String.self, forKey: .correctionScopeKey)
        supersededByCandidateID = try container.decodeIfPresent(UUID.self, forKey: .supersededByCandidateID)
        supersededByCandidateIDs = try container.decodeIfPresent([UUID].self, forKey: .supersededByCandidateIDs) ?? []
        semanticSource = try container.decodeIfPresent(SemanticSourceIdentity.self, forKey: .semanticSource)
        googlePlaceId = try container.decodeIfPresent(String.self, forKey: .googlePlaceId)
        category = try container.decodeIfPresent(PlaceCategory.self, forKey: .category)
        ownerSubject = try container.decodeIfPresent(String.self, forKey: .ownerSubject)
        openingHours = try container.decodeIfPresent(String.self, forKey: .openingHours)
        weekdayHours = try container.decodeIfPresent([String].self, forKey: .weekdayHours)
        openingPeriods = try container.decodeIfPresent([SavePlaceOpeningPeriod].self, forKey: .openingPeriods)
        reservable = try container.decodeIfPresent(Bool.self, forKey: .reservable)
        bookingUrl = try container.decodeIfPresent(String.self, forKey: .bookingUrl)
        bookingProvider = try container.decodeIfPresent(String.self, forKey: .bookingProvider)
        hoursRefreshedAt = try container.decodeIfPresent(Date.self, forKey: .hoursRefreshedAt)
        id = try container.decode(UUID.self, forKey: .id)
        captureId = try container.decodeIfPresent(UUID.self, forKey: .captureId)
        workflowRunId = try container.decodeIfPresent(UUID.self, forKey: .workflowRunId)
        name = try container.decode(String.self, forKey: .name)
        address = try container.decode(String.self, forKey: .address)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        evidence = try container.decode([String].self, forKey: .evidence)
        confidence = try container.decodeIfPresent(Double.self, forKey: .confidence)
        missingInfo = try container.decode([String].self, forKey: .missingInfo)
        status = try container.decode(String.self, forKey: .status)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        let extracted = SocialPlaceStructuredHighlights.extracted(from: evidence)
        placeHighlights = try container.decodeIfPresent([String].self, forKey: .placeHighlights) ?? extracted.placeHighlights
        recommendedItems = try container.decodeIfPresent([RecommendedItem].self, forKey: .recommendedItems) ?? extracted.recommendedItems
        vibeTags = try container.decodeIfPresent([String].self, forKey: .vibeTags) ?? extracted.vibeTags
        accessNotes = try container.decodeIfPresent([String].self, forKey: .accessNotes) ?? extracted.accessNotes
        sourceHandle = SaveSourceHandle.stored(
            try container.decodeIfPresent(String.self, forKey: .sourceHandle)
        ) ?? extracted.sourceHandle
    }

    var hasReliableCoordinates: Bool {
        guard let latitude, let longitude else { return false }
        return SaveChromeNavigation.isTrustworthyMapCoordinate(
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        )
    }

    var hasSavableLocation: Bool {
        hasReliableCoordinates || providerLocation != nil
    }

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// Keep a capped save in the Review / Unplaced inbox instead of dropping it.
    static func unplacedInboxItem(from place: Place, ownerSubject: String? = nil) -> PlaceReviewCandidate {
        var archive = place
        archive.additionalSourceEvidence = place.savedAdditionalSourceEvidence.flatMap { $0.components(separatedBy: .newlines) }.map { line in
            let isVenueIdentity = Self.providerVenueEvidencePrefixes.contains { line.hasPrefix($0) }
            return Place.classifiedSourceLines([line]).note != nil && !isVenueIdentity ? "Evidence: \(line)" : line
        }
        var venueEvidence = archive.sourceEvidence
        venueEvidence += Self.providerVenueEvidence(from: place)
        let canReconstructProvider = Self.providerLocation(from: venueEvidence) != nil
        // Never drop lat/lon unless provider evidence can rebuild the venue.
        // GCJ-02 / BD-09 must not be promoted as MapKit WGS84.
        let keepCoordinates = place.hasWGS84Coordinate || !canReconstructProvider
        return PlaceReviewCandidate(
            id: place.id,
            captureId: nil,
            name: place.name,
            address: place.address,
            city: nil,
            latitude: keepCoordinates ? place.latitude : nil,
            longitude: keepCoordinates ? place.longitude : nil,
            evidence: venueEvidence,
            confidence: 1,
            missingInfo: [unplacedInboxMarker],
            status: "review",
            createdAt: place.createdAt,
            placeHighlights: place.savedPlaceHighlights,
            recommendedItems: place.savedRecommendedItems,
            vibeTags: place.savedVibeTags,
            accessNotes: place.savedAccessNotes,
            sourceHandle: place.savedSourceHandle,
            googlePlaceId: place.googlePlaceId,
            category: place.category,
            ownerSubject: ownerSubject,
            openingHours: place.openingHours,
            weekdayHours: place.weekdayHours,
            openingPeriods: place.openingPeriods,
            reservable: place.reservable,
            bookingUrl: place.bookingUrl,
            bookingProvider: place.bookingProvider,
            hoursRefreshedAt: place.hoursRefreshedAt
        )
    }

    /// Evidence prefixes that encode a live provider venue. Re-parking and
    /// remote refresh must drop these so a corrected venue does not keep
    /// stale coordinates as the first active location.
    static let providerVenueEvidencePrefixes = [
        "Amap POI id:",
        "Amap reference coordinates (GCJ-02):",
        "Baidu Maps POI id:",
        "Baidu Maps reference coordinates",
        "Provider:",
        "Provider place id:",
        "Provider reference coordinates",
        "Provider map URL:",
    ]

    /// Persist enough for every non-WGS park to rebuild after vault reload:
    /// provider identity, original coordinates + system, and the map URL
    /// when one exists. Amap-specific lines stay for existing receipts.
    static func providerVenueEvidence(from place: Place) -> [String] {
        guard !place.hasWGS84Coordinate else { return [] }
        var lines: [String] = []
        if let provider = place.locationProvider {
            lines.append("Provider: \(provider.rawValue)")
            if let providerID = Self.nonEmptyTrimmed(place.providerPlaceId) {
                lines.append("Provider place id: \(providerID)")
                switch provider {
                case .amap:
                    lines.append("Amap POI id: \(providerID)")
                case .baidu:
                    lines.append("Baidu Maps POI id: \(providerID)")
                case .googlePlaces, .appleMaps:
                    break
                }
            }
            if place.hasValidCoordinate {
                let system = place.resolvedCoordinateSystem
                lines.append(
                    "\(provider.displayName) reference coordinates (\(system.rawValue)): \(place.latitude), \(place.longitude)"
                )
                if provider == .amap, system == .gcj02 {
                    lines.append(
                        "Amap reference coordinates (GCJ-02): \(place.latitude), \(place.longitude)"
                    )
                }
            }
        } else if place.hasValidCoordinate, place.resolvedCoordinateSystem != .wgs84 {
            let system = place.resolvedCoordinateSystem
            lines.append(
                "Provider reference coordinates (\(system.rawValue)): \(place.latitude), \(place.longitude)"
            )
        }
        if let mapURL = place.confirmableProviderMapUrl {
            lines.append("Provider map URL: \(mapURL)")
        }
        return lines
    }

    /// Persist a confirmable Amap marker URL on remote-backed parks that
    /// already have GCJ-02 + POI id but no optional map URL.
    mutating func ensureConfirmableAmapMapURL() {
        guard Self.storedProviderMapURL(from: evidence) == nil,
              let location = Self.providerLocation(from: evidence),
              location.provider == .amap,
              location.coordinateSystem == .gcj02,
              location.providerPlaceID != nil,
              let url = Place.synthesizedAmapMarkerURL(
                  name: name,
                  latitude: location.latitude,
                  longitude: location.longitude
              ) else {
            return
        }
        evidence.append("Provider map URL: \(url.absoluteString)")
    }

    /// A shared post can contain several venues. Reuse only an exact identity
    /// within its capture, and never turn a named venue into a source-only clue.
    func matchesImport(_ pending: PendingReviewCandidate) -> Bool {
        if status == "source_only" || pending.isSourceOnly {
            return pending.isSourceOnly
                && (status == "source_only" || SaveSourceIdentity.text(name) == SaveSourceIdentity.text(pending.candidateName))
                && address.isEmpty && pending.address.isEmpty
                && latitude == nil && longitude == nil
                && pending.latitude == nil && pending.longitude == nil
        }
        if let left = googlePlaceId, !left.isEmpty,
           let right = pending.googlePlaceId, !right.isEmpty, left != right { return false }
        if ["review", "needs_more_evidence"].contains(status),
           !hasReliableCoordinates || !pending.hasReliableCoordinates,
           let original = semanticSource, let incoming = pending.semanticSource,
           original.matches(incoming) { return true }
        let normalizedName = SaveSourceIdentity.text(name)
        let normalizedAddress = SaveSourceIdentity.text(address)
        guard !normalizedName.isEmpty, !normalizedAddress.isEmpty,
              normalizedName == SaveSourceIdentity.text(pending.candidateName),
              normalizedAddress == SaveSourceIdentity.text(pending.address) else { return false }
        if let latitude, let longitude, let otherLat = pending.latitude, let otherLon = pending.longitude {
            return latitude.isFinite && longitude.isFinite && otherLat.isFinite && otherLon.isFinite
                && abs(latitude - otherLat) <= 0.001 && abs(longitude - otherLon) <= 0.001
        }
        return true
    }

    var refinementQuery: String {
        let directParts = [name, address, city]
            .compactMap(Self.nonEmptyTrimmed)
        let evidenceParts = refinementEvidenceClues
        return Self.compactSearchQuery(directParts + evidenceParts)
    }

    private var refinementEvidenceClues: [String] {
        var clues: [String] = []
        for line in evidence.flatMap({ $0.components(separatedBy: .newlines) }) {
            if let value = Self.value(after: "Recovered address evidence:", in: line) ??
                Self.value(after: "Address/location clue:", in: line) ??
                Self.value(after: "Address clue:", in: line) ??
                Self.value(after: "Caption area clue:", in: line) ??
                Self.value(after: "Region clue:", in: line) ??
                Self.value(after: "Suggested public search:", in: line) {
                clues.append(value)
            } else if let recoveryHint = Self.recoveryHintValue(in: line) {
                clues.append(recoveryHint)
            }
        }
        return clues
    }

    private static func nonEmptyTrimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    private static func value(after prefix: String, in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.localizedCaseInsensitiveContains(prefix),
              let range = trimmed.range(of: prefix, options: .caseInsensitive) else {
            return nil
        }
        return Self.nonEmptyTrimmed(String(trimmed[range.upperBound...]))
    }

    private static func recoveryHintValue(in line: String) -> String? {
        guard let raw = Self.value(after: "Recovery hint:", in: line),
              let separator = raw.firstIndex(of: "=") else {
            return nil
        }
        let label = raw[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard label == "region" || label == "address" || label == "location" || label == "area" else {
            return nil
        }
        return Self.nonEmptyTrimmed(String(raw[raw.index(after: separator)...]))
    }

    private static func compactSearchQuery(_ values: [String]) -> String {
        var seen = Set<String>()
        let parts = values.compactMap { value -> String? in
            let trimmed = value
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  URL(string: trimmed)?.scheme == nil,
                  seen.insert(trimmed.lowercased()).inserted else {
                return nil
            }
            return trimmed
        }
        let query = parts.joined(separator: " ")
        guard query.count > 180 else { return query }
        return String(query.prefix(180)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var shareSubject: String {
        "Savvy Review Candidate: \(name)"
    }

    var saveShareURL: URL? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0 else { return nil }
        return SharedPlaceData.from(candidate: self)?.toURL()
    }

    var shareText: String {
        var lines = [
            hasReliableCoordinates ? "Savvy Review Candidate" : "Savvy Source Clue",
            name
        ]

        if !address.isEmpty {
            lines.append(address)
        }
        if let city, !city.isEmpty {
            lines.append("City: \(city)")
        }
        if !missingInfo.isEmpty {
            lines.append("Needs: \(missingInfo.joined(separator: ", "))")
        }
        if let safeSourceURL = SharedPlaceData.from(candidate: self)?.safeSourceURL {
            lines.append("Source: \(safeSourceURL.absoluteString)")
        }
        if let saveShareURL {
            lines.append("Open in Savvy: \(saveShareURL.absoluteString)")
        }

        return lines.joined(separator: "\n")
    }

    var shareMessage: String {
        [address, city]
            .compactMap { value in
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed?.isEmpty == false ? trimmed : nil
            }
            .joined(separator: " · ")
    }

    var appleMapsURL: URL? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0 else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: name),
            URLQueryItem(name: "ll", value: "\(latitude),\(longitude)")
        ]
        return components?.url
    }

    var providerMapURL: URL? {
        for line in evidence {
            let prefix = "Provider map URL:"
            guard let range = line.range(of: prefix, options: .caseInsensitive) else { continue }
            let rawValue = line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: rawValue),
                  url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "uri.amap.com" else {
                continue
            }
            return url
        }
        return nil
    }

    var hasProviderMap: Bool {
        providerMapURL != nil
    }

    var providerLocation: ProviderPlaceLocation? {
        Self.providerLocation(from: evidence)
    }

    static func providerLocation(from evidence: [String]) -> ProviderPlaceLocation? {
        guard let coordinate = Self.providerCoordinate(from: evidence) else { return nil }
        let provider = Self.providerIdentity(from: evidence)
            ?? (coordinate.system == .bd09 ? .baidu : nil)
            ?? (coordinate.system == .gcj02 ? .amap : nil)
        guard let provider else { return nil }
        let providerID = evidence.compactMap({ Self.value(after: "Provider place id:", in: $0) }).first
            ?? evidence.compactMap({ Self.value(after: "Amap POI id:", in: $0) }).first
            ?? evidence.compactMap({ Self.value(after: "Baidu Maps POI id:", in: $0) }).first
        return ProviderPlaceLocation(
            provider: provider,
            providerPlaceID: providerID,
            coordinateSystem: coordinate.system,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            mapURL: Self.storedProviderMapURL(from: evidence)
        )
    }

    private static func providerIdentity(from evidence: [String]) -> PlaceMatchProvider? {
        if let raw = evidence.compactMap({ Self.value(after: "Provider:", in: $0) }).first,
           let provider = PlaceMatchProvider(rawValue: raw) {
            return provider
        }
        if evidence.contains(where: {
            $0.localizedCaseInsensitiveContains("Amap POI id:")
                || $0.localizedCaseInsensitiveContains("Amap reference coordinates")
        }) {
            return .amap
        }
        if evidence.contains(where: {
            $0.localizedCaseInsensitiveContains("Baidu Maps POI id:")
                || $0.localizedCaseInsensitiveContains("Baidu Maps reference coordinates")
        }) {
            return .baidu
        }
        return nil
    }

    private static func providerCoordinate(
        from evidence: [String]
    ) -> (system: PlaceCoordinateSystem, latitude: Double, longitude: Double)? {
        for line in evidence {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let marker = trimmed.range(of: "reference coordinates (", options: .caseInsensitive)
            else { continue }
            let afterMarker = trimmed[marker.upperBound...]
            guard let close = afterMarker.firstIndex(of: ")") else { continue }
            let systemRaw = String(afterMarker[..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let system = PlaceCoordinateSystem(rawValue: systemRaw) else { continue }
            var rest = afterMarker[afterMarker.index(after: close)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.hasPrefix(":") {
                rest = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let components = rest.split(separator: ",", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard components.count == 2,
                  let latitude = Double(components[0]),
                  let longitude = Double(components[1]),
                  latitude.isFinite,
                  longitude.isFinite,
                  (-90...90).contains(latitude),
                  (-180...180).contains(longitude),
                  latitude != 0 || longitude != 0 else {
                continue
            }
            return (system, latitude, longitude)
        }
        return nil
    }

    private static func storedProviderMapURL(from evidence: [String]) -> URL? {
        for line in evidence {
            guard let rawValue = Self.value(after: "Provider map URL:", in: line),
                  let url = Place.validAmapMapURL(from: rawValue) else {
                continue
            }
            return url
        }
        return nil
    }

}

struct ProviderPlaceLocation: Hashable {
    var provider: PlaceMatchProvider
    var providerPlaceID: String?
    var coordinateSystem: PlaceCoordinateSystem
    var latitude: Double
    var longitude: Double
    var mapURL: URL?
}

struct PendingQueueAccountDeletionSnapshot: Equatable {
    var ownerlessItemKeys: Set<String>
    var unreadableFileNames: Set<String>
}

struct PendingImportRestorationToken {
    fileprivate let containerURL: URL
    fileprivate let ownerGenerations: [String: Int]
    fileprivate let consumingOwner: String?
}

final class PendingPlaceImportService {
    static let shared = PendingPlaceImportService()
    // Only in-memory consumed batches need invalidation; they cannot survive a
    // process restart. A new batch captures the new generation, even for the
    // same owner recreated after deletion.
    private static var restorationGenerations: [URL: [String: Int]] = [:]

    private let fileManager: FileManager
    private let overrideContainerURL: URL?
#if DEBUG
    /// When set, coordinated queue writes report failure without touching the file.
    var forceCoordinationFailure = false
    /// Binding reports failure. Removal can still succeed.
    var forceBindFailure = false
#endif

    init(fileManager: FileManager = .default, overrideContainerURL: URL? = nil) {
        self.fileManager = fileManager
        self.overrideContainerURL = overrideContainerURL
    }

    func restorationToken(consumingOwner: String? = nil) -> PendingImportRestorationToken? {
        guard let url = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else { return nil }
        let container = Self.canonicalContainer(for: url)
        return PendingImportRestorationToken(
            containerURL: container,
            ownerGenerations: Self.restorationGenerations[container] ?? [:],
            consumingOwner: consumingOwner
        )
    }

    private static func canonicalContainer(for queueURL: URL) -> URL {
        queueURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
    }

    func consumePendingPlaces(ownerSubject: String? = nil) -> [PendingSharedPlace] {
        consumePendingArray(named: SAVEProductionConfig.pendingPlacesFileName, as: PendingSharedPlace.self) {
            $0.ownerSubject == nil || $0.ownerSubject == ownerSubject
        }
    }

    /// Keep a failed upload on this account so another sign-in cannot claim it.
    /// False when the queue file could not be rewritten. Callers must not treat
    /// the row as owned in that case.
    @discardableResult
    func bindPendingPlaces(keys: Set<String>, to owner: String) -> Bool {
        guard !keys.isEmpty, !owner.isEmpty else { return true }
#if DEBUG
        if forceBindFailure { return false }
#endif
        guard let url = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else { return false }
        var failed = false
        let coordinated = coordinate(url: url, purpose: "bind \(SAVEProductionConfig.pendingPlacesFileName)") {
            guard fileManager.fileExists(atPath: url.path) else { return }
            guard var items = try? loadArray([PendingSharedPlace].self, from: url) else {
                failed = true
                return
            }
            var changed = false
            for index in items.indices where keys.contains(items[index].deduplicationKey) && items[index].ownerSubject != owner {
                items[index].ownerSubject = owner
                changed = true
            }
            guard changed else { return }
            do {
                let data = try JSONEncoder().encode(items)
                try data.write(to: url, options: [.atomic])
            } catch {
                failed = true
            }
        }
        return coordinated && !failed
    }

    /// Drop queue rows that this account has confirmed, so a later account
    /// cannot import the same ownerless save.
    /// Drops the rows this pass actually processed. A later share that reused
    /// the same deduplication key, with new text or dishes, stays queued.
    @discardableResult
    func removeProcessedPendingPlaces(_ processed: [PendingSharedPlace]) -> Bool {
        guard !processed.isEmpty, let url = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else { return true }
        let fingerprints = Set(processed.map(Self.pendingContentFingerprint))
        var failed = false
        let coordinated = coordinate(url: url, purpose: "claim \(SAVEProductionConfig.pendingPlacesFileName)") {
            guard fileManager.fileExists(atPath: url.path) else { return }
            guard let items = try? loadArray([PendingSharedPlace].self, from: url) else {
                failed = true
                return
            }
            let kept = items.filter { !fingerprints.contains(Self.pendingContentFingerprint($0)) }
            guard kept.count != items.count else { return }
            do {
                if kept.isEmpty {
                    try fileManager.removeItem(at: url)
                } else {
                    let data = try JSONEncoder().encode(kept)
                    try data.write(to: url, options: [.atomic])
                }
            } catch {
                failed = true
            }
        }
        return coordinated && !failed
    }

    private static func pendingContentFingerprint(_ item: PendingSharedPlace) -> String {
        [
            item.deduplicationKey,
            String(item.savedAt.timeIntervalSince1970),
            item.sourceURL ?? "",
            item.sourceText ?? "",
            item.priceRange ?? "",
            item.dishes.joined(separator: "\u{1f}"),
        ].joined(separator: "\u{1e}")
    }

    func removePendingPlaces(withKeys keys: Set<String>) {
        guard !keys.isEmpty, let url = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else { return }
        coordinate(url: url, purpose: "claim \(SAVEProductionConfig.pendingPlacesFileName)") {
            guard fileManager.fileExists(atPath: url.path) else { return }
            guard let items = try? loadArray([PendingSharedPlace].self, from: url) else { return }
            let kept = items.filter { !keys.contains($0.deduplicationKey) }
            guard kept.count != items.count else { return }
            if kept.isEmpty {
                try? fileManager.removeItem(at: url)
            } else if let data = try? JSONEncoder().encode(kept) {
                try? data.write(to: url, options: [.atomic])
            }
        }
    }

    /// Read the share queue without removing it. Home shows these places even
    /// when the legacy importer has not drained the file yet.
    func peekPendingPlaces(ownerSubject: String? = nil) -> [PendingSharedPlace] {
        guard let url = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else { return [] }
        var result: [PendingSharedPlace] = []
        coordinate(url: url, purpose: "peek \(SAVEProductionConfig.pendingPlacesFileName)") {
            guard fileManager.fileExists(atPath: url.path) else { return }
            guard let items = try? loadArray([PendingSharedPlace].self, from: url) else { return }
            result = items.filter { $0.ownerSubject == nil || $0.ownerSubject == ownerSubject }
        }
        return result
    }

    func restorePendingPlaces(_ places: [PendingSharedPlace], restorationToken: PendingImportRestorationToken? = nil) {
        appendPendingArray(places, named: SAVEProductionConfig.pendingPlacesFileName,
            restorationToken: restorationToken, ownerSubject: { $0.ownerSubject })
    }

    func consumePendingReviewCandidates(ownerSubject: String? = nil) -> [PendingReviewCandidate] {
        consumePendingArray(named: SAVEProductionConfig.pendingReviewCandidatesFileName, as: PendingReviewCandidate.self) {
            $0.ownerSubject == nil || $0.ownerSubject == ownerSubject
        }
    }

    func restorePendingReviewCandidates(_ candidates: [PendingReviewCandidate], restorationToken: PendingImportRestorationToken? = nil) {
        appendPendingArray(candidates, named: SAVEProductionConfig.pendingReviewCandidatesFileName,
            restorationToken: restorationToken, ownerSubject: { $0.ownerSubject })
    }

    /// Fingerprints ownerless Share-queue rows so deletion can purge the
    /// pre-deletion legacy set without claiming later ownerless rows or
    /// another owner's items.
    ///
    /// Best-effort uncoordinated read: taking the Share write lock here
    /// deadlocks admitted late writers that already hold it. Existing files
    /// that cannot be read are named on the intent so purge can drop every
    /// ownerless row in them once they are readable. Prepare never throws
    /// for unreadable JSON; purge stays fail-closed.
    func ownerlessQueueSnapshotForAccountDeletion() throws -> PendingQueueAccountDeletionSnapshot {
        var keys = Set<String>()
        var unreadable = Set<String>()
        for name in [SAVEProductionConfig.pendingPlacesFileName, SAVEProductionConfig.pendingReviewCandidatesFileName] {
            guard let url = pendingFileURL(named: name) else { throw SaveLocalVaultError.storageUnavailable }
            guard fileManager.fileExists(atPath: url.path) else { continue }
            guard let data = try? Data(contentsOf: url),
                  let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                unreadable.insert(name)
                continue
            }
            keys.formUnion(rows.compactMap(Self.ownerlessQueueItemKey))
        }
        return PendingQueueAccountDeletionSnapshot(
            ownerlessItemKeys: keys,
            unreadableFileNames: unreadable
        )
    }

    func ownerlessItemKeysForAccountDeletion() throws -> Set<String> {
        try ownerlessQueueSnapshotForAccountDeletion().ownerlessItemKeys
    }

    /// Runs after the deleted owner's Share cache is invalidated. The same
    /// per-file lock as Share append orders already-admitted writers before this
    /// purge. Remove the deleted owner and snapshotted pre-deletion ownerless
    /// rows. Keep later ownerless rows, other owners and unrecognized fields.
    func purgeAccountDeletionItems(
        belongingTo owner: String,
        initialOwnerlessItemKeys: Set<String> = [],
        unreadableFileNames: Set<String> = []
    ) throws {
        guard let firstURL = pendingFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else {
            throw SaveLocalVaultError.storageUnavailable
        }
        let container = Self.canonicalContainer(for: firstURL)
        Self.restorationGenerations[container, default: [:]][owner, default: 0] += 1
        try withAccountDeletionQueueFiles(writeChanges: true) { fileName, rows in
            rows.filter { row in
                if let subject = row["ownerSubject"] as? String, !subject.isEmpty {
                    return subject != owner
                }
                if unreadableFileNames.contains(fileName) { return false }
                guard let key = Self.ownerlessQueueItemKey(row) else { return true }
                return !initialOwnerlessItemKeys.contains(key)
            }
        }
    }

    /// Stable identity for an ownerless pending place or Review row. Uses the
    /// on-disk JSON fields so snapshot and purge agree after a rewrite.
    static func ownerlessQueueItemKey(_ row: [String: Any]) -> String? {
        if let subject = row["ownerSubject"] as? String, !subject.isEmpty { return nil }
        let name = (row["name"] as? String) ?? (row["candidateName"] as? String) ?? ""
        let address = row["address"] as? String ?? ""
        let sourceURL = row["sourceURL"] as? String ?? ""
        let sourceText = row["sourceText"] as? String ?? ""
        let savedAt: String
        if let number = row["savedAt"] as? NSNumber {
            savedAt = String(format: "%.5f", number.doubleValue)
        } else if let raw = row["savedAt"] as? String {
            savedAt = raw
        } else {
            savedAt = ""
        }
        let localID = row["localVaultRecordID"] as? String ?? ""
        return [name, address, sourceURL, sourceText, savedAt, localID].joined(separator: "\u{1e}")
    }

    private func withAccountDeletionQueueFiles(
        writeChanges: Bool,
        _ body: (String, [[String: Any]]) throws -> [[String: Any]]
    ) throws {
        for name in [SAVEProductionConfig.pendingPlacesFileName, SAVEProductionConfig.pendingReviewCandidatesFileName] {
            guard let url = pendingFileURL(named: name) else { throw SaveLocalVaultError.storageUnavailable }
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
                do {
                    guard fileManager.fileExists(atPath: coordinatedURL.path) else { return }
                    let data = try Data(contentsOf: coordinatedURL)
                    guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let next = try body(name, rows)
                    guard writeChanges, next.count != rows.count else { return }
                    try JSONSerialization.data(withJSONObject: next, options: [.sortedKeys])
                        .write(to: coordinatedURL, options: .atomic)
                } catch { writeError = error }
            }
            if let coordinationError { throw coordinationError }
            if let writeError { throw writeError }
        }
    }

    private func consumePendingArray<Element: Codable>(named fileName: String, as elementType: Element.Type, accepts: (Element) -> Bool) -> [Element] {
        guard let url = pendingFileURL(named: fileName) else { return [] }
        var result: [Element] = []
        coordinate(url: url, purpose: "consume \(fileName)") {
            guard fileManager.fileExists(atPath: url.path) else { return }
            do {
                let items = try loadArray([Element].self, from: url)
                let retained = items.filter { !accepts($0) }
                if retained.isEmpty {
                    try fileManager.removeItem(at: url)
                } else {
                    try JSONEncoder().encode(retained).write(to: url, options: [.atomic])
                }
                result = items.filter(accepts)
            } catch {
                print("PendingPlaceImportService: preserving unreadable \(fileName): \(error)")
                result = []
            }
        }
        return result
    }

    private func appendPendingArray<Element: Codable>(
        _ items: [Element], named fileName: String,
        restorationToken: PendingImportRestorationToken?, ownerSubject: (Element) -> String?
    ) {
        guard !items.isEmpty, let url = pendingFileURL(named: fileName) else { return }
        coordinate(url: url, purpose: "append \(fileName)") {
            do {
                let container = Self.canonicalContainer(for: url)
                let retained = items.filter { item in
                    guard let token = restorationToken else { return true }
                    let subject = ownerSubject(item)
                    let owner: String?
                    if let subject, !subject.isEmpty {
                        owner = subject
                    } else {
                        owner = token.consumingOwner
                    }
                    guard let owner, !owner.isEmpty else { return true }
                    return token.containerURL == container &&
                        token.ownerGenerations[owner, default: 0] ==
                        Self.restorationGenerations[container, default: [:]][owner, default: 0]
                }
                guard !retained.isEmpty else { return }
                try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let existing = try loadArray([Element].self, from: url)
                let data = try JSONEncoder().encode(existing + retained)
                try data.write(to: url, options: [.atomic])
            } catch {
                print("PendingPlaceImportService: failed to append \(fileName): \(error)")
            }
        }
    }

    private func loadArray<Element: Decodable>(_ type: [Element].Type, from url: URL) throws -> [Element] {
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    private func coordinate(url: URL, purpose: String, _ work: () -> Void) -> Bool {
#if DEBUG
        if forceCoordinationFailure { return false }
#endif
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { _ in
            work()
        }
        if let coordinationError {
            print("PendingPlaceImportService: failed to coordinate \(purpose): \(coordinationError)")
            return false
        }
        return true
    }

    private func pendingFileURL(named fileName: String) -> URL? {
        if let overrideContainerURL {
            return overrideContainerURL.appendingPathComponent(fileName)
        }
        guard let containerURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: SAVEProductionConfig.appGroupSuiteName) else {
            return nil
        }
        return containerURL.appendingPathComponent(fileName)
    }
}

extension Place {
    static func from(_ pendingPlace: PendingSharedPlace, id: UUID = UUID()) -> Place {
        let hasSource = pendingPlace.sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let linkNote = ImportedLinkNote.normalizedURL(pendingPlace.sourceURL)
        let normalizedCoordinateSystem: PlaceCoordinateSystem? = {
            guard let raw = pendingPlace.coordinateSystem?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased(),
                !raw.isEmpty else {
                return nil
            }
            switch raw {
            case "GCJ-02", "GCJ02":
                return .gcj02
            case "BD-09", "BD09":
                return .bd09
            case "WGS84", "WGS-84":
                return .wgs84
            default:
                return PlaceCoordinateSystem(rawValue: raw)
            }
        }()
        let normalizedProvider: PlaceMatchProvider? = {
            guard let raw = pendingPlace.locationProvider?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
                !raw.isEmpty else {
                return nil
            }
            return PlaceMatchProvider(rawValue: raw)
        }()
        let providerPlaceId = pendingPlace.providerPlaceId
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let providerMapUrl = pendingPlace.providerMapUrl
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let resolvedStatus: PlaceStatus = {
            switch pendingPlace.visitStatus?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "visited":
                return .visited
            default:
                return .wantToGo
            }
        }()
        return Place(
            id: id,
            name: pendingPlace.name,
            address: pendingPlace.address,
            latitude: pendingPlace.latitude,
            longitude: pendingPlace.longitude,
            googlePlaceId: pendingPlace.googlePlaceId,
            category: PlaceCategory(rawValue: pendingPlace.category) ?? .food,
            status: resolvedStatus,
            rating: nil,
            note: hasSource ? linkNote : pendingPlace.sourceText,
            sourceUrl: pendingPlace.sourceURL,
            sourcePlatform: SourcePlatform.from(urlString: pendingPlace.sourceURL),
            coordinateSystem: normalizedCoordinateSystem,
            locationProvider: normalizedProvider,
            providerPlaceId: providerPlaceId,
            providerMapUrl: providerMapUrl,
            sourceImageUrl: nil,
            extractedDishes: pendingPlace.dishes,
            priceRange: pendingPlace.priceRange,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: pendingPlace.openingHours ?? pendingPlace.weekdayHours?.joined(separator: "\n"),
            createdAt: pendingPlace.savedAt,
            openingPeriods: pendingPlace.openingPeriods,
            weekdayHours: pendingPlace.weekdayHours,
            reservable: pendingPlace.reservable,
            bookingUrl: pendingPlace.bookingUrl,
            bookingProvider: pendingPlace.bookingProvider,
            hoursRefreshedAt: pendingPlace.hoursRefreshedAt ?? ((pendingPlace.openingPeriods?.isEmpty == false || pendingPlace.weekdayHours?.isEmpty == false || pendingPlace.openingHours != nil) ? pendingPlace.savedAt : nil),
            visitedAt: resolvedStatus == .visited ? pendingPlace.savedAt : nil
        )
    }

    static func from(
        _ candidate: PlaceReviewCandidate,
        refinedMatch: GooglePlaceMatch? = nil,
        nameOverride: String? = nil
    ) -> Place {
        let trimmedNameOverride = nameOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String
        if let trimmedNameOverride, !trimmedNameOverride.isEmpty {
            displayName = trimmedNameOverride
        } else {
            displayName = refinedMatch?.name ?? candidate.name
        }

        let legacySourceURL = sourceURL(from: candidate.evidence)
        let classified = Place.classifiedSourceLines(candidate.evidence)
        // Unplaced can be a recovery snapshot of a real user's edited memory.
        // Only fresh, explicitly linked imports adopt the URL-only note policy.
        let hasSource = !candidate.isUnplacedInbox && ImportedLinkNote.hasExplicitSource(in: candidate.evidence)
        let linkNote = hasSource ? ImportedLinkNote.explicitURL(in: candidate.evidence) : nil
        let sourceURL = hasSource ? linkNote : legacySourceURL
        let sourceEvidence = hasSource ? ImportedLinkNote.evidencePreservingProse(classified) : classified.additional
        let additional = sourceEvidence.filter { line in
            guard let sourceURL else { return true }
            return line != "Source URL: \(sourceURL)"
        }
        let providerLocation = candidate.providerLocation
        let latitude = refinedMatch?.latitude ?? candidate.latitude ?? providerLocation?.latitude ?? 0
        let longitude = refinedMatch?.longitude ?? candidate.longitude ?? providerLocation?.longitude ?? 0
        let coordinateSystem: PlaceCoordinateSystem = refinedMatch != nil || candidate.hasReliableCoordinates
            ? .wgs84
            : (providerLocation?.coordinateSystem ?? .wgs84)
        let resolvedStatus: PlaceStatus = candidate.evidence.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare("Intent: visited") == .orderedSame
        } ? .visited : .wantToGo
        var place = Place(
            id: UUID(),
            name: displayName,
            address: refinedMatch?.address ?? candidate.address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: refinedMatch?.id ?? candidate.googlePlaceId,
            category: PlaceCategory.from(googleTypes: refinedMatch?.types ?? []) ?? candidate.category ??
                PlaceCategory.inferred(from: "\(candidate.name) \(candidate.address)"),
            status: resolvedStatus,
            rating: nil,
            note: hasSource ? linkNote : classified.note,
            sourceUrl: sourceURL,
            sourcePlatform: SourcePlatform.from(urlString: sourceURL),
            coordinateSystem: coordinateSystem,
            locationProvider: providerLocation?.provider,
            providerPlaceId: providerLocation?.providerPlaceID,
            providerMapUrl: providerLocation?.mapURL?.absoluteString,
            sourceImageUrl: nil,
            extractedDishes: candidate.recommendedItems.map(\.name).nilIfEmpty,
            priceRange: nil,
            recommender: candidate.sourceHandle,
            googleRating: refinedMatch?.rating,
            googlePriceLevel: refinedMatch?.priceLevel,
            openingHours: candidate.openingHours ?? candidate.weekdayHours?.joined(separator: "\n"),
            createdAt: candidate.createdAt,
            visibility: .privateMemory,
            socialSignal: nil,
            placeHighlights: candidate.placeHighlights.nilIfEmpty,
            recommendedItems: candidate.recommendedItems.nilIfEmpty,
            vibeTags: candidate.vibeTags.nilIfEmpty,
            accessNotes: candidate.accessNotes.nilIfEmpty,
            sourceHandle: candidate.sourceHandle,
            additionalSourceEvidence: additional.nilIfEmpty,
            openingPeriods: candidate.openingPeriods,
            weekdayHours: candidate.weekdayHours,
            reservable: candidate.reservable,
            bookingUrl: candidate.bookingUrl,
            bookingProvider: candidate.bookingProvider,
            hoursRefreshedAt: candidate.hoursRefreshedAt ?? ((candidate.openingPeriods?.isEmpty == false || candidate.weekdayHours?.isEmpty == false || candidate.openingHours != nil) ? candidate.createdAt : nil),
            visitedAt: resolvedStatus == .visited ? candidate.createdAt : nil
        )
        place.providerMapUrl = place.confirmableProviderMapUrl
        return place
    }

    var pendingDeduplicationKey: String {
        if let normalizedSourceURL = sourceUrl?.normalizedDeduplicationURLString() {
            return "\(normalizedSourceURL)|\(name.normalizedVenueIdentity)|\(address.normalizedVenueIdentity)"
        }
        return "\(name)|\(address)|\(createdAt.timeIntervalSince1970)"
    }

    func matches(_ pendingPlace: PendingSharedPlace) -> Bool {
        matches(Place.from(pendingPlace))
    }

    func matches(_ other: Place) -> Bool {
        if id == other.id { return true }
        func nonEmpty(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        if let provider = locationProvider, provider == other.locationProvider,
           let left = nonEmpty(providerPlaceId), let right = nonEmpty(other.providerPlaceId) {
            return left == right
        }
        if let left = nonEmpty(googlePlaceId), let right = nonEmpty(other.googlePlaceId) {
            return left == right
        }
        // A post may recommend multiple venues; proximity alone may be a mall.
        let leftName = name.normalizedVenueIdentity
        guard !leftName.isEmpty, leftName == other.name.normalizedVenueIdentity else { return false }
        if hasValidCoordinate && other.hasValidCoordinate {
            if resolvedCoordinateSystem == other.resolvedCoordinateSystem {
                return CLLocation(latitude: latitude, longitude: longitude).distance(
                    from: CLLocation(latitude: other.latitude, longitude: other.longitude)
                ) < 120
            }
            guard isMapKitMappable && other.isMapKitMappable else { return false }
            let left = wgs84Coordinate
            let right = other.wgs84Coordinate
            return CLLocation(latitude: left.latitude, longitude: left.longitude).distance(
                from: CLLocation(latitude: right.latitude, longitude: right.longitude)
            ) < 120
        }
        let leftAddress = address.normalizedVenueIdentity
        return !leftAddress.isEmpty && leftAddress == other.address.normalizedVenueIdentity
    }

    /// Same-ID collision, or the same venue after a successful retry minted a
    /// new stamp. Refresh must not use the identity branch: a capped merge
    /// onto an existing stamp remints Unplaced and must stay visible.
    func coversUnplacedInbox(_ candidate: PlaceReviewCandidate) -> Bool {
        guard candidate.isUnplacedInbox else { return false }
        if savedIDs.contains(candidate.id) { return true }
        return matches(Place.from(candidate))
    }

}

private func sourceURL(from evidence: [String]) -> String? {
    for line in evidence {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("source url:") || lowered.hasPrefix("source:") {
            let value = trimmed
                .split(separator: ":", maxSplits: 1)
                .dropFirst()
                .joined(separator: ":")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isHTTPURL(value) { return value }
        }
    }
    // Explicit provenance wins over URLs inside quoted caption text, including
    // evidence merged before the source marker was added.
    for line in evidence {
        if let url = SaveSourceHandle.firstHTTPURL(in: line) { return url }
    }
    return nil
}

private let sharedHTTPLinkDetector: NSDataDetector? = try? NSDataDetector(
    types: NSTextCheckingResult.CheckingType.link.rawValue
)

private func isHTTPURL(_ value: String) -> Bool {
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return false }
    return scheme == "http" || scheme == "https"
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}

extension PlaceCategory {
    static func from(pointOfInterestCategory category: MKPointOfInterestCategory?) -> PlaceCategory? {
        guard let category else { return nil }
        return fromPOIText(category.rawValue)
    }

    static func from(googleTypes types: [String]) -> PlaceCategory? {
        fromPOIText(types.joined(separator: " "))
    }

    static func poiFirst(
        pointOfInterestCategory: MKPointOfInterestCategory?,
        googleTypes: [String] = [],
        fallbackText: String
    ) -> PlaceCategory {
        if let category = from(pointOfInterestCategory: pointOfInterestCategory) {
            return category
        }
        if let category = from(googleTypes: googleTypes) {
            return category
        }
        return inferred(from: fallbackText)
    }

    private static let stayRegex = try! NSRegularExpression(pattern: #"\b(airbnb|stay|hotel|resort|villa|motel|lodge|inn|glamping|retreat)\b|住宿|飯店|酒店|旅館|民宿"#)
    private static let cafeRegex = try! NSRegularExpression(pattern: #"\b(cafe|coffee|bakery|boba|milk tea|teahouse|tea house|dessert|patisserie|espresso)\b|咖啡|奶茶|珍珠|甜點|甜点|烘焙|麵包|面包"#)
    private static let foodRegex = try! NSRegularExpression(pattern: #"\b(restaurant|food|eat|dining|dinner|lunch|breakfast|brunch|sushi|ramen|noodle|pizza|taco|burger|sandwich|bbq|barbecue|steak|hot pot|sukiyaki|yakiniku|izakaya)\b|餐廳|餐厅|美食|料理|燒肉|烧肉|火鍋|火锅|壽喜燒|寿喜烧|牛舌|拉麵|拉面|壽司|寿司"#)
    private static let barRegex = try! NSRegularExpression(pattern: #"\b(bar|pub|cocktail|wine|brewery|tavern|speakeasy|nightlife)\b|酒吧|調酒|调酒|啤酒|葡萄酒"#)
    private static let shoppingRegex = try! NSRegularExpression(pattern: #"\b(shop|store|market|mall|boutique|bookstore|pharmacy|spa|salon|massage|barber|beauty|fitness|gym|yoga|wellness|clinic|bank|atm|laundry)\b|商店|市場|市场|購物|购物|按摩|美容|健身|藥局|药房|銀行|银行"#)
    private static let attractionRegex = try! NSRegularExpression(pattern: #"\b(museum|park|event|gallery|festival|summit|conference|theater|theatre|cinema|movie|stadium|zoo|aquarium|beach|landmark|monument|temple|shrine|church|library|school|university|airport|station|pier|garden)\b|博物館|博物馆|公園|公园|展覽|展览|景點|景点|寺|機場|机场|車站|车站"#)

    private static let poiCafeRegex = try! NSRegularExpression(pattern: #"cafe|coffee|bakery|tea|dessert|patisserie"#)
    private static let poiFoodRegex = try! NSRegularExpression(pattern: #"restaurant|meal|food|foodtruck"#)
    private static let poiBarRegex = try! NSRegularExpression(pattern: #"bar|nightlife|brewery|winery|liquor|pub"#)
    private static let poiStayRegex = try! NSRegularExpression(pattern: #"lodging|hotel|motel|resort|campground"#)
    private static let poiShoppingRegex = try! NSRegularExpression(pattern: #"store|shop|mall|market|pharmacy|supermarket|spa|fitness|beauty|salon|massage|gym|bank|atm|laundry"#)
    private static let poiAttractionRegex = try! NSRegularExpression(pattern: #"museum|park|tourist|attraction|gallery|zoo|aquarium|theater|theatre|cinema|movie|stadium|airport|school|university|library|hospital|doctor|dentist|parking|station|transit|charger|evcharger|gas|post|courthouse|government|cityhall|police|fire|religious|church|worship|nationalpark|amusementpark|fairground|conventioncenter|musicvenue|publictransport|landmark|beach"#)

    static func inferred(from content: String, fallback: PlaceCategory = .food) -> PlaceCategory {
        let lowercased = content
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
        let range = NSRange(lowercased.startIndex..<lowercased.endIndex, in: lowercased)

        if stayRegex.firstMatch(in: lowercased, range: range) != nil {
            return .stay
        }
        if cafeRegex.firstMatch(in: lowercased, range: range) != nil {
            return .cafe
        }
        if foodRegex.firstMatch(in: lowercased, range: range) != nil {
            return .food
        }
        if barRegex.firstMatch(in: lowercased, range: range) != nil {
            return .bar
        }
        if shoppingRegex.firstMatch(in: lowercased, range: range) != nil {
            return .shopping
        }
        if attractionRegex.firstMatch(in: lowercased, range: range) != nil {
            return .attraction
        }

        return fallback
    }

    static func inferredMapCategory(
        title: String,
        subtitle: String,
        pointOfInterestCategory: String?,
        fallback: PlaceCategory
    ) -> PlaceCategory {
        let poi = pointOfInterestCategory?
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased() ?? ""

        if let category = fromPOIText(poi) { return category }

        return inferred(
            from: "\(title) \(subtitle) \(pointOfInterestCategory ?? "")",
            fallback: fallback
        )
    }

    private static func fromPOIText(_ value: String) -> PlaceCategory? {
        let normalized = value
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
        guard !normalized.isEmpty else { return nil }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)

        if poiCafeRegex.firstMatch(in: normalized, range: range) != nil {
            return .cafe
        }
        if poiFoodRegex.firstMatch(in: normalized, range: range) != nil {
            return .food
        }
        if poiBarRegex.firstMatch(in: normalized, range: range) != nil {
            return .bar
        }
        if poiStayRegex.firstMatch(in: normalized, range: range) != nil {
            return .stay
        }
        if poiShoppingRegex.firstMatch(in: normalized, range: range) != nil {
            return .shopping
        }
        if poiAttractionRegex.firstMatch(in: normalized, range: range) != nil {
            return .attraction
        }

        return nil
    }
}

extension PendingSharedPlace {
    var deduplicationKey: String {
        if let normalizedSourceURL = sourceURL?.normalizedDeduplicationURLString() {
            return "\(ownerSubject ?? "")|\(normalizedSourceURL)|\(name.normalizedVenueIdentity)|\(address.normalizedVenueIdentity)"
        }
        return "\(ownerSubject ?? "")|\(name)|\(address)|\(savedAt.timeIntervalSince1970)"
    }
}

extension SourcePlatform {
    static func from(urlString: String?) -> SourcePlatform {
        guard let url = urlString.flatMap(URL.init(string:)),
              let host = url.host()?.lowercased() else {
            return .other
        }
        if host.matchesDomain("instagram.com") { return .instagram }
        if host.matchesDomain("threads.net") || host.matchesDomain("threads.com") { return .threads }
        if host.matchesDomain("tiktok.com") { return .tiktok }
        if host.matchesDomain("xiaohongshu.com") || host.matchesDomain("xhslink.com") { return .xiaohongshu }
        if host.matchesDomain("douyin.com") || host.matchesDomain("iesdouyin.com") { return .douyin }
        if host.matchesDomain("dianping.com") || host.matchesDomain("dpurl.cn") { return .dianping }
        if host.matchesDomain("meituan.com") { return .meituan }
        if host.matchesDomain("ele.me") { return .taobaoInstantCommerce }
        if host.matchesDomain("amap.com") { return .amap }
        if host.matchesDomain("map.baidu.com") { return .baidu }
        if host.matchesDomain("maps.apple.com") { return .appleMaps }
        if host.isGoogleMapsHost(path: url.path, queryItems: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems) {
            return .googleMaps
        }
        return .other
    }
}

private extension String {
    func normalizedDeduplicationURLString() -> String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              components.scheme != nil,
              components.host != nil else {
            return nil
        }

        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()

        while components.path.count > 1, components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        if components.path == "/" {
            components.path = ""
        }

        components.queryItems = components.queryItems?
            .filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && name != "fbclid"
            }
            .sorted { lhs, rhs in
                let lhsName = lhs.name.lowercased()
                let rhsName = rhs.name.lowercased()
                if lhsName != rhsName {
                    return lhsName < rhsName
                }
                return (lhs.value ?? "") < (rhs.value ?? "")
            }

        if components.queryItems?.isEmpty == true {
            components.queryItems = nil
        }

        return components.string
    }

    func matchesDomain(_ domain: String) -> Bool {
        self == domain || hasSuffix(".\(domain)")
    }

    func isGoogleMapsHost(path: String, queryItems: [URLQueryItem]?) -> Bool {
        if self == "maps.google.com" {
            return true
        }

        let lowercasedPath = path.lowercased()
        if matchesDomain("google.com"), lowercasedPath.hasPrefix("/maps") {
            return true
        }

        if matchesDomain("maps.app.goo.gl") {
            return true
        }

        guard self == "goo.gl" || self == "g.co" else {
            return false
        }

        return lowercasedPath.contains("maps") || (queryItems ?? []).contains { item in
            let name = item.name.lowercased()
            return name == "q" || name == "ll"
        }
    }
}

extension String {
    private static let venueIdentityLocale = Locale(identifier: "en_US_POSIX")
    private static let venueIdentityAlphanumerics = CharacterSet.alphanumerics

    var normalizedVenueIdentity: String {
        // Keep word boundaries: "AB-C" and "A-BC" stay distinct. Mirrors
        // backend savedPlaceLimit.normalized (separators → one space;
        // Latin/Greek/Cyrillic combining marks fold away, other marks stay).
        guard !isEmpty else { return "" }
        if utf8.allSatisfy({ $0 < 0x80 }) {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(utf8.count)
            var pendingSpace = false
            for byte in utf8 {
                let lower: UInt8
                if byte >= 65 && byte <= 90 {
                    lower = byte + 32
                } else if (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) {
                    lower = byte
                } else {
                    pendingSpace = true
                    continue
                }
                if pendingSpace, !bytes.isEmpty { bytes.append(32) }
                bytes.append(lower)
                pendingSpace = false
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        let folded = folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Self.venueIdentityLocale
        )
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(folded.unicodeScalars.count)
        var pendingSpace = false
        let alphanumerics = Self.venueIdentityAlphanumerics
        for scalar in folded.unicodeScalars {
            if alphanumerics.contains(scalar) {
                if pendingSpace, !scalars.isEmpty { scalars.append(" ") }
                scalars.append(scalar)
                pendingSpace = false
            } else {
                pendingSpace = true
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

/// Memory identity removes only known tracking parameters, retaining query
/// values that may select a different post or venue.
enum SaveSourceIdentity {
    static func text(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .lowercased()
    }

    static func url(_ value: String?) -> String? {
        guard let value, var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = scheme
        parts.host = host
        let tracking: Set<String> = ["fbclid", "gclid", "igshid", "igsh", "mc_cid", "mc_eid"]
        parts.queryItems = parts.queryItems?.filter {
            !$0.name.lowercased().hasPrefix("utm_") && !tracking.contains($0.name.lowercased())
        }.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return ($0.value ?? "") < ($1.value ?? "")
        }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }
}
