import Foundation
import CoreGraphics
import CoreLocation
import MapKit

// MARK: - Protocol

protocol GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch]
    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails
    func photoURL(reference: String, maxWidth: Int) -> URL?
    func searchPlace(query: String, near: CLLocationCoordinate2D?, includePhotos: Bool) async throws -> [GooglePlaceMatch]
    func getPlaceDetails(placeId: String, includePhotos: Bool) async throws -> GooglePlaceDetails
}

extension GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?, includePhotos: Bool) async throws -> [GooglePlaceMatch] {
        try await searchPlace(query: query, near: near)
    }

    func getPlaceDetails(placeId: String, includePhotos: Bool) async throws -> GooglePlaceDetails {
        try await getPlaceDetails(placeId: placeId)
    }
}

// MARK: - Models

struct GooglePlaceMatch: Identifiable, Codable {
    let id: String // placeId
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var rating: Double?
    var reviewCount: Int? = nil
    var priceLevel: Int?
    var photoReference: String? = nil
    var types: [String] = []
}

struct GooglePlaceDetails: Codable {
    var placeId: String
    var name: String
    var formattedAddress: String
    var latitude: Double
    var longitude: Double
    var rating: Double?
    var priceLevel: Int?
    var openingHours: [String]?
    var phoneNumber: String?
    var websiteUrl: String?
    var photoReferences: [String]?
    var types: [String] = []
    /// Structured `opening_hours.periods`, when Google returns them. The flat
    /// `openingHours` strings stay for display; the planner needs these.
    var openingPeriods: [SavePlaceOpeningPeriod]? = nil
    /// Whether Google Places reports this venue accepts reservations.
    var reservable: Bool? = nil
    /// Session-only photo records with `html_attributions`. Never persist.
    var photos: [GooglePlacePhoto]? = nil
    /// Place Details `url` (legacy) / `googleMapsUri` (new). Session-only.
    var googleMapsUri: String? = nil
}

/// Pure classifier matching backend `shareQuickFacts.ts` booking domains so
/// already-paid Google Places `websiteUri` values persist booking URLs cleanly.
nonisolated enum SaveBookingURLClassifier {
    private static let exactBookingHosts: [(domain: String, provider: String)] = [
        ("inline.app", "inline"),
        ("tablecheck.com", "tablecheck"),
        ("tabelog.com", "tabelog"),
        ("resy.com", "resy"),
        ("sevenrooms.com", "sevenrooms"),
        ("eztable.com", "eztable"),
    ]

    static func classify(_ rawURL: String?) -> (url: String, provider: String)? {
        guard let trimmed = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 512,
              let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              host.contains(".") else {
            return nil
        }
        for entry in exactBookingHosts {
            if host == entry.domain || host.hasSuffix(".\(entry.domain)") {
                return (url.absoluteString, entry.provider)
            }
        }
        if host.range(of: #"^(?:[a-z0-9-]+\.)*opentable\.[a-z]{2,3}(?:\.[a-z]{2})?$"#, options: .regularExpression) != nil {
            return (url.absoluteString, "opentable")
        }
        return nil
    }
}

struct GooglePlacePhoto: Codable, Hashable {
    var photoReference: String
    var htmlAttributions: [String] = []
    var authorAttributions: [GooglePlacePhotoAuthor]? = nil
    var googleMapsUri: String? = nil
}

struct GooglePlacePhotoAuthor: Codable, Hashable, Sendable {
    var displayName: String
    var uri: URL?
}

/// Session-only Google photo metadata keyed by the key-stripped photo URL.
struct GooglePlacePhotoRecord: Hashable, Sendable {
    var url: URL
    var authors: [GooglePlacePhotoAuthor]
    var googleMapsURI: URL?
}

nonisolated enum GoogleMapsPlatformAvailability {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var territory: (code: String, observedAt: Date)?
    static let maxAge: TimeInterval = 5 * 60

    /// Only a fresh country resolved from an authorized physical location may
    /// permit Google requests. Device language/region is never territory proof.
    static func isAllowed(at now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let territory else { return false }
        return isAllowed(regionCode: territory.code, observedAt: territory.observedAt, at: now)
    }

    static func isAllowed(regionCode: String?, observedAt: Date = Date(), at now: Date = Date()) -> Bool {
        guard let code = regionCode?.uppercased(),
              Locale.isoRegionCodes.contains(code), code != "CN" else { return false }
        let age = now.timeIntervalSince(observedAt)
        return age >= -60 && age < maxAge
    }

    static func updateTerritory(regionCode: String?, observedAt: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        territory = regionCode.map { ($0.uppercased(), observedAt) }
    }
}

enum GoogleMapsAttributionMetrics {
    /// Official Places logo height range is 16–19dp.
    static let logoHeight: CGFloat = 18
    static let logoMinHeight: CGFloat = 16
    static let logoMaxHeight: CGFloat = 19
    static let clearSpaceLeading: CGFloat = 10
    static let clearSpaceTrailing: CGFloat = 10
    static let clearSpaceTop: CGFloat = 10
    static let clearSpaceBottom: CGFloat = 5
    static let minimumTapTarget: CGFloat = SaveLayout.minTap
    /// Card height: photo plus one 44pt attribution row (P1-5).
    static let carouselHeight: CGFloat = 156
    /// White type over light photos. 0.02 failed; 0.25 is the floor.
    /// 0.55 composites to ≥ 4.5:1 on the cream evidence fixture.
    static let gradientTopOpacity: Double = 0.55
    static let gradientBottomOpacity: Double = 0.82
    static let authorShadowOpacity: Double = 0.5
    /// Evidence / worst-case light photo (cream paper).
    static let lightPhotoCream = (r: 0.93, g: 0.90, b: 0.82)
}

enum GoogleMapsAttributionContrast {
    static func relativeLuminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.r) + 0.7152 * channel(rgb.g) + 0.0722 * channel(rgb.b)
    }

    static func ratio(
        foreground: (r: Double, g: Double, b: Double),
        background: (r: Double, g: Double, b: Double)
    ) -> Double {
        let first = relativeLuminance(foreground)
        let second = relativeLuminance(background)
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// White type over `overlayOpacity` black composited on `photo`.
    static func whiteTextRatio(
        photo: (r: Double, g: Double, b: Double),
        overlayOpacity: Double
    ) -> Double {
        let remain = 1 - overlayOpacity
        let background = (r: photo.r * remain, g: photo.g * remain, b: photo.b * remain)
        return ratio(foreground: (r: 1, g: 1, b: 1), background: background)
    }
}

enum GooglePlacesHTMLAttribution {
    static func authors(from htmlAttributions: [String]) -> [GooglePlacePhotoAuthor] {
        htmlAttributions.compactMap { raw in
            let html = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !html.isEmpty else { return nil }
            if let link = firstLink(in: html) {
                return GooglePlacePhotoAuthor(displayName: link.name, uri: link.uri)
            }
            let name = unescape(stripTags(html))
            guard !name.isEmpty else { return nil }
            return GooglePlacePhotoAuthor(displayName: name, uri: nil)
        }
    }

    static func mapsURL(placeId: String?, explicit: String? = nil) -> URL? {
        if let explicit, let url = URL(string: explicit.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return url
        }
        let trimmed = placeId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "query", value: "place_id:\(trimmed)"),
            URLQueryItem(name: "query_place_id", value: trimmed),
        ]
        return components?.url
    }

    private static func firstLink(in html: String) -> (name: String, uri: URL?)? {
        let pattern = #"<a[^>]*href=["']([^"']+)["'][^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, options: [], range: range),
              let hrefRange = Range(match.range(at: 1), in: html),
              let nameRange = Range(match.range(at: 2), in: html)
        else { return nil }
        let name = unescape(stripTags(String(html[nameRange])))
        guard !name.isEmpty else { return nil }
        return (name, URL(string: String(html[hrefRange])))
    }

    private static func stripTags(_ value: String) -> String {
        value.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}

enum GooglePlacePhotoSessionStore {
    private static let lock = NSLock()
    private static var records: [URL: GooglePlacePhotoRecord] = [:]

    static func remember(_ photos: [GooglePlacePhotoRecord]) {
        lock.lock()
        defer { lock.unlock() }
        for photo in photos {
            records[GooglePlacesPhotoURL.persistableURL(photo.url)] = photo
        }
    }

    static func record(for url: URL) -> GooglePlacePhotoRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[GooglePlacesPhotoURL.persistableURL(url)]
    }

    static func resetForTests() {
        lock.lock()
        records.removeAll()
        lock.unlock()
    }
}

enum PlaceMatchProvider: String, Codable, Hashable {
    case googlePlaces = "google_places"
    case appleMaps = "apple_maps"
    case amap
    case baidu

    var displayName: String {
        switch self {
        case .googlePlaces: return "Google Places"
        case .appleMaps: return "Apple Maps"
        case .amap: return "Amap"
        case .baidu: return "Baidu Maps"
        }
    }

    var refinementFailureMessage: String {
        switch self {
        case .googlePlaces: return "Google Places refine skipped or failed; confirm exact address/coordinates"
        case .appleMaps: return "Apple Maps refine skipped or failed; confirm exact address/coordinates"
        case .amap: return "Amap refine skipped or failed; confirm exact address/coordinates"
        case .baidu: return "Baidu Maps refine skipped or failed; confirm exact address/coordinates"
        }
    }
}

enum PlaceCoordinateSystem: String, Codable, Hashable {
    case wgs84 = "WGS84"
    case gcj02 = "GCJ-02"
    case bd09 = "BD-09"
}

struct PlaceProviderMatch: Identifiable, Codable, Hashable {
    let provider: PlaceMatchProvider
    let id: String
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var rating: Double?
    var reviewCount: Int?
    var priceLevel: Int?
    var types: [String]
    var coordinateSystem: PlaceCoordinateSystem
    var mapURL: String? = nil

    var coordinateEvidenceLabel: String {
        switch coordinateSystem {
        case .wgs84:
            return "\(provider.displayName) coordinates"
        case .gcj02, .bd09:
            return "\(provider.displayName) coordinates (\(coordinateSystem.rawValue))"
        }
    }
}

struct ChinaPlaceResolverConfigurationStatus: Equatable {
    var appleMapsAvailable: Bool
    var backendProxyConfigured: Bool
    var missingRequirements: [String]

    var configuredProviders: [String] {
        var providers: [String] = []
        if appleMapsAvailable { providers.append("apple_maps") }
        if backendProxyConfigured { providers.append("backend_proxy") }
        return providers
    }

    var canResolveChinaPOI: Bool {
        appleMapsAvailable || backendProxyConfigured
    }
}

enum ChinaPlaceResolverConfiguration {
    static func status(
        appleMapsAvailable: Bool = true,
        backendAPIBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
        accessTokenProviderConfigured: Bool = true
    ) -> ChinaPlaceResolverConfigurationStatus {
        let backendProxyConfigured = backendAPIBaseURL != nil && accessTokenProviderConfigured
        let missing = appleMapsAvailable || backendProxyConfigured
            ? []
            : ["Apple Maps availability or SAVE_API_URL with authenticated backend place resolver"]
        return ChinaPlaceResolverConfigurationStatus(
            appleMapsAvailable: appleMapsAvailable,
            backendProxyConfigured: backendProxyConfigured,
            missingRequirements: missing
        )
    }

}

protocol PlaceResolverServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch]
}

protocol AppleMapsPlaceSearchServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch]
}

protocol BackendPlaceResolverServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch]
}

// MARK: - Errors

enum GooglePlacesError: LocalizedError {
    case apiKeyMissing
    case noResults
    case networkError(Error)
    case apiError(String)

    var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            return "Google Places key missing. Gemini is configured separately, but Refine + Save requires GOOGLE_PLACES_API_KEY."
        case .noResults: return "No matching places found"
        case .networkError(let error): return "Network error: \(error.localizedDescription)"
        case .apiError(let msg): return "Places API: \(msg)"
        }
    }
}

enum BackendPlaceResolverError: LocalizedError {
    case notConfigured
    case noResults
    case apiError(String)
}

// MARK: - Provider Resolver

final class PlaceResolverService: PlaceResolverServiceProtocol {
    static let shared = PlaceResolverService()

    private let googlePlacesService: GooglePlacesServiceProtocol
    private let appleMapsPlaceSearchService: AppleMapsPlaceSearchServiceProtocol
    private let backendPlaceResolverService: BackendPlaceResolverServiceProtocol

    init(
        googlePlacesService: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        appleMapsPlaceSearchService: AppleMapsPlaceSearchServiceProtocol = AppleMapsPlaceSearchService.shared,
        backendPlaceResolverService: BackendPlaceResolverServiceProtocol = BackendPlaceResolverService.shared
    ) {
        self.googlePlacesService = googlePlacesService
        self.appleMapsPlaceSearchService = appleMapsPlaceSearchService
        self.backendPlaceResolverService = backendPlaceResolverService
    }

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
        try await SAVEAnalysisScope.current?.checkAllowed()
        var results: [PlaceProviderMatch] = []
        var seen = Set<String>()
        let shouldTryChinaProviders = Self.shouldTryChinaProviders(for: query)
        let googleFirst = Self.prefersGoogleBeforeChinaProviders(for: query)

        if googleFirst {
            if let googleMatches = try? await googlePlacesService.searchPlace(query: query, near: near) {
                append(googleMatches.map(\.providerMatch), to: &results, seen: &seen)
            }
            if results.isEmpty, shouldTryChinaProviders {
                try await SAVEAnalysisScope.current?.checkAllowed()
                if let appleMatches = try? await appleMapsPlaceSearchService.searchPlace(query: query, near: near) {
                    append(appleMatches, to: &results, seen: &seen)
                }
                try await SAVEAnalysisScope.current?.checkAllowed()
                if let proxyMatches = try? await backendPlaceResolverService.searchPlace(query: query, near: near) {
                    append(proxyMatches, to: &results, seen: &seen)
                }
            }
        } else {
            if shouldTryChinaProviders,
               let appleMatches = try? await appleMapsPlaceSearchService.searchPlace(query: query, near: near) {
                append(appleMatches, to: &results, seen: &seen)
            }

            try await SAVEAnalysisScope.current?.checkAllowed()
            if shouldTryChinaProviders,
               let proxyMatches = try? await backendPlaceResolverService.searchPlace(query: query, near: near) {
                append(proxyMatches, to: &results, seen: &seen)
            }

            try await SAVEAnalysisScope.current?.checkAllowed()
            if let googleMatches = try? await googlePlacesService.searchPlace(query: query, near: near) {
                append(googleMatches.map(\.providerMatch), to: &results, seen: &seen)
            }
        }

        try await SAVEAnalysisScope.current?.checkAllowed()
        guard !results.isEmpty else { throw GooglePlacesError.noResults }
        return PlaceSearchMatchRanker.rank(results, for: query, near: near)
    }

    static func chinaProviderConfigurationStatus() -> ChinaPlaceResolverConfigurationStatus {
        ChinaPlaceResolverConfiguration.status()
    }

    private func append(_ matches: [PlaceProviderMatch], to results: inout [PlaceProviderMatch], seen: inout Set<String>) {
        for match in matches {
            let key = "\(match.provider.rawValue):\(match.id)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            results.append(match)
        }
    }

    private static func shouldTryChinaProviders(for query: String) -> Bool {
        query.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(Int(scalar.value)) ||
                (0x3400...0x4DBF).contains(Int(scalar.value))
        }
    }

    /// Prefer Google Places (Traditional Chinese / Japanese) before China/Apple
    /// providers whenever the query targets Taiwan, Hong Kong, Macau, Japan, or
    /// uses Traditional Chinese without Mainland China location cues.
    static func prefersGoogleBeforeChinaProviders(for query: String) -> Bool {
        let nonMainlandCues = [
            "台灣", "臺灣", "台北", "臺北", "新北", "台中", "臺中", "台南", "臺南",
            "高雄", "桃園", "新竹", "基隆", "宜蘭", "花蓮", "台東", "臺東", "彰化",
            "嘉義", "屏東", "南投", "苗栗", "雲林", "澎湖", "金門", "馬祖",
            "香港", "澳門", "東京", "大阪", "京都", "福岡", "札幌", "沖繩"
        ]
        if nonMainlandCues.contains(where: { query.contains($0) }) { return true }
        let mainlandCues = [
            "北京", "上海", "广州", "廣州", "深圳", "成都", "杭州", "重庆", "重慶",
            "武汉", "武漢", "南京", "西安", "苏州", "蘇州", "厦门", "廈門", "青岛",
            "天津", "长沙", "長沙", "中国", "中國", "大陆", "大陸"
        ]
        if mainlandCues.contains(where: { query.contains($0) }) { return false }
        let hasKana = query.unicodeScalars.contains { (0x3040...0x30FF).contains(Int($0.value)) }
        if hasKana { return true }
        let hasHangul = query.unicodeScalars.contains { (0xAC00...0xD7AF).contains(Int($0.value)) }
        if hasHangul { return true }
        let traditionalMarkers = "臺灣臺北區縣鎮鄉號樓段巷弄館店燒麵飯湯鍋茶酒廳園場橋街頭門廣萬發來開關點體國樂書學醫機電網線車飛機場"
        if query.contains(where: { traditionalMarkers.contains($0) }) { return true }
        switch Self.resolvedLanguageCode() {
        case "zh-Hant", "ja", "ko":
            return true
        default:
            return false
        }
    }

    fileprivate static func resolvedLanguageCode(
        userDefaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch userDefaults.string(forKey: "save.appLanguage") {
        case "zh-Hant": return "zh-Hant"
        case "zh-Hans": return "zh-Hans"
        case "ja": return "ja"
        case "ko": return "ko"
        case "en": return "en"
        default:
            let supported = ["en", "zh-Hant", "zh-Hans", "ja", "ko"]
            return Bundle.preferredLocalizations(
                from: supported,
                forPreferences: preferredLanguages
            ).first ?? "en"
        }
    }
}

// MARK: - Apple Maps

final class AppleMapsPlaceSearchService: AppleMapsPlaceSearchServiceProtocol {
    static let shared = AppleMapsPlaceSearchService()

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        if let near {
            request.region = MKCoordinateRegion(
                center: near,
                span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
            )
        }

        let response = try await SAVEAnalysisScope.measure(.appleMaps) {
            try await MKLocalSearch(request: request).start()
        }
        let matches = response.mapItems.prefix(20).compactMap { item -> PlaceProviderMatch? in
            let rawName = (item.name ?? item.placemark.name ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = SavePlaceScriptNormalizer.normalizePlaceName(rawName)
            let coordinate = item.placemark.coordinate
            guard !name.isEmpty,
                  coordinate.latitude.isFinite,
                  coordinate.longitude.isFinite,
                  (-90...90).contains(coordinate.latitude),
                  (-180...180).contains(coordinate.longitude),
                  !(coordinate.latitude == 0 && coordinate.longitude == 0) else {
                return nil
            }

            let wgs84 = ChinaCoordinateTransform.wgs84Coordinate(
                fromMapKitLatitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
            let address = SavePlaceScriptNormalizer.normalizePlaceAddress(Self.address(from: item.placemark))
            let id = "apple-\(name.lowercased())-\(coordinate.latitude)-\(coordinate.longitude)"
            return PlaceProviderMatch(
                provider: .appleMaps,
                id: id,
                name: name,
                address: address,
                latitude: wgs84.latitude,
                longitude: wgs84.longitude,
                rating: nil,
                reviewCount: nil,
                priceLevel: nil,
                types: [item.pointOfInterestCategory?.rawValue].compactMap { $0 },
                coordinateSystem: .wgs84
            )
        }

        guard !matches.isEmpty else { throw GooglePlacesError.noResults }
        return Array(matches)
    }

    private static func address(from placemark: MKPlacemark) -> String {
        formattedAddress(
            subThoroughfare: placemark.subThoroughfare,
            thoroughfare: placemark.thoroughfare,
            subLocality: placemark.subLocality,
            locality: placemark.locality,
            administrativeArea: placemark.administrativeArea,
            postalCode: placemark.postalCode,
            country: placemark.country,
            isoCountryCode: placemark.isoCountryCode
        )
    }

    static func formattedAddress(
        subThoroughfare: String?,
        thoroughfare: String?,
        subLocality: String?,
        locality: String?,
        administrativeArea: String?,
        postalCode: String?,
        country: String?,
        isoCountryCode: String? = nil
    ) -> String {
        let street = [subThoroughfare, thoroughfare]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let resolvedAdmin: String? = {
            guard let rawAdmin = administrativeArea?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawAdmin.isEmpty else { return nil }
            let isTaiwan = isoCountryCode?.uppercased() == "TW"
                || country.flatMap(SaveAddressLocality.country(in:)) == "taiwan"
            if isTaiwan, let taiwanCity = SaveAddressLocality.taiwanMunicipality(forSubdivisionCode: rawAdmin) {
                return taiwanCity
            }
            return rawAdmin
        }()
        return [
            street,
            subLocality,
            locality,
            resolvedAdmin,
            postalCode,
            country
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { values, value in
                if !values.contains(value) { values.append(value) }
            }
            .joined(separator: ", ")
    }
}

// MARK: - Query Relevance, Branch Preservation & Location Ranking

/// Filters unrelated provider noise (e.g. `老山東牛肉麵` / `和牛涮` returned by
/// broad MapKit CJK search for `八和和牛`), preserves distinct branches (>= 150m)
/// while deduplicating cross-provider listings of the same venue, and orders
/// equal-tier matches nearest-first when `near` is available.
nonisolated enum PlaceSearchMatchRanker {
    static let samePlaceDedupeRadiusMeters: CLLocationDistance = 150

    private static let nonWordRegex = try! NSRegularExpression(
        pattern: #"[^\p{L}\p{N}]+"#
    )
    private static let addressCueTokens: Set<String> = [
        "rd", "road", "st", "street", "ave", "avenue", "blvd", "ln", "lane", "no"
    ]
    private static let genericCategoryTokens: Set<String> = [
        "coffee", "cafe", "bar", "restaurant", "tea", "hotel", "shop", "store",
        "bakery", "bistro", "grill", "kitchen", "house", "club", "lounge", "studio",
        "ramen", "sushi", "pizza", "burger", "bbq", "noodle", "noodles", "food",
        "brunch", "dessert", "park", "museum",
        "咖啡", "咖啡廳", "咖啡館", "咖啡店", "燒肉", "火鍋", "鍋物", "拉麵", "牛肉麵",
        "餐廳", "餐酒館", "居酒屋", "甜點", "麵包", "早餐", "早午餐", "茶", "奶茶",
        "飲料", "小吃", "宵夜", "酒吧", "飯店", "酒店", "公園", "市場", "景點", "博物館"
    ]

    private static let categoryTypeMap: [(tokens: Set<String>, providerTypes: Set<String>)] = [
        (["coffee", "cafe", "咖啡", "咖啡廳", "咖啡館", "咖啡店"], ["cafe", "coffee_shop", "coffee"]),
        (["bar", "lounge", "club", "酒吧", "餐酒館", "居酒屋"], ["bar", "night_club", "pub", "wine_bar"]),
        (["bakery", "dessert", "甜點", "麵包"], ["bakery", "dessert_shop", "pastry_shop", "cafe"]),
        (["tea", "茶", "奶茶", "飲料"], ["tea_house", "cafe", "coffee_shop", "beverage"]),
        (["hotel", "飯店", "酒店"], ["lodging", "hotel", "resort_hotel"]),
        (["park", "公園"], ["park"]),
        (["museum", "景點", "博物館"], ["museum", "tourist_attraction", "art_gallery"]),
        ([
            "restaurant", "bistro", "grill", "kitchen", "ramen", "sushi", "pizza",
            "burger", "bbq", "noodle", "noodles", "food", "brunch",
            "燒肉", "火鍋", "鍋物", "拉麵", "牛肉麵", "餐廳", "早餐", "早午餐", "小吃", "宵夜"
        ], ["restaurant", "food", "meal_takeaway", "meal_delivery", "ramen_restaurant", "japanese_restaurant", "chinese_restaurant", "cafe"]),
    ]

    private struct ScoredMatch {
        let match: PlaceProviderMatch
        let tier: Int
        let score: Double
        let distanceMeters: CLLocationDistance?
        let originalIndex: Int
        let compactName: String
        let location: CLLocation?
    }

    static func rank(
        _ matches: [PlaceProviderMatch],
        for query: String,
        near: CLLocationCoordinate2D?
    ) -> [PlaceProviderMatch] {
        guard !matches.isEmpty else { return [] }
        let normalizedQuery = normalize(query)
        let compactQuery = normalizedQuery.replacingOccurrences(of: " ", with: "")
        guard !compactQuery.isEmpty else { return matches }

        let queryTokens = tokens(from: normalizedQuery)
        let queryIsAddress = looksLikeAddressQuery(normalizedQuery, compact: compactQuery)
        let queryIsGenericCategory = !queryTokens.isEmpty && (
            genericCategoryTokens.contains(compactQuery)
                || queryTokens.allSatisfy { genericCategoryTokens.contains($0) }
        )
        let nearLocation: CLLocation? = near.flatMap { coord in
            isValidCoordinate(coord) ? CLLocation(latitude: coord.latitude, longitude: coord.longitude) : nil
        }

        let scored: [ScoredMatch] = matches.enumerated().map { index, match in
            let normName = normalize(match.name)
            let compName = normName.replacingOccurrences(of: " ", with: "")
            let normAddress = normalize(match.address)
            let compAddress = normAddress.replacingOccurrences(of: " ", with: "")
            var rel = relevance(
                queryNormalized: normalizedQuery,
                queryCompact: compactQuery,
                queryTokens: queryTokens,
                queryIsAddress: queryIsAddress,
                nameNormalized: normName,
                nameCompact: compName,
                addressNormalized: normAddress,
                addressCompact: compAddress
            )
            if rel.tier < 2,
               matchesProviderCategory(
                   match.types,
                   queryTokens: queryTokens,
                   compactQuery: compactQuery,
                   combinedNormalized: "\(normName) \(normAddress)",
                   combinedCompact: compName + compAddress,
                   isPureCategoryQuery: queryIsGenericCategory
               ) {
                rel = (2, 0.80)
            }
            let wgs = wgs84Coordinate(for: match)
            let location: CLLocation? = isValidCoordinate(wgs)
                ? CLLocation(latitude: wgs.latitude, longitude: wgs.longitude)
                : nil
            let distance: CLLocationDistance? = {
                guard let nearLocation, let location else { return nil }
                return nearLocation.distance(from: location)
            }()
            return ScoredMatch(
                match: match,
                tier: rel.tier,
                score: rel.score,
                distanceMeters: distance,
                originalIndex: index,
                compactName: compName,
                location: location
            )
        }

        let maxTier = scored.map(\.tier).max() ?? 0
        let filtered: [ScoredMatch]
        if queryIsGenericCategory {
            // For pure category queries (e.g. `咖啡`, `拉麵`, `coffee`), preserve all
            // provider-returned venues even when their names omit the category literal
            // (e.g. `路易莎` for `咖啡`).
            filtered = scored
        } else if maxTier >= 3 {
            // For single-token brand queries (e.g. `和牛涮` or `八和和牛`), once full
            // brand matches exist, drop partial-prefix lookalikes (`和牛燒肉`).
            // For multi-token queries (e.g. `八和和牛 安和`), retain Tier 2 sibling branches.
            let minTier = queryTokens.count == 1 ? 3 : 2
            filtered = scored.filter { $0.tier >= minTier }
        } else if maxTier == 2 {
            filtered = scored.filter { $0.tier >= 2 }
        } else if maxTier == 1 {
            filtered = scored.filter { $0.tier >= 1 }
        } else {
            filtered = scored
        }

        let sorted = filtered.sorted { lhs, rhs in
            if lhs.tier != rhs.tier {
                return lhs.tier > rhs.tier
            }
            if let lhsDist = lhs.distanceMeters, let rhsDist = rhs.distanceMeters {
                if abs(lhsDist - rhsDist) > 1.0 {
                    return lhsDist < rhsDist
                }
            } else if lhs.distanceMeters != nil || rhs.distanceMeters != nil {
                return lhs.distanceMeters != nil
            }
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.originalIndex < rhs.originalIndex
        }

        return deduplicatePreservingBranches(sorted).map(\.match)
    }

    private static func relevance(
        queryNormalized: String,
        queryCompact: String,
        queryTokens: [String],
        queryIsAddress: Bool,
        nameNormalized: String,
        nameCompact: String,
        addressNormalized: String,
        addressCompact: String
    ) -> (tier: Int, score: Double) {
        let combinedNormalized = "\(nameNormalized) \(addressNormalized)"
        let combinedCompact = nameCompact + addressCompact

        if !nameCompact.isEmpty {
            if nameCompact == queryCompact {
                return (3, 1.0)
            }
            if queryCompact.count >= 2, nameCompact.contains(queryCompact) {
                return (3, nameCompact.hasPrefix(queryCompact) ? 0.95 : 0.92)
            }
            if queryTokens.count == 1, nameCompact.count >= 2, queryCompact.contains(nameCompact) {
                let coverage = Double(nameCompact.count) / Double(max(queryCompact.count, 1))
                if coverage >= 0.5 || containsHan(nameCompact) {
                    return (3, 0.85 + 0.05 * coverage)
                }
            }
        }

        let tokensInName = queryTokens.filter { tokenMatches($0, inNormalized: nameNormalized, compact: nameCompact) }.count
        let tokensInCombined = queryTokens.filter { tokenMatches($0, inNormalized: combinedNormalized, compact: combinedCompact) }.count

        if queryTokens.count >= 2, tokensInCombined == queryTokens.count, tokensInName >= 1 {
            let nameRatio = Double(tokensInName) / Double(queryTokens.count)
            return (3, 0.88 + 0.08 * nameRatio)
        }

        // Tier 2 (strong sibling branch): multi-token query where one token covers >= 50%
        // of the venue name (e.g. `Starbucks Coffee` for `Starbucks Shibuya`). Kept below
        // Tier 3 complete matches so nearby wrong-city branches never outrank the requested branch.
        if queryTokens.count >= 2,
           !nameCompact.isEmpty,
           nameCompact.count >= 2,
           queryTokens.contains(where: { token in
               token == nameCompact || (token.count >= 2 && nameCompact.contains(token) && Double(token.count) / Double(nameCompact.count) >= 0.5)
           }),
           Double(tokensInCombined) / Double(queryTokens.count) >= 0.5 {
            return (2, 0.84)
        }

        // Tier 2: partial brand match — for CJK single-chunk queries require the
        // leading 2-char brand prefix plus >= 50% bigram recall (rejects `和牛涮`/`老山東牛肉麵` for `八和和牛`).
        if queryTokens.count == 1, containsHan(queryCompact), queryCompact.count >= 3, !nameCompact.isEmpty {
            let brandPrefix = String(queryCompact.prefix(2))
            let bigramRecall = cjkBigramRecall(query: queryCompact, target: nameCompact)
            if nameCompact.contains(brandPrefix), bigramRecall >= 0.5 {
                return (2, 0.65 + 0.18 * bigramRecall)
            }
        }

        if queryTokens.count >= 2, !nameCompact.isEmpty {
            let distinctiveToken = queryTokens.first(where: {
                $0.count >= 2 && !genericCategoryTokens.contains($0)
            })
            let matchesDistinctiveInName = distinctiveToken.map {
                tokenMatches($0, inNormalized: nameNormalized, compact: nameCompact)
            } ?? false
            let nameRecall = Double(tokensInName) / Double(queryTokens.count)
            let combinedRecall = Double(tokensInCombined) / Double(queryTokens.count)
            if (matchesDistinctiveInName && combinedRecall >= 0.5)
                || (nameRecall >= 0.5 && (queryTokens.count == 2 || tokensInName >= 2)) {
                return (2, 0.60 + 0.20 * combinedRecall)
            }
        }

        if queryIsAddress, !addressCompact.isEmpty {
            if queryCompact.count >= 4, addressCompact.contains(queryCompact) {
                return (2, 0.72)
            }
            if containsHan(queryCompact), queryCompact.count >= 4 {
                let addressBigramRecall = cjkBigramRecall(query: queryCompact, target: addressCompact)
                if addressBigramRecall >= 0.5 {
                    return (2, 0.62 + 0.12 * addressBigramRecall)
                }
            }
            if queryTokens.count >= 2, Double(tokensInCombined) / Double(queryTokens.count) >= 0.6 {
                return (2, 0.62)
            }
        }

        // Tier 1: weak overlap (kept only if no Tier 2/3 matches exist).
        let bigramRecall = containsHan(queryCompact) ? cjkBigramRecall(query: queryCompact, target: nameCompact) : 0
        let combinedRecall = queryTokens.isEmpty ? 0 : Double(tokensInCombined) / Double(queryTokens.count)
        if bigramRecall >= 0.25 || combinedRecall >= 0.33 {
            return (1, max(bigramRecall, combinedRecall) * 0.45)
        }

        return (0, 0)
    }

    private static func deduplicatePreservingBranches(_ sorted: [ScoredMatch]) -> [ScoredMatch] {
        var kept: [ScoredMatch] = []
        for candidate in sorted {
            let isDuplicate = kept.contains { existing in
                if existing.match.provider == candidate.match.provider && existing.match.id == candidate.match.id {
                    return true
                }
                guard let candidateLocation = candidate.location, let existingLocation = existing.location else {
                    return false
                }
                let distance = existingLocation.distance(from: candidateLocation)
                guard distance < samePlaceDedupeRadiusMeters else {
                    return false
                }
                return namesRepresentSameVenue(existing.compactName, candidate.compactName)
            }
            if !isDuplicate {
                kept.append(candidate)
            }
        }
        return kept
    }

    private static func namesRepresentSameVenue(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        let shorter = min(lhs.count, rhs.count)
        if shorter >= 2 && (lhs.contains(rhs) || rhs.contains(lhs)) {
            return true
        }
        if containsHan(lhs), containsHan(rhs) {
            return max(
                cjkBigramRecall(query: lhs, target: rhs),
                cjkBigramRecall(query: rhs, target: lhs)
            ) >= 0.6
        }
        return false
    }

    private static func tokenMatches(_ token: String, inNormalized text: String, compact: String) -> Bool {
        guard !token.isEmpty else { return false }
        if containsHan(token) {
            return compact.contains(token)
        }
        if token.count <= 2 {
            return text.split(separator: " ").contains(Substring(token))
        }
        return text.contains(token) || compact.contains(token)
    }

    private static func cjkBigramRecall(query: String, target: String) -> Double {
        let queryChars = Array(query)
        guard queryChars.count >= 2, !target.isEmpty else { return 0 }
        var queryBigrams = Set<String>()
        for i in 0..<(queryChars.count - 1) {
            queryBigrams.insert(String([queryChars[i], queryChars[i + 1]]))
        }
        guard !queryBigrams.isEmpty else { return 0 }
        let hits = queryBigrams.filter { target.contains($0) }.count
        return Double(hits) / Double(queryBigrams.count)
    }

    private static func matchesProviderCategory(
        _ rawTypes: [String],
        queryTokens: [String],
        compactQuery: String,
        combinedNormalized: String,
        combinedCompact: String,
        isPureCategoryQuery: Bool
    ) -> Bool {
        guard !rawTypes.isEmpty else { return false }
        let normalizedTypes = Set(rawTypes.map { $0.lowercased() })
        let matchedCategoryTokens = queryTokens.filter { token in
            categoryTypeMap.contains { entry in
                entry.tokens.contains(token) && !entry.providerTypes.isDisjoint(with: normalizedTypes)
            }
        }
        let compactMatched = categoryTypeMap.contains { entry in
            entry.tokens.contains(compactQuery) && !entry.providerTypes.isDisjoint(with: normalizedTypes)
        }
        guard !matchedCategoryTokens.isEmpty || compactMatched else { return false }
        if isPureCategoryQuery {
            return true
        }
        // For location + category queries (e.g. `台北 咖啡`), require every remaining
        // non-category token to appear in the venue's name or address so brand queries
        // like `Blue Bottle Coffee` never admit unrelated cafes.
        let nonCategoryTokens = queryTokens.filter { !genericCategoryTokens.contains($0) }
        guard !nonCategoryTokens.isEmpty else { return true }
        return nonCategoryTokens.allSatisfy {
            tokenMatches($0, inNormalized: combinedNormalized, compact: combinedCompact)
        }
    }

    private static func looksLikeAddressQuery(_ normalized: String, compact: String) -> Bool {
        if compact.contains(where: { "路街巷弄段號樓區".contains($0) }) {
            return true
        }
        let words = tokens(from: normalized)
        return words.contains(where: { addressCueTokens.contains($0) })
            && words.contains(where: { $0.contains(where: \.isNumber) })
    }

    private static func normalize(_ value: String) -> String {
        let traditional = SavePlaceScriptNormalizer.convertSimplifiedToTraditional(value)
            .replacingOccurrences(of: "臺", with: "台")
        let folded = traditional
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
        let fullRange = NSRange(folded.startIndex..<folded.endIndex, in: folded)
        return nonWordRegex
            .stringByReplacingMatches(in: folded, range: fullRange, withTemplate: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokens(from normalized: String) -> [String] {
        normalized.split(separator: " ").map(String.init).filter { !$0.isEmpty }
    }

    private static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
        }
    }

    private static func wgs84Coordinate(for match: PlaceProviderMatch) -> CLLocationCoordinate2D {
        let converted = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: match.latitude,
            longitude: match.longitude,
            coordinateSystem: match.coordinateSystem.rawValue
        )
        return CLLocationCoordinate2D(latitude: converted.latitude, longitude: converted.longitude)
    }

    private static func isValidCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude.isFinite
            && coordinate.longitude.isFinite
            && (-90...90).contains(coordinate.latitude)
            && (-180...180).contains(coordinate.longitude)
            && !(abs(coordinate.latitude) < 0.0001 && abs(coordinate.longitude) < 0.0001)
    }
}

private extension GooglePlaceMatch {
    var providerMatch: PlaceProviderMatch {
        PlaceProviderMatch(
            provider: .googlePlaces,
            id: id,
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            rating: rating,
            reviewCount: reviewCount,
            priceLevel: priceLevel,
            types: types,
            coordinateSystem: .wgs84
        )
    }
}

// MARK: - Implementation

final class GooglePlacesService: GooglePlacesServiceProtocol {
    static let shared = GooglePlacesService()

    private let apiKey: String?
    private let session: URLSession
    private let bundleIdentifier: String?
    private let apiBaseURL: String?
    private let accessTokenProvider: () async throws -> String

    init(
        apiKey: String? = nil,
        session: URLSession? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
        accessTokenProvider: @escaping () async throws -> String = { try await PrivyAuthService.shared.accessToken() }
    ) {
        self.apiKey = Self.normalizedAPIKey(
            apiKey
                ?? ProcessInfo.processInfo.environment["GOOGLE_PLACES_API_KEY"]
                ?? SAVEProductionConfig.keyFromPlist("GOOGLE_PLACES_API_KEY")
        )
        self.apiBaseURL = apiBaseURL
        self.accessTokenProvider = accessTokenProvider
        self.bundleIdentifier = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    private static func normalizedAPIKey(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        let placeholders: Set<String> = [
            "YOUR_KEY_HERE",
            "REPLACE_ME",
            "GOOGLE_PLACES_API_KEY"
        ]
        return placeholders.contains(trimmed.uppercased()) ? nil : trimmed
    }

    private func territoryCheckedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard GoogleMapsPlatformAvailability.isAllowed() else { throw URLError(.networkConnectionLost) }
        let result = try await session.data(for: request)
        guard GoogleMapsPlatformAvailability.isAllowed() else { throw URLError(.networkConnectionLost) }
        return result
    }

    // MARK: - Text Search

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        try await searchPlace(query: query, near: near, includePhotos: true)
    }

    func searchPlace(query: String, near: CLLocationCoordinate2D?, includePhotos: Bool) async throws -> [GooglePlaceMatch] {
        let data: Data
        if let context = SAVEAnalysisScope.current {
            try await context.checkAllowed()
            guard let apiBaseURL, let url = URL(string: "\(apiBaseURL)/v0/analysis/\(context.id.uuidString)/places") else {
                throw SAVEAnalysisError.denied
            }
            var body: [String: Any] = ["query": query]
            if let near, SaveChromeNavigation.isTrustworthyMapCoordinate(near) {
                body["latitude"] = near.latitude
                body["longitude"] = near.longitude
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(try await accessTokenProvider())", forHTTPHeaderField: "Authorization")
            request.setValue(context.id.uuidString, forHTTPHeaderField: "x-save-analysis-id")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (responseData, response) = try await territoryCheckedData(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                if SAVEAnalysisError.isControlDenial(responseData) {
                    await context.markDenied()
                    throw SAVEAnalysisError.denied
                }
                await context.markProviderFailure()
                throw GooglePlacesError.noResults
            }
            data = responseData
        } else {
            guard let apiKey, !apiKey.isEmpty else {
                throw GooglePlacesError.apiKeyMissing
            }

            var body: [String: Any] = ["textQuery": query, "pageSize": 20]
            if query.unicodeScalars.contains(where: { (0x3040...0x30FF).contains(Int($0.value)) }) {
                body["languageCode"] = "ja"
            } else if query.unicodeScalars.contains(where: { (0xAC00...0xD7AF).contains(Int($0.value)) }) {
                body["languageCode"] = "ko"
            } else {
                let hasHan = query.unicodeScalars.contains(where: {
                    (0x4E00...0x9FFF).contains(Int($0.value)) || (0x3400...0x4DBF).contains(Int($0.value))
                })
                switch PlaceResolverService.resolvedLanguageCode() {
                case "zh-Hant":
                    body["languageCode"] = "zh-TW"
                case "zh-Hans":
                    body["languageCode"] = "zh-CN"
                case "ja":
                    body["languageCode"] = "ja"
                case "ko":
                    body["languageCode"] = "ko"
                default:
                    body["languageCode"] = hasHan ? "zh-TW" : "en"
                }
            }
            if let location = near, SaveChromeNavigation.isTrustworthyMapCoordinate(location) {
                body["locationBias"] = ["circle": ["center": ["latitude": location.latitude,
                    "longitude": location.longitude], "radius": 15000]]
            }
            var request = newAPIRequest(
                path: "places:searchText",
                apiKey: apiKey,
                fields: includePhotos
                    ? GooglePlacesNewPayload.searchFields
                    : GooglePlacesNewPayload.searchFieldsWithoutPhotos
            )
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (responseData, response) = try await territoryCheckedData(for: request)
            let payload = try GooglePlacesNewPayload.object(data: responseData, response: response)
            let results = (payload["places"] as? [[String: Any]] ?? []).map(GooglePlacesNewPayload.legacyPlace)
            data = try JSONSerialization.data(withJSONObject: ["results": results])
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        guard let results = json?["results"] as? [[String: Any]], !results.isEmpty else {
            if let status = json?["status"] as? String, status != "OK" {
                throw GooglePlacesError.apiError(status)
            }
            throw GooglePlacesError.noResults
        }

        return results.prefix(20).compactMap { result in
            guard let placeId = result["place_id"] as? String,
                  let name = result["name"] as? String,
                  let geometry = result["geometry"] as? [String: Any],
                  let location = geometry["location"] as? [String: Any],
                  let lat = location["lat"] as? Double,
                  let lng = location["lng"] as? Double else { return nil }
            let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            guard SaveChromeNavigation.isTrustworthyMapCoordinate(coordinate) else { return nil }

            return GooglePlaceMatch(
                id: placeId,
                name: name,
                address: result["formatted_address"] as? String ?? "",
                latitude: lat,
                longitude: lng,
                rating: result["rating"] as? Double,
                reviewCount: result["user_ratings_total"] as? Int,
                priceLevel: result["price_level"] as? Int,
                photoReference: (result["photos"] as? [[String: Any]])?.first?["photo_reference"] as? String,
                types: result["types"] as? [String] ?? []
            )
        }
    }

    // MARK: - Place Details

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        try await getPlaceDetails(placeId: placeId, includePhotos: true)
    }

    func getPlaceDetails(placeId: String, includePhotos: Bool) async throws -> GooglePlaceDetails {
        guard SAVEAnalysisScope.current == nil else { throw SAVEAnalysisError.denied }
        guard let apiKey, !apiKey.isEmpty else {
            throw GooglePlacesError.apiKeyMissing
        }

        guard placeId.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw GooglePlacesError.noResults
        }
        let request = newAPIRequest(
            path: "places/\(placeId)",
            apiKey: apiKey,
            fields: includePhotos
                ? GooglePlacesNewPayload.detailsFields
                : GooglePlacesNewPayload.detailsFieldsWithoutPhotos
        )
        let (data, response) = try await territoryCheckedData(for: request)
        let payload = try GooglePlacesNewPayload.object(data: data, response: response)
        guard payload["id"] as? String == placeId else { throw GooglePlacesError.noResults }
        let result = GooglePlacesNewPayload.legacyPlace(payload)

        let geometry = result["geometry"] as? [String: Any]
        let location = geometry?["location"] as? [String: Any]
        let openingHours = result["opening_hours"] as? [String: Any]
        let photos = parsedPhotos(result["photos"] as? [[String: Any]])

        return GooglePlaceDetails(
            placeId: placeId,
            name: result["name"] as? String ?? "",
            formattedAddress: result["formatted_address"] as? String ?? "",
            latitude: location?["lat"] as? Double ?? 0,
            longitude: location?["lng"] as? Double ?? 0,
            rating: result["rating"] as? Double,
            priceLevel: result["price_level"] as? Int,
            openingHours: openingHours?["weekday_text"] as? [String],
            phoneNumber: result["formatted_phone_number"] as? String,
            websiteUrl: result["website"] as? String,
            photoReferences: photos?.map(\.photoReference),
            types: result["types"] as? [String] ?? [],
            openingPeriods: SavePlaceOpeningPeriod.periods(
                fromGooglePeriods: openingHours?["periods"] as? [[String: Any]]
            ),
            reservable: result["reservable"] as? Bool,
            photos: photos,
            googleMapsUri: result["url"] as? String
        )
    }

    // MARK: - Photo URL

    func photoURL(reference: String, maxWidth: Int = 400) -> URL? {
        guard apiKey != nil else { return nil }
        return GooglePlacesPhotoURL.persistableURL(reference: reference, maxWidth: maxWidth)
    }

    func authorizedPhotoURL(for persistedURL: URL) -> URL? {
        guard GooglePlacesPhotoURL.acceptsAPIKey(persistedURL) else {
            return GooglePlacesPhotoURL.persistableURL(persistedURL)
        }
        guard let apiKey else { return nil }
        return GooglePlacesPhotoURL.authorizedURL(persistedURL, apiKey: apiKey)
    }

    func authorizedPhotoRequest(for persistedURL: URL) -> URLRequest? {
        guard let requestURL = authorizedPhotoURL(for: persistedURL) else { return nil }
        return GooglePlacesPhotoURL.acceptsAPIKey(persistedURL)
            ? authorizedRequest(for: requestURL)
            : URLRequest(url: requestURL)
    }

    private func newAPIRequest(path: String, apiKey: String, fields: String) -> URLRequest {
        var request = authorizedRequest(for: URL(string: "https://places.googleapis.com/v1/" + path)!)
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(fields, forHTTPHeaderField: "X-Goog-FieldMask")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func authorizedRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            request.setValue(bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        return request
    }

    private func parsedPhotos(_ photos: [[String: Any]]?) -> [GooglePlacePhoto]? {
        let parsed = (photos ?? []).compactMap { photo -> GooglePlacePhoto? in
            guard let reference = photo["photo_reference"] as? String,
                  !reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return GooglePlacePhoto(
                photoReference: reference,
                htmlAttributions: photo["html_attributions"] as? [String] ?? [],
                authorAttributions: (photo["authorAttributions"] as? [[String: Any]])?.compactMap { author in
                    guard let name = author["displayName"] as? String, !name.isEmpty else { return nil }
                    let uri = (author["uri"] as? String).flatMap(URL.init(string:))
                    return GooglePlacePhotoAuthor(displayName: name, uri: uri?.scheme == "https" ? uri : nil)
                },
                googleMapsUri: photo["googleMapsUri"] as? String
            )
        }
        return parsed.isEmpty ? nil : parsed
    }
}

/// Adapts the New API response to the existing domain parser. The analysis
/// backend contract remains unchanged; no Google content is written to storage.
enum GooglePlacesNewPayload {
    // Preserve fields consumed by GooglePlaceMatch and business enrichment.
    static let searchFields = "places.id,places.displayName,places.formattedAddress,places.location,places.types,places.rating,places.userRatingCount,places.priceLevel,places.photos"
    static let searchFieldsWithoutPhotos = "places.id,places.displayName,places.formattedAddress,places.location,places.types,places.rating,places.userRatingCount,places.priceLevel"
    static let detailsFields = "id,displayName,formattedAddress,location,rating,priceLevel,regularOpeningHours,nationalPhoneNumber,websiteUri,photos,types,googleMapsUri,reservable"
    static let detailsFieldsWithoutPhotos = "id,displayName,formattedAddress,location,rating,priceLevel,regularOpeningHours,nationalPhoneNumber,websiteUri,types,googleMapsUri,reservable"

    static func object(data: Data, response: URLResponse) throws -> [String: Any] {
        guard let http = response as? HTTPURLResponse else { throw GooglePlacesError.noResults }
        guard (200..<300).contains(http.statusCode) else {
            // Never surface response text or an authenticated URL in user errors.
            throw GooglePlacesError.apiError("HTTP \(http.statusCode)")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GooglePlacesError.noResults
        }
        return object
    }

    static func legacyPlace(_ value: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (old, new) in [("place_id", "id"), ("formatted_address", "formattedAddress"),
            ("rating", "rating"), ("user_ratings_total", "userRatingCount"),
            ("formatted_phone_number", "nationalPhoneNumber"), ("website", "websiteUri"),
            ("types", "types"), ("url", "googleMapsUri"), ("reservable", "reservable")] {
            result[old] = value[new]
        }
        result["name"] = (value["displayName"] as? [String: Any])?["text"]
        if let location = value["location"] as? [String: Any],
           let lat = location["latitude"] as? Double, let lng = location["longitude"] as? Double {
            result["geometry"] = ["location": ["lat": lat, "lng": lng]]
        }
        let prices = ["PRICE_LEVEL_FREE": 0, "PRICE_LEVEL_INEXPENSIVE": 1,
                      "PRICE_LEVEL_MODERATE": 2, "PRICE_LEVEL_EXPENSIVE": 3,
                      "PRICE_LEVEL_VERY_EXPENSIVE": 4]
        result["price_level"] = (value["priceLevel"] as? String).flatMap { prices[$0] }
        if let hours = value["regularOpeningHours"] as? [String: Any] {
            var converted: [String: Any] = [:]
            converted["weekday_text"] = hours["weekdayDescriptions"]
            converted["periods"] = (hours["periods"] as? [[String: Any]])?.map { period in
                var output: [String: Any] = [:]
                for key in ["open", "close"] {
                    if let endpoint = period[key] as? [String: Any], let day = endpoint["day"] as? Int {
                        output[key] = ["day": day, "time": String(format: "%02d%02d",
                            endpoint["hour"] as? Int ?? 0, endpoint["minute"] as? Int ?? 0)]
                    }
                }
                return output
            }
            result["opening_hours"] = converted
        }
        result["photos"] = (value["photos"] as? [[String: Any]])?.map { photo in
            var converted = photo
            converted["photo_reference"] = photo["name"]
            return converted
        }
        return result
    }
}

enum GooglePlacesPhotoURL {
    nonisolated private static let host = "maps.googleapis.com"
    nonisolated private static let path = "/maps/api/place/photo"

    nonisolated static func persistableURL(reference: String, maxWidth: Int) -> URL? {
        let normalizedReference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedReference.isEmpty else { return nil }

        if normalizedReference.hasPrefix("places/") {
            guard normalizedReference.range(of: #"^places/[A-Za-z0-9_-]+/photos/[A-Za-z0-9_-]+$"#,
                options: .regularExpression) != nil else { return nil }
            var components = URLComponents()
            components.scheme = "https"
            components.host = "places.googleapis.com"
            components.path = "/v1/" + normalizedReference + "/media"
            components.queryItems = [URLQueryItem(name: "maxWidthPx", value: String(min(4800, max(1, maxWidth))))]
            return components.url
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "maxwidth", value: String(max(1, maxWidth))),
            URLQueryItem(name: "photo_reference", value: normalizedReference),
        ]
        return urlWithLiteralPlusesEncoded(from: components)
    }

    nonisolated static func persistableURL(_ url: URL) -> URL {
        guard isGooglePlacesPhotoURL(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.queryItems = components.queryItems?.filter { $0.name.lowercased() != "key" }
        return urlWithLiteralPlusesEncoded(from: components) ?? url
    }

    /// Durable persistence only. Google Places photo URLs, media paths, and
    /// photo references must not be stored; `place_id` is the exempt field.
    nonisolated static func persistableString(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        let classified = decodePercentLayers(normalized)
        if looksLikeGooglePlacesPhotoReference(classified) { return nil }
        guard let url = URL(string: classified) else { return normalized }
        if isGooglePlacesPhotoURL(url) { return nil }
        // Decoding is for classification only: signed queries and encoded
        // path separators on user/friend photos must survive persistence.
        return normalized
    }

    nonisolated static func persistableStrings(_ values: [String]?) -> [String]? {
        guard let values else { return nil }
        let sanitized = values.compactMap(persistableString)
        return sanitized.isEmpty ? nil : sanitized
    }

    nonisolated static func isGooglePlacesPhotoURL(_ url: URL) -> Bool {
        let decoded = URL(string: decodePercentLayers(url.absoluteString)) ?? url
        let scheme = decoded.scheme?.lowercased()
        guard scheme == "https" || scheme == "http" else { return false }
        let hostname = (decoded.host?.lowercased() ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let lowercasedPath = decoded.path.lowercased()
        let pathSegments = lowercasedPath.split(separator: "/")
        if hostname == host && pathSegments == ["maps", "api", "place", "photo"] { return true }
        if hostname == "places.googleapis.com" && lowercasedPath.contains("/media") { return true }
        if (hostname == "googleusercontent.com" || hostname.hasSuffix(".googleusercontent.com"))
            && googleusercontentPathIsPlacesPhoto(decoded.path) {
            return true
        }
        return false
    }

    nonisolated static func decodePercentLayers(_ value: String, maxLayers: Int = 8) -> String {
        var current = value
        for _ in 0..<maxLayers {
            let next = current.removingPercentEncoding ?? current
            if next == current { break }
            current = next
        }
        return current
    }

    nonisolated static func googleusercontentPathIsPlacesPhoto(_ path: String) -> Bool {
        let blocked: Set<String> = ["place-photos", "places", "p", "gps-cs-s", "gps-proxy"]
        return path
            .lowercased()
            .split(separator: "/")
            .contains { blocked.contains(String($0)) }
    }

    nonisolated static func looksLikeGooglePlacesPhotoReference(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.contains("photo_reference=") { return true }
        if lower.hasPrefix("places/") && lower.contains("/photos/") { return true }
        return false
    }

    /// Session display only. Mainland-China users never load Google photo URLs.
    nonisolated static func isDisplayable(_ value: String, mapsAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed()) -> Bool {
        guard let url = URL(string: value) else { return true }
        return !isGooglePlacesPhotoURL(url) || mapsAllowed
    }

    /// Credential authorization uses the actual transport URL, never the
    /// percent-decoded classification copy or a broad photo-host suffix.
    nonisolated static func acceptsAPIKey(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443 else { return false }
        let hostname = components.host?.lowercased()
        if hostname == host { return components.path == path }
        guard hostname == "places.googleapis.com" else { return false }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 7 && parts[0].isEmpty && parts[1] == "v1"
            && parts[2] == "places" && !parts[3].isEmpty
            && parts[4] == "photos" && !parts[5].isEmpty && parts[6] == "media"
    }

    nonisolated static func authorizedURL(_ persistedURL: URL, apiKey: String) -> URL? {
        guard acceptsAPIKey(persistedURL),
              var components = URLComponents(url: persistableURL(persistedURL), resolvingAgainstBaseURL: false)
        else { return persistableURL(persistedURL) }

        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "key", value: apiKey))
        components.queryItems = queryItems
        return urlWithLiteralPlusesEncoded(from: components)
    }

    nonisolated private static func urlWithLiteralPlusesEncoded(from components: URLComponents) -> URL? {
        var encodedComponents = components
        encodedComponents.percentEncodedQuery = encodedComponents.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return encodedComponents.url
    }
}

/// `places.business_photo_urls` is retired as a read/write source. Session
/// photos come from `PlaceBusinessEnricher` plus durable `google_place_id`.
enum PlaceBusinessPhotoPersistence {
    nonisolated static func importedRemoteURLs(_ values: [String]?) -> [String]? {
        _ = values
        return nil
    }
}

// MARK: - Backend place resolver proxy

final class BackendPlaceResolverService: BackendPlaceResolverServiceProtocol {
    static let shared = BackendPlaceResolverService()

    private let apiBaseURL: String?
    private let session: URLSession
    private let accessTokenProvider: (() async throws -> String)?

    init(
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
        session: URLSession = .shared,
        accessTokenProvider: (() async throws -> String)? = {
            try await PrivyAuthService.shared.accessToken()
        }
    ) {
        self.apiBaseURL = apiBaseURL?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.accessTokenProvider = accessTokenProvider
        self.session = session
    }

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
        try await SAVEAnalysisScope.current?.checkAllowed()
        guard let apiBaseURL, !apiBaseURL.isEmpty,
              let endpoint = URL(string: "\(apiBaseURL)/place-resolve") else {
            throw BackendPlaceResolverError.notConfigured
        }
        guard let accessTokenProvider else { throw BackendPlaceResolverError.notConfigured }

        var body: [String: Any] = ["query": query, "provider": "china"]
        if let near {
            body["near"] = ["latitude": near.latitude, "longitude": near.longitude]
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try await accessTokenProvider())", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        request.setValue(SAVEAnalysisScope.current?.id.uuidString, forHTTPHeaderField: "x-save-analysis-id")
        let (data, response) = try await SAVEAnalysisScope.measure(.chinaPlaces, outcome: SAVEAnalysisScope.httpOutcome) {
            try await session.data(for: request)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if SAVEAnalysisError.isControlDenial(data) {
                await SAVEAnalysisScope.current?.markDenied()
                throw SAVEAnalysisError.denied
            }
            throw BackendPlaceResolverError.apiError(String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)")
        }
        let decoded = try JSONDecoder().decode(BackendPlaceResolveResponse.self, from: data)
        guard !decoded.matches.isEmpty else { throw BackendPlaceResolverError.noResults }
        return decoded.matches
    }
}

private struct BackendPlaceResolveResponse: Codable {
    var matches: [PlaceProviderMatch]
}

// MARK: - China map deep-link parser

struct ChinaMapDeepLinkParser {
    static func match(from urlString: String) -> PlaceProviderMatch? {
        guard let match = SharedChinaMapLinkParser.match(from: urlString) else { return nil }
        return PlaceProviderMatch(
            provider: match.provider == .amap ? .amap : .baidu,
            id: match.id,
            name: match.name,
            address: match.address,
            latitude: match.latitude,
            longitude: match.longitude,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: [],
            coordinateSystem: {
                switch match.coordinateSystem {
                case .wgs84: return .wgs84
                case .gcj02: return .gcj02
                case .bd09: return .bd09
                }
            }()
        )
    }
}
