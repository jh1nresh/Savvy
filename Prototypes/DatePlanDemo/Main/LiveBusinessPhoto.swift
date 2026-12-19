#if SAVVY_MAIN_APP
import Combine
import SwiftUI
import ImageIO
import CoreLocation
import MapKit
import Vision
import Darwin

/// A read-only choice from existing business metadata, not a venue lookup or photo verifier.
enum LiveBusinessPhotoSource: Equatable {
    case available(URL)
    case bundled(LiveBundledBusinessPhoto)
    case missingMetadata
    case providerRestricted
    case unsupportedMetadata

    var hasPhoto: Bool {
        switch self {
        case .available, .bundled: true
        default: false
        }
    }

    static func resolve(_ place: Place, excludedPhotoKeys: Set<String> = []) -> Self {
        let values = (place.businessPhotoUrls ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let bundled = LiveBundledBusinessPhoto.resolve(place)
        // An already verified, packaged branch photo does not depend on an
        // expiring remote URL and is shared by Saved and its map detail.
        if let bundled { return .bundled(bundled) }
        guard !values.isEmpty else { return .missingMetadata }
        let sourceImage = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        var hasRestrictedPhoto = false
        for value in values {
            // `businessPhotoURLStrings` also appends sourceImageUrl, and source merging can
            // put that image in this array. A post/screenshot is not business-photo proof.
            guard let url = URL(string: value),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else { continue }
            guard let safeURL = GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(url) else {
                hasRestrictedPhoto = true
                continue
            }
            guard value != sourceImage else { continue }
            if !excludedPhotoKeys.isEmpty,
               excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: safeURL)) {
                continue
            }
            return .available(safeURL)
        }
        return bundled.map(Self.bundled) ?? (hasRestrictedPhoto ? .providerRestricted : .unsupportedMetadata)
    }
}

/// Private Saved and saved-place detail presentation (non-map surfaces).
/// Map pins/callouts stay strictly on `LiveBusinessPhotoSource` (`mapSafePhotoURL`).
/// Non-map Saved cards and Place Detail may display verified Google Places photos
/// when paired with the compliant `GooglePlacesPhotoSourceMark` attribution strip.
enum LiveSavedPlaceCoverSource: Equatable {
    case business(LiveBusinessPhotoSource)
    case googleBusiness(URL)
    case savedSource(URL)
    case postPreview(LiveReviewedOriginal)
    case missing

    var url: URL? {
        switch self {
        case .business(.available(let url)), .googleBusiness(let url), .savedSource(let url): url
        case .business(.bundled(let photo)): photo.fileURL
        case .postPreview(let original): original.source.originalURL
        default: nil
        }
    }
    var requiresGoogleAttribution: Bool {
        if case .googleBusiness = self { return true }
        return false
    }
    var isSavedSource: Bool {
        if case .savedSource = self { return true }
        return false
    }
    var isPostPreview: Bool {
        if case .postPreview = self { return true }
        return false
    }

    static func isNonMainlandVenue(_ place: Place) -> Bool {
        guard place.hasValidCoordinate else { return false }
        let wgs = place.wgs84Coordinate
        return !ChinaCoordinateTransform.isInsideMainlandChina(
            latitude: wgs.latitude,
            longitude: wgs.longitude
        )
    }

    /// Non-map Saved surfaces (Saved grid, Place Detail) may display Railway-proxied
    /// Google Places business photos (paired with `GooglePlacesPhotoSourceMark`) for
    /// non-Mainland venues even while the user's phone GPS is in Mainland China (`CN`).
    /// Mainland China venues stay strictly non-Google / AMap-only when GPS is in `CN`.
    static func allowsRailwayProxiedGooglePhotos(
        for place: Place,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> Bool {
        if mapsPlatformAllowed { return true }
        guard isNonMainlandVenue(place),
              let base = apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !base.isEmpty else { return false }
        return true
    }

    static func resolveForSavedSurface(
        _ place: Place,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        excludedPhotoKeys: Set<String> = []
    ) -> Self {
        let direct = resolve(place, allowsGooglePhotos: mapsPlatformAllowed, excludedPhotoKeys: excludedPhotoKeys)
        if direct != .missing { return direct }
        guard !mapsPlatformAllowed,
              allowsRailwayProxiedGooglePhotos(
                for: place,
                mapsPlatformAllowed: mapsPlatformAllowed,
                apiBaseURL: apiBaseURL
              ) else { return .missing }
        let sourceImage = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = (place.businessPhotoUrls ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for value in values {
            guard value != sourceImage,
                  let url = URL(string: value),
                  url.scheme?.lowercased() == "https",
                  let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil,
                  GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url),
                  LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url, apiBaseURL: apiBaseURL) != nil else { continue }
            if !excludedPhotoKeys.isEmpty,
               excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
                continue
            }
            return .googleBusiness(url)
        }
        return .missing
    }

    static func resolveAllForSavedSurface(
        _ place: Place,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        maxCount: Int = LiveRailwayPlacePhotoClient.maxResolvedPhotos
    ) -> (urls: [URL], requiresGoogleAttribution: Bool) {
        if mapsPlatformAllowed {
            return resolveAll(place, allowsGooglePhotos: true, maxCount: maxCount)
        }
        let allowProxied = allowsRailwayProxiedGooglePhotos(
            for: place,
            mapsPlatformAllowed: false,
            apiBaseURL: apiBaseURL
        )
        let raw = resolveAll(place, allowsGooglePhotos: allowProxied, maxCount: maxCount)
        guard allowProxied else { return raw }
        var filtered: [URL] = []
        var hasGoogle = false
        for url in raw.urls {
            if GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url) {
                guard let proxied = LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url, apiBaseURL: apiBaseURL) else {
                    continue
                }
                filtered.append(proxied)
                hasGoogle = true
            } else {
                filtered.append(url)
            }
        }
        return (filtered, hasGoogle)
    }

    static func resolve(
        _ place: Place,
        allowsGooglePhotos: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        excludedPhotoKeys: Set<String> = []
    ) -> Self {
        let business = LiveBusinessPhotoSource.resolve(place, excludedPhotoKeys: excludedPhotoKeys)
        if business.hasPhoto { return .business(business) }
        let sourceImage = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = sourceImage,
           let url = URL(string: value), url.scheme?.lowercased() == "https",
           let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
           let safeURL = GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(url),
           excludedPhotoKeys.isEmpty || !excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: safeURL)) {
            return .savedSource(safeURL)
        }
        if allowsGooglePhotos {
            let values = (place.businessPhotoUrls ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for value in values {
                guard value != sourceImage,
                      let url = URL(string: value),
                      url.scheme?.lowercased() == "https",
                      let host = url.host, !host.isEmpty,
                      url.user == nil, url.password == nil,
                      GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url) else { continue }
                if !excludedPhotoKeys.isEmpty,
                   excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
                    continue
                }
                return .googleBusiness(url)
            }
        }
        return LiveReviewedOriginals.preview(in: LiveReviewedOriginals.matching(place)).map(Self.postPreview) ?? .missing
    }
    /// Returns all validated, deduplicated displayable URLs for non-map surfaces (Saved cards,
    /// Memory cards, Place Detail gallery), capped at `maxCount`.
    static func resolveAll(
        _ place: Place,
        allowsGooglePhotos: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        maxCount: Int = LiveRailwayPlacePhotoClient.maxResolvedPhotos
    ) -> (urls: [URL], requiresGoogleAttribution: Bool) {
        var urls: [URL] = []
        var seen = Set<String>()
        var hasGoogle = false
        let limit = max(1, maxCount)

        func appendUnique(_ url: URL, isGoogle: Bool) {
            guard urls.count < limit else { return }
            if seen.insert(url.absoluteString).inserted {
                urls.append(url)
                if isGoogle { hasGoogle = true }
            }
        }

        if let bundled = LiveBundledBusinessPhoto.resolve(place), let fileURL = bundled.fileURL {
            appendUnique(fileURL, isGoogle: false)
        }

        let sourceImage = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = (place.businessPhotoUrls ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for value in values {
            guard value != sourceImage,
                  let url = URL(string: value),
                  url.user == nil, url.password == nil,
                  let host = url.host, !host.isEmpty else { continue }
            let scheme = url.scheme?.lowercased() ?? ""
            if GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url) {
                if allowsGooglePhotos, scheme == "https" {
                    appendUnique(url, isGoogle: true)
                }
            } else if LiveRailwayPlacePhotoClient.isProxyPhotoPath(url) {
                continue
            } else if scheme == "https" || scheme == "http" {
                appendUnique(url, isGoogle: false)
            }
        }

        if urls.isEmpty,
           let value = sourceImage,
           let url = URL(string: value), url.scheme?.lowercased() == "https",
           let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
           let safeURL = GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(url) {
            appendUnique(safeURL, isGoogle: false)
        }

        return (urls, hasGoogle)
    }
}

/// Client for the authenticated Railway Place Photo Resolve + Proxy endpoints
/// (`POST /v0/places/photos/resolve` and `GET /v0/places/photo?ref=...&maxWidth=800`).
/// Enables reliable photo loading on clean Debug/TestFlight builds (no bundled Google key)
/// and in Mainland China (AMap storefront photos + Railway-proxied Google Places photos).
enum LiveRailwayPlacePhotoClient {
    static let maxResolvedPhotos = 6

    struct ResolveRequest: Encodable {
        let name: String
        let address: String?
        let latitude: Double?
        let longitude: Double?
        let coordinateSystem: String?
        let googlePlaceId: String?
        let providerPlaceId: String?
        let locationProvider: String?
        let mapSafeOnly: Bool?
        let sourceUrl: String?
    }

    struct ResolvePhotoItem: Decodable, Equatable {
        let url: String
        let authorName: String?
    }

    struct ResolveResponse: Decodable, Equatable {
        let provider: String
        let url: String
        let photoUrls: [String]?
        let photos: [ResolvePhotoItem]?
        let requiresGoogleAttribution: Bool
        let attribution: String?
        let authorName: String?
    }

    struct ResolvedPhotoSet: Equatable {
        let urls: [URL]
        let requiresGoogleAttribution: Bool
        var primaryURL: URL? { urls.first }
    }

    enum ResolveOutcome: Equatable {
        case resolved(ResolvedPhotoSet)
        case notFound
        case transientError
    }

    private static let maximumImageBytes = 4 * 1_024 * 1_024
    private static let v1PhotoRefPattern = #"^places/[A-Za-z0-9_-]{1,200}/photos/[A-Za-z0-9_-]{1,1200}$"#
    private static let legacyPhotoRefPattern = #"^legacy:[A-Za-z0-9_-]{10,1200}$"#

    static var defaultAPIBaseURL: String {
        SAVEProductionConfig.resolvedAPIBaseURL()
    }

    static func isSameAPIOrigin(_ url: URL, apiBaseURL: String?) -> Bool {
        guard let apiBaseURL,
              let base = URL(string: apiBaseURL),
              let baseScheme = base.scheme?.lowercased(),
              let baseHost = base.host?.lowercased(),
              let targetScheme = url.scheme?.lowercased(),
              let targetHost = url.host?.lowercased(),
              url.user == nil, url.password == nil else { return false }
        let basePort = base.port ?? (baseScheme == "https" ? 443 : 80)
        let targetPort = url.port ?? (targetScheme == "https" ? 443 : 80)
        return baseScheme == targetScheme && baseHost == targetHost && basePort == targetPort
    }

    static func isValidProxyPhotoRef(_ ref: String) -> Bool {
        ref.range(of: v1PhotoRefPattern, options: .regularExpression) != nil
            || ref.range(of: legacyPhotoRefPattern, options: .regularExpression) != nil
    }

    nonisolated static func isProxyPhotoPath(_ url: URL) -> Bool {
        url.path.lowercased().split(separator: "/") == ["v0", "places", "photo"]
    }

    nonisolated static func isMediaProxyPath(_ url: URL) -> Bool {
        url.path.lowercased().split(separator: "/") == ["v0", "places", "media"]
    }

    static func mediaProxyURL(
        for targetURL: URL,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> URL? {
        LiveChinaImageProxyPolicy.mediaProxyURL(for: targetURL, apiBaseURL: apiBaseURL)
    }

    static func isProxyPhotoURL(_ url: URL, apiBaseURL: String?) -> Bool {
        guard isSameAPIOrigin(url, apiBaseURL: apiBaseURL), isProxyPhotoPath(url) else { return false }
        guard let ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "ref" })?.value else { return false }
        return isValidProxyPhotoRef(ref)
    }

    static func extractGoogleV1PhotoRef(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "places.googleapis.com",
              url.user == nil, url.password == nil else { return nil }
        let path = url.path
        guard path.hasPrefix("/v1/"), path.hasSuffix("/media") else { return nil }
        let start = path.index(path.startIndex, offsetBy: 4)
        let end = path.index(path.endIndex, offsetBy: -6)
        guard start < end else { return nil }
        let ref = String(path[start..<end])
        guard ref.range(of: v1PhotoRefPattern, options: .regularExpression) != nil else { return nil }
        return ref
    }

    static func extractGoogleLegacyPhotoRef(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "maps.googleapis.com",
              url.path == "/maps/api/place/photo",
              url.user == nil, url.password == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let raw = items.first(where: { $0.name == "photo_reference" || $0.name == "photoreference" })?.value else {
            return nil
        }
        let prefixed = "legacy:\(raw)"
        guard prefixed.range(of: legacyPhotoRefPattern, options: .regularExpression) != nil else { return nil }
        return prefixed
    }

    static func proxyPhotoURL(
        for googlePhotoURL: URL,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        maxWidth: Int = 800
    ) -> URL? {
        guard let apiBaseURL,
              let ref = extractGoogleV1PhotoRef(from: googlePhotoURL) ?? extractGoogleLegacyPhotoRef(from: googlePhotoURL),
              var components = URLComponents(string: apiBaseURL) else { return nil }
        let clampedWidth = min(1_200, max(200, maxWidth))
        components.path = "/v0/places/photo"
        components.queryItems = [
            URLQueryItem(name: "ref", value: ref),
            URLQueryItem(name: "maxWidth", value: String(clampedWidth))
        ]
        return components.url
    }

    static func validatedResolvedPhotoURL(_ raw: String, apiBaseURL: String?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidateURL: URL?
        if trimmed.hasPrefix("/v0/places/photo?"), let apiBaseURL {
            candidateURL = URL(string: apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + trimmed)
        } else {
            candidateURL = URL(string: trimmed)
        }
        guard let url = candidateURL, url.user == nil, url.password == nil else { return nil }
        if isSameAPIOrigin(url, apiBaseURL: apiBaseURL), url.path == "/v0/places/photo" {
            return isProxyPhotoURL(url, apiBaseURL: apiBaseURL) ? url : nil
        }
        guard url.scheme?.lowercased() == "https",
              let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let labels = host.split(separator: ".")
        var ipv4 = in_addr()
        guard labels.count >= 2, !host.contains(":"), !host.contains("["),
              host.withCString({ inet_aton($0, &ipv4) }) == 0,
              !["localhost", "local", "internal", "lan", "home", "test", "invalid"]
                .contains(String(labels.last ?? "")) else { return nil }
        return url
    }

    static func validatedResolvedPhotoURLs(from response: ResolveResponse, apiBaseURL: String?) -> [URL] {
        var rawCandidates: [String] = []
        if let multi = response.photoUrls, !multi.isEmpty {
            rawCandidates.append(contentsOf: multi)
        }
        if let items = response.photos, !items.isEmpty {
            rawCandidates.append(contentsOf: items.map(\.url))
        }
        rawCandidates.append(response.url)

        var seen = Set<String>()
        var validated: [URL] = []
        validated.reserveCapacity(min(rawCandidates.count, maxResolvedPhotos))
        for raw in rawCandidates {
            guard let url = validatedResolvedPhotoURL(raw, apiBaseURL: apiBaseURL) else { continue }
            if seen.insert(url.absoluteString).inserted {
                validated.append(url)
                if validated.count >= maxResolvedPhotos { break }
            }
        }
        return validated
    }

    static func buildResolveRequest(for place: Place, mapSafeOnly: Bool = false) -> ResolveRequest? {
        let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let address = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let wgs84 = place.hasValidCoordinate ? place.wgs84Coordinate : nil
        let lat = wgs84?.latitude
        let lon = wgs84?.longitude
        let coordinateSystem: String? = wgs84 != nil ? PlaceCoordinateSystem.wgs84.rawValue : nil
        // Only send providerPlaceId when the place came from AMap; never pass Apple MapKit IDs
        // where Mainland AMap matching would reject valid POIs due to ID mismatch.
        let amapProviderPlaceID: String? = place.locationProvider == .amap
            ? place.providerPlaceId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            : nil
        let safeSourceURL: String? = mapSafeOnly
            ? (place.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? place.mergedSources?.compactMap { $0.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }.first)
            : nil
        return ResolveRequest(
            name: name,
            address: address.isEmpty ? nil : address,
            latitude: lat,
            longitude: lon,
            coordinateSystem: coordinateSystem,
            googlePlaceId: mapSafeOnly ? nil : place.googlePlaceId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            providerPlaceId: amapProviderPlaceID,
            locationProvider: place.locationProvider?.rawValue,
            mapSafeOnly: mapSafeOnly ? true : nil,
            sourceUrl: safeSourceURL
        )
    }

    @MainActor
    static func authHeaders(
        accessTokenProvider: () async throws -> String = { try await PrivyAuthService.shared.accessToken() },
        guestTokenProvider: () -> String? = { PrivyAuthService.shared.demoGuestToken }
    ) async -> [String: String]? {
        if let token = try? await accessTokenProvider(),
           !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ["Authorization": "Bearer \(token)"]
        }
        if let guest = guestTokenProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
           !guest.isEmpty {
            return ["X-SAVE-Guest-Token": guest]
        }
        return nil
    }

    @MainActor
    static func resolvePhotos(
        for place: Place,
        mapSafeOnly: Bool = false,
        apiBaseURL: String? = nil
    ) async -> ResolveOutcome {
#if targetEnvironment(simulator)
        if LivePlanningReviewFixture.isRequested { return .notFound }
#endif
        let base = apiBaseURL ?? defaultAPIBaseURL
        guard !base.isEmpty,
              let endpoint = URL(string: "\(base)/v0/places/photos/resolve"),
              let payload = buildResolveRequest(for: place, mapSafeOnly: mapSafeOnly),
              let body = try? JSONEncoder().encode(payload) else { return .notFound }
        guard let headers = await authHeaders() else { return .transientError }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled, let http = response as? HTTPURLResponse else { return .transientError }
            if http.statusCode == 404 { return .notFound }
            guard (200..<300).contains(http.statusCode) else { return .transientError }
            guard let decoded = try? JSONDecoder().decode(ResolveResponse.self, from: data) else {
                return .transientError
            }
            if mapSafeOnly, decoded.requiresGoogleAttribution {
                return .notFound
            }
            var urls = validatedResolvedPhotoURLs(from: decoded, apiBaseURL: base)
            if mapSafeOnly {
                urls = urls.filter { LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0, apiBaseURL: base) }
            }
            guard !urls.isEmpty else { return .notFound }
            return .resolved(ResolvedPhotoSet(urls: urls, requiresGoogleAttribution: mapSafeOnly ? false : decoded.requiresGoogleAttribution))
        } catch is CancellationError {
            return .transientError
        } catch {
            return .transientError
        }
    }

    @MainActor
    static func resolve(for place: Place, apiBaseURL: String? = nil) async -> (url: URL, requiresGoogleAttribution: Bool)? {
        guard case .resolved(let set) = await resolvePhotos(for: place, apiBaseURL: apiBaseURL),
              let primary = set.primaryURL else { return nil }
        return (primary, set.requiresGoogleAttribution)
    }

    @MainActor
    private static let proxiedMemoryCache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 36 * 1_024 * 1_024
        return cache
    }()

    @MainActor
    static func cachedProxiedImage(for url: URL) -> UIImage? {
        proxiedMemoryCache.object(forKey: url as NSURL)
    }

    @MainActor
    static func loadImage(from url: URL, apiBaseURL: String? = nil) async -> UIImage? {
        let base = apiBaseURL ?? defaultAPIBaseURL
        if isProxyPhotoURL(url, apiBaseURL: base) {
            if let hit = proxiedMemoryCache.object(forKey: url as NSURL) { return hit }
            if let diskHit = await CachedImageStore.shared.cachedDiskImageAsync(for: url) {
                let cost = diskHit.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                proxiedMemoryCache.setObject(diskHit, forKey: url as NSURL, cost: cost)
                return diskHit
            }
            guard let headers = await authHeaders() else { return nil }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 10
            request.cachePolicy = .returnCacheDataElseLoad
            for (name, value) in headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      data.count <= maximumImageBytes,
                      let image = await Task.detached(priority: .utility, operation: { () -> UIImage? in
                          guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                                let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                                  kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceThumbnailMaxPixelSize: 960
                                ] as CFDictionary) else { return nil }
                          return UIImage(cgImage: cgImage)
                      }).value else { return nil }
                let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                proxiedMemoryCache.setObject(image, forKey: url as NSURL, cost: cost)
                CachedImageStore.shared.persistImage(image, rawData: data, for: url)
                return image
            } catch {
                return nil
            }
        }
        return try? await CachedImageStore.shared.loadImage(for: url)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Asynchronous cover & gallery photo hydrator for both saved places and unsaved MapKit POIs.
/// Uses Railway `POST /v0/places/photos/resolve` first (supporting both AMap in China and
/// Railway-proxied Google Places globally without requiring a client Google key), falling back
/// to local `PlaceBusinessEnricher` and public social preview extraction.
@MainActor
final class LiveSavedPlacePhotoHydrator {
    static let shared = LiveSavedPlacePhotoHydrator()
    static let positiveTTL: TimeInterval = 1_800
    static let notFoundTTL: TimeInterval = 60
    static let transientErrorTTL: TimeInterval = 15

    enum HydratedCover: Equatable {
        case source(LiveSavedPlaceCoverSource)
        case proxiedGoogle(URL)
        case socialImage(UIImage)
        case missing

        var hasVisual: Bool {
            switch self {
            case .source(let source): source != .missing
            case .proxiedGoogle, .socialImage: true
            case .missing: false
            }
        }
    }

    private final class CacheEntry: NSObject {
        let cover: HydratedCover
        let photoURLs: [URL]
        let requiresGoogleAttribution: Bool
        let metadataFingerprint: String
        let expiry: Date
        init(
            _ cover: HydratedCover,
            photoURLs: [URL] = [],
            requiresGoogleAttribution: Bool = false,
            metadataFingerprint: String,
            now: Date,
            ttl: TimeInterval
        ) {
            self.cover = cover
            self.photoURLs = photoURLs
            self.requiresGoogleAttribution = requiresGoogleAttribution
            self.metadataFingerprint = metadataFingerprint
            self.expiry = now.addingTimeInterval(ttl)
        }

        var hasBusinessPhotos: Bool {
            switch cover {
            case .source(.business(.bundled)):
                return true
            case .proxiedGoogle, .source(.business(.available)), .source(.googleBusiness):
                return !photoURLs.isEmpty
            case .source(.savedSource), .source(.postPreview), .source(.missing), .source(.business), .socialImage, .missing:
                return false
            }
        }
    }

    private let cache = NSCache<NSString, CacheEntry>()
    private var inFlight: [String: Task<HydratedCover, Never>] = [:]
    private var active = 0
    private let maxConcurrent = 6
    private let railwayResolver: @MainActor (Place) async -> LiveRailwayPlacePhotoClient.ResolveOutcome
    private let localEnricher: @MainActor (Place) async -> Place?
    private let socialPreviewLoader: @MainActor (LiveSourcePostURL) async -> UIImage?
    private let nowProvider: () -> Date

    init(
        railwayResolver: @escaping @MainActor (Place) async -> LiveRailwayPlacePhotoClient.ResolveOutcome = { place in
            await LiveRailwayPlacePhotoClient.resolvePhotos(for: place)
        },
        localEnricher: @escaping @MainActor (Place) async -> Place? = { place in
            await PlaceBusinessEnricher.enrich(place)
        },
        socialPreviewLoader: @escaping @MainActor (LiveSourcePostURL) async -> UIImage? = { parsed in
            await LiveSocialPreviewStore.shared.image(for: parsed)
        },
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.railwayResolver = railwayResolver
        self.localEnricher = localEnricher
        self.socialPreviewLoader = socialPreviewLoader
        self.nowProvider = nowProvider
        cache.countLimit = 250
    }

    private static func metadataFingerprint(for place: Place) -> String {
        let photos = (place.businessPhotoUrls ?? []).joined(separator: ",")
        return [
            photos,
            place.sourceImageUrl ?? "",
            place.sourceUrl ?? "",
            place.googlePlaceId ?? "",
            place.providerPlaceId ?? "",
        ].joined(separator: "|")
    }

    private func cachedEntry(for placeID: UUID, expectedFingerprint: String? = nil) -> CacheEntry? {
        guard let entry = cache.object(forKey: placeID.uuidString as NSString),
              entry.expiry > nowProvider() else { return nil }
        if let expectedFingerprint, entry.metadataFingerprint != expectedFingerprint {
            return nil
        }
        return entry
    }

    func cachedCover(for placeID: UUID) -> HydratedCover? {
        cachedEntry(for: placeID)?.cover
    }

    /// Synchronously returns all verified, deduplicated photo URLs currently known for `place`
    /// (stored metadata + cached Railway/enriched gallery URLs), capped at 6.
    func resolvedPhotoSet(for place: Place) -> (urls: [URL], requiresGoogleAttribution: Bool) {
        let direct = LiveSavedPlaceCoverSource.resolveAllForSavedSurface(place)
        let cached = cachedEntry(for: place.id, expectedFingerprint: Self.metadataFingerprint(for: place))
        let allowGoogle = LiveSavedPlaceCoverSource.allowsRailwayProxiedGooglePhotos(for: place)
        var urls: [URL] = []
        var seen = Set<String>()
        var requiresGoogle = direct.requiresGoogleAttribution
            || ((cached?.requiresGoogleAttribution ?? false) && allowGoogle)

        let cachedURLs: [URL] = {
            guard let cached else { return [] }
            if cached.requiresGoogleAttribution && !allowGoogle { return [] }
            return cached.photoURLs
        }()

        for rawURL in direct.urls + cachedURLs {
            guard urls.count < LiveRailwayPlacePhotoClient.maxResolvedPhotos else { break }
            let isGoogle = GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(rawURL)
            if isGoogle && !allowGoogle { continue }
            let url: URL
            if isGoogle,
               (!GoogleMapsPlatformAvailability.isAllowed()
                || GooglePlacesService.shared.authorizedPhotoRequest(for: rawURL) == nil),
               let proxied = LiveRailwayPlacePhotoClient.proxyPhotoURL(for: rawURL) {
                url = proxied
            } else if isGoogle && !GoogleMapsPlatformAvailability.isAllowed() {
                continue
            } else {
                url = rawURL
            }
            if seen.insert(url.absoluteString).inserted {
                urls.append(url)
                if isGoogle {
                    requiresGoogle = true
                }
            }
        }
        return (urls, requiresGoogle)
    }

    func resolvedPhotos(for place: Place) -> [URL] {
        resolvedPhotoSet(for: place).urls
    }

    func resolvedPhoto(for place: Place) -> URL? {
        resolvedPhotos(for: place).first
    }

    /// Hydrates up to 6 verified business photos for BOTH saved places and unsaved MapKit POIs.
    @discardableResult
    func resolveIfNeeded(
        for place: Place,
        forceRetryWhenMissingBusinessPhotos: Bool = false
    ) async -> [URL] {
        let existing = resolvedPhotos(for: place)
        let fingerprint = Self.metadataFingerprint(for: place)
        if existing.count >= 2 {
            return existing
        }
        if let cached = cachedEntry(for: place.id, expectedFingerprint: fingerprint) {
            if !forceRetryWhenMissingBusinessPhotos || cached.hasBusinessPhotos {
                return existing
            }
        }
        _ = await runHydration(
            for: place,
            allowWhenDirectCoverExists: true,
            bypassCachedWithoutBusinessPhotos: forceRetryWhenMissingBusinessPhotos
        )
        return resolvedPhotos(for: place)
    }

    func hydrate(_ place: Place) async -> HydratedCover {
        let direct = LiveSavedPlaceCoverSource.resolveForSavedSurface(place)
        if direct != .missing { return .source(direct) }
        return await runHydration(for: place, allowWhenDirectCoverExists: false)
    }

    /// Forces business-photo hydration even when a direct `sourceImageUrl` exists
    /// (used when an expired social CDN image fails to load even through `/v0/places/media`).
    func hydrateFallbackBusinessPhoto(_ place: Place) async -> HydratedCover {
        await runHydration(for: place, allowWhenDirectCoverExists: true, bypassCachedWithoutBusinessPhotos: true)
    }

    private func runHydration(
        for place: Place,
        allowWhenDirectCoverExists: Bool,
        bypassCachedWithoutBusinessPhotos: Bool = false
    ) async -> HydratedCover {
        if !allowWhenDirectCoverExists {
            let direct = LiveSavedPlaceCoverSource.resolveForSavedSurface(place)
            if direct != .missing { return .source(direct) }
        }
        let fingerprint = Self.metadataFingerprint(for: place)
        if let hit = cachedEntry(for: place.id, expectedFingerprint: fingerprint),
           !(bypassCachedWithoutBusinessPhotos && !hit.hasBusinessPhotos) {
            return hit.cover
        }
        let flightKey = "\(place.id.uuidString)#\(fingerprint)"
        if let existing = inFlight[flightKey] { return await existing.value }

        let task = Task<HydratedCover, Never> { @MainActor in
            while active >= maxConcurrent {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return .missing }
            }
            guard !Task.isCancelled else { return .missing }
            active += 1
            defer { active -= 1 }

            let outcome = await railwayResolver(place)
            if case .resolved(let set) = outcome, let primary = set.primaryURL {
                let allowedGoogle = LiveSavedPlaceCoverSource.allowsRailwayProxiedGooglePhotos(for: place)
                if !set.requiresGoogleAttribution || allowedGoogle {
                    let cover: HydratedCover = set.requiresGoogleAttribution
                        ? .proxiedGoogle(primary)
                        : .source(.business(.available(primary)))
                    cache.setObject(
                        CacheEntry(cover, photoURLs: set.urls, requiresGoogleAttribution: set.requiresGoogleAttribution, metadataFingerprint: fingerprint, now: nowProvider(), ttl: Self.positiveTTL),
                        forKey: place.id.uuidString as NSString
                    )
                    return cover
                }
            }

            if !Task.isCancelled, let enriched = await localEnricher(place) {
                let resolved = LiveSavedPlaceCoverSource.resolveForSavedSurface(enriched)
                let allEnriched = LiveSavedPlaceCoverSource.resolveAllForSavedSurface(enriched)
                if resolved != .missing || !allEnriched.urls.isEmpty {
                    let cover = HydratedCover.source(resolved)
                    cache.setObject(
                        CacheEntry(cover, photoURLs: allEnriched.urls, requiresGoogleAttribution: allEnriched.requiresGoogleAttribution, metadataFingerprint: fingerprint, now: nowProvider(), ttl: Self.positiveTTL),
                        forKey: place.id.uuidString as NSString
                    )
                    return cover
                }
            }

            if !Task.isCancelled,
               let rawSource = place.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: rawSource),
               let parsed = LiveSourcePostURL.parse(url),
               let image = await socialPreviewLoader(parsed) {
                let result = HydratedCover.socialImage(image)
                cache.setObject(CacheEntry(result, metadataFingerprint: fingerprint, now: nowProvider(), ttl: 900), forKey: place.id.uuidString as NSString)
                return result
            }

            if !Task.isCancelled {
                let ttl = (outcome == .transientError) ? Self.transientErrorTTL : Self.notFoundTTL
                cache.setObject(CacheEntry(.missing, metadataFingerprint: fingerprint, now: nowProvider(), ttl: ttl), forKey: place.id.uuidString as NSString)
            }
            return .missing
        }
        inFlight[flightKey] = task
        let value = await task.value
        inFlight[flightKey] = nil
        return value
    }
}

@MainActor
struct LiveAuthenticatedPhotoView: View {
    let url: URL
    let fallbackCategory: PlaceCategory
    let accessibilityLabelText: String
    var onFailure: (() -> Void)? = nil
    var onImageLoaded: ((UIImage) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var loadedURL: URL?

    /// Attempts to load `url`, performing at most one brief retry on transient `nil` failure.
    static func loadWithRetry(
        url: URL,
        retryDelayNanoseconds: UInt64 = 400_000_000,
        loader: @MainActor (URL) async -> UIImage? = { await LiveRailwayPlacePhotoClient.loadImage(from: $0) }
    ) async -> UIImage? {
        if let first = await loader(url) {
            return first
        }
        guard !Task.isCancelled else { return nil }
        if retryDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            guard !Task.isCancelled else { return nil }
        }
        return await loader(url)
    }

    var body: some View {
        let displayImage: UIImage? = (loadedURL == url ? image : nil)
            ?? LiveRailwayPlacePhotoClient.cachedProxiedImage(for: url)
        GeometryReader { proxy in
            let safeW = proxy.size.width.isFinite ? max(0, proxy.size.width) : 0
            let safeH = proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
            Group {
                if let displayImage {
                    Image(uiImage: displayImage).resizable().scaledToFill()
                        .frame(width: safeW, height: safeH)
                        .clipped()
                        .accessibilityLabel(accessibilityLabelText)
                } else {
                    Image(systemName: fallbackCategory.iconName)
                        .font(.system(.title2, design: .rounded, weight: .medium))
                        .foregroundStyle(Color(hex: "6E6E73"))
                        .frame(width: safeW, height: safeH)
                        .background(Color(hex: "F2F2F5"))
                        .accessibilityLabel(accessibilityLabelText)
                }
            }
            .frame(width: safeW, height: safeH)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            if let cached = LiveRailwayPlacePhotoClient.cachedProxiedImage(for: url) {
                if loadedURL != url || image == nil {
                    image = cached
                    loadedURL = url
                }
                onImageLoaded?(cached)
                return
            }
            let fetched = await Self.loadWithRetry(url: url)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                image = fetched
                loadedURL = url
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    image = fetched
                    loadedURL = url
                }
            }
            if let fetched {
                onImageLoaded?(fetched)
            } else {
                onFailure?()
            }
        }
    }
}

@MainActor
struct LiveSavedPlaceCover: View {
    let place: Place
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var hiddenPhotos = LiveHiddenPlacePhotoStore.shared
    @ObservedObject private var photoRelevance = LivePlacePhotoRelevanceEvaluator.shared
    @State private var hydrated: LiveSavedPlacePhotoHydrator.HydratedCover?
    @State private var failedSourceURL: URL?
    @State private var postPreviewUnavailable = false

    private var excludedPhotoKeys: Set<String> {
        let _ = hiddenPhotos.revision
        let _ = photoRelevance.revision
        return hiddenPhotos.hiddenKeys.union(
            photoRelevance.rejectedOffTopicKeys(for: place.category)
        )
    }

    private var directSource: LiveSavedPlaceCoverSource {
        LiveSavedPlaceCoverSource.resolveForSavedSurface(
            place,
            excludedPhotoKeys: excludedPhotoKeys
        )
    }

    static func promotedHydratedCandidateURL(
        urls: [URL],
        excludedPhotoKeys: Set<String>,
        failedSourceURL: URL?,
        verdictsByKey: [String: LivePlacePhotoRelevanceScorer.Verdict]
    ) -> URL? {
        var effectiveExcluded = excludedPhotoKeys
        if let failedSourceURL {
            let failedKey = LiveHiddenPlacePhotoStore.normalizedKey(for: failedSourceURL)
            if !failedKey.isEmpty {
                effectiveExcluded.insert(failedKey)
            }
        }
        let eligible = urls.filter { !effectiveExcluded.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: $0)) }
        guard !eligible.isEmpty else { return nil }
        let ordered = LivePlacePhotoRelevanceScorer.orderedVisibleIDs(
            ids: eligible.map(\.absoluteString),
            keyForID: { LiveHiddenPlacePhotoStore.normalizedKey(for: $0) },
            verdictsByKey: verdictsByKey,
            hiddenKeys: effectiveExcluded
        )
        return ordered.first.flatMap { URL(string: $0) }
    }

    private var bestHydratedCandidateURL: URL? {
        let resolved = LiveSavedPlacePhotoHydrator.shared.resolvedPhotoSet(for: place)
        return Self.promotedHydratedCandidateURL(
            urls: resolved.urls,
            excludedPhotoKeys: excludedPhotoKeys,
            failedSourceURL: failedSourceURL,
            verdictsByKey: photoRelevance.verdictsSnapshot(for: place.category)
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(
                width: proxy.size.width.isFinite ? max(0, proxy.size.width) : 0,
                height: proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
            )
            let useHydratedFallback: Bool = {
                if case .savedSource(let url) = directSource, failedSourceURL == url {
                    return true
                }
                if case .postPreview = directSource, postPreviewUnavailable {
                    return true
                }
                return directSource == .missing
            }()
            Group {
                if !useHydratedFallback {
                    coverContent(for: directSource, size: size)
                } else if let promotedURL = bestHydratedCandidateURL {
                    let isGoogle = GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(promotedURL)
                        || LiveRailwayPlacePhotoClient.isProxyPhotoURL(
                            promotedURL,
                            apiBaseURL: LiveRailwayPlacePhotoClient.defaultAPIBaseURL
                        )
                    if isGoogle {
                        fullBleedGooglePhoto(
                            url: promotedURL,
                            preferProxy: LiveRailwayPlacePhotoClient.isProxyPhotoURL(
                                promotedURL,
                                apiBaseURL: LiveRailwayPlacePhotoClient.defaultAPIBaseURL
                            ),
                            size: size
                        )
                    } else {
                        coverContent(for: .business(.available(promotedURL)), size: size)
                    }
                } else if let hydrated {
                    switch hydrated {
                    case .source(let source):
                        if let sourceURL = source.url,
                           excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: sourceURL)) {
                            LiveBusinessPhoto(place: place)
                        } else {
                            coverContent(for: source, size: size)
                        }
                    case .proxiedGoogle(let url):
                        if excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
                            LiveBusinessPhoto(place: place)
                        } else {
                            fullBleedGooglePhoto(url: url, preferProxy: true, size: size)
                        }
                    case .socialImage(let image):
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .accessibilityLabel(language.localized(
                                english: "Original post preview image",
                                traditionalChinese: "原文預覽圖片",
                                simplifiedChinese: "原帖预览图片",
                                japanese: "元投稿のプレビュー画像",
                                korean: "원본 게시물 미리보기 이미지"
                            ))
                    case .missing:
                        LiveBusinessPhoto(place: place)
                    }
                } else {
                    LiveBusinessPhoto(place: place)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: place.id) {
            failedSourceURL = nil
            postPreviewUnavailable = false
            if directSource != .missing {
                hydrated = nil
                return
            }
            if let cached = LiveSavedPlacePhotoHydrator.shared.cachedCover(for: place.id) {
                hydrated = cached
                return
            }
            hydrated = nil
            let result = await LiveSavedPlacePhotoHydrator.shared.hydrate(place)
            guard !Task.isCancelled else { return }
            hydrated = result
        }
        .task(id: "\(failedSourceURL?.absoluteString ?? "")#\(postPreviewUnavailable)") {
            guard failedSourceURL != nil || postPreviewUnavailable else { return }
            let result = await LiveSavedPlacePhotoHydrator.shared.hydrateFallbackBusinessPhoto(place)
            guard !Task.isCancelled else { return }
            hydrated = result
        }
    }

    @ViewBuilder
    private func fullBleedGooglePhoto(url: URL, preferProxy: Bool, size: CGSize) -> some View {
        let voiceOver = language.localized(
            english: "Place photo",
            traditionalChinese: "地點照片",
            simplifiedChinese: "地点照片",
            japanese: "場所の写真",
            korean: "장소 사진"
        )
        let resolvedURL: URL = {
            if preferProxy { return url }
            let mustUseProxy = !GoogleMapsPlatformAvailability.isAllowed()
                || GooglePlacesService.shared.authorizedPhotoRequest(for: url) == nil
            if mustUseProxy,
               let proxied = LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url) {
                return proxied
            }
            return url
        }()
        if preferProxy || LiveRailwayPlacePhotoClient.isProxyPhotoURL(
            resolvedURL,
            apiBaseURL: LiveRailwayPlacePhotoClient.defaultAPIBaseURL
        ) {
            LiveAuthenticatedPhotoView(
                url: resolvedURL,
                fallbackCategory: place.category,
                accessibilityLabelText: voiceOver,
                onImageLoaded: { uiImage in
                    photoRelevance.evaluateIfNeeded(
                        image: uiImage,
                        photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: resolvedURL),
                        category: place.category
                    )
                }
            )
            .frame(width: size.width, height: size.height)
            .clipped()
        } else {
            CachedAsyncImage(url: resolvedURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .accessibilityLabel(voiceOver)
                        .onAppear {
                            if let uiImage = CachedImageStore.shared.image(for: resolvedURL) {
                                photoRelevance.evaluateIfNeeded(
                                    image: uiImage,
                                    photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: resolvedURL),
                                    category: place.category
                                )
                            }
                        }
                } else if case .failure = phase,
                          let proxied = LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url) {
                    LiveAuthenticatedPhotoView(
                        url: proxied,
                        fallbackCategory: place.category,
                        accessibilityLabelText: voiceOver,
                        onImageLoaded: { uiImage in
                            photoRelevance.evaluateIfNeeded(
                                image: uiImage,
                                photoKey: LiveHiddenPlacePhotoStore.normalizedKey(for: proxied),
                                category: place.category
                            )
                        }
                    )
                    .frame(width: size.width, height: size.height)
                    .clipped()
                } else {
                    neutralPlaceholder(
                        label: language.localized(
                            english: "Loading photo",
                            traditionalChinese: "照片載入中",
                            simplifiedChinese: "照片加载中",
                            japanese: "写真を読み込み中",
                            korean: "사진 불러오는 중"
                        )
                    )
                    .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    @ViewBuilder
    private func coverContent(for source: LiveSavedPlaceCoverSource, size: CGSize) -> some View {
        switch source {
        case .postPreview:
            LiveSocialPostPhoto(
                originals: LiveReviewedOriginals.matching(place),
                onUnavailable: {
                    if !postPreviewUnavailable {
                        postPreviewUnavailable = true
                    }
                }
            ) {
                LiveBusinessPhoto(place: place)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        case .googleBusiness(let url):
            fullBleedGooglePhoto(url: url, preferProxy: false, size: size)
        case .savedSource(let url):
            CachedAsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .accessibilityLabel(language.localized(
                            english: "Saved source image",
                            traditionalChinese: "收藏來源圖片",
                            simplifiedChinese: "收藏来源图片",
                            japanese: "保存した元画像",
                            korean: "저장한 출처 이미지"
                        ))
                } else if case .failure = phase {
                    neutralPlaceholder(
                        label: language.localized(
                            english: "Refreshing place photo",
                            traditionalChinese: "正在更新地點照片",
                            simplifiedChinese: "正在更新地点照片",
                            japanese: "場所の写真を更新中",
                            korean: "장소 사진 새로고침 중"
                        )
                    )
                    .frame(width: size.width, height: size.height)
                    .onAppear {
                        if failedSourceURL != url {
                            failedSourceURL = url
                        }
                    }
                } else {
                    neutralPlaceholder(
                        label: language.localized(
                            english: "Source image unavailable",
                            traditionalChinese: "來源圖片暫時無法顯示",
                            simplifiedChinese: "来源图片暂时无法显示",
                            japanese: "元画像を表示できません",
                            korean: "출처 이미지를 표시할 수 없어요"
                        )
                    )
                    .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        case .business(.available(let url)):
            CachedAsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .accessibilityLabel(language.localized(
                            english: "Place photo",
                            traditionalChinese: "地點照片",
                            simplifiedChinese: "地点照片",
                            japanese: "場所の写真",
                            korean: "장소 사진"
                        ))
                } else {
                    neutralPlaceholder(
                        label: language.localized(
                            english: "Photo unavailable",
                            traditionalChinese: "照片暫時無法顯示",
                            simplifiedChinese: "照片暂时无法显示",
                            japanese: "写真を利用できません",
                            korean: "사진을 표시할 수 없어요"
                        )
                    )
                    .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        default:
            LiveBusinessPhoto(place: place)
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }

    private func neutralPlaceholder(label: String) -> some View {
        Image(systemName: place.category.iconName)
            .font(.system(.title2, design: .rounded, weight: .medium))
            .foregroundStyle(Color(hex: "6E6E73"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: "F3F3F6"))
            .accessibilityLabel(label)
    }
}

@MainActor
struct LiveSocialPostPhoto<Fallback: View>: View {
    let originals: [LiveReviewedOriginal]
    var onUnavailable: (() -> Void)? = nil
    @ViewBuilder var fallback: () -> Fallback
    @State private var result: (id: String, image: UIImage)?
    @Environment(\.scenePhase) private var phase
    @Environment(\.appLanguageSettings) private var language
    var body: some View {
        TimelineView(.explicit(LiveReviewedOriginals.visibilityDates(originals))) { context in
            photo(at: context.date)
        }
    }
    private func photo(at now: Date) -> some View {
        let candidates = originals.filter { $0.isVisible(at: now) && LiveReviewedOriginals.preview(in: [$0]) != nil }
        let identity = candidates.map(\.id).joined(separator: "|")
        return GeometryReader { proxy in
            let safeW = proxy.size.width.isFinite ? max(0, proxy.size.width) : 0
            let safeH = proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
            Group {
                if let result, candidates.contains(where: { $0.id == result.id }), phase == .active {
                    Image(uiImage: result.image).resizable().scaledToFill()
                        .frame(width: safeW, height: safeH)
                        .clipped()
                        .accessibilityLabel(language.localized(
                            english: "Original post preview image",
                            traditionalChinese: "原文預覽圖片",
                            simplifiedChinese: "原帖预览图片",
                            japanese: "元投稿のプレビュー画像",
                            korean: "원본 게시물 미리보기 이미지"
                        ))
                        .accessibilityIdentifier("live.post.preview." + result.id)
                } else { fallback() }
            }
            .frame(width: safeW, height: safeH)
            .clipped()
        }
        .accessibilityElement(children: .contain)
        .allowsHitTesting(false)
        .task(id: "\(identity):\(phase == .active)") {
            result = nil
            guard phase == .active else { return }
            let selected = await LiveSocialPreviewStore.shared.selection(for: candidates)
            guard !Task.isCancelled else { return }
            result = selected
            if selected == nil {
                onUnavailable?()
            }
        }
        .onDisappear { result = nil }
    }
}

/// Caller supplies the size and clipping shape (for example, a pin circle or library tile).
/// This component never enriches, persists or shares the Place or its private images.
@MainActor
struct LiveBusinessPhoto: View {
    let place: Place
    let additionalExcludedPhotoKeys: Set<String>
    @Environment(\.appLanguageSettings) private var language
    @ObservedObject private var hiddenPhotos = LiveHiddenPlacePhotoStore.shared
    @ObservedObject private var photoRelevance = LivePlacePhotoRelevanceEvaluator.shared

    init(place: Place, excludedPhotoKeys: Set<String> = []) {
        self.place = place
        self.additionalExcludedPhotoKeys = excludedPhotoKeys
    }

    private var effectiveExcludedPhotoKeys: Set<String> {
        let _ = hiddenPhotos.revision
        let _ = photoRelevance.revision
        return additionalExcludedPhotoKeys
            .union(hiddenPhotos.hiddenKeys)
            .union(photoRelevance.rejectedOffTopicKeys(for: place.category))
    }

    var body: some View {
        GeometryReader { proxy in
            let safeW = proxy.size.width.isFinite ? max(0, proxy.size.width) : 0
            let safeH = proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
            Group {
                switch LiveBusinessPhotoSource.resolve(place, excludedPhotoKeys: effectiveExcludedPhotoKeys) {
                case .available(let url):
                    CachedAsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                                .frame(width: safeW, height: safeH)
                                .clipped()
                                .accessibilityLabel(copy("Place photo", "地點照片", "地点照片", "場所の写真", "장소 사진"))
                        case .failure:
                            fallback(copy("Photo could not load", "照片暫時無法載入", "照片暂时无法加载", "写真を読み込めませんでした", "사진을 불러오지 못했어요"))
                        case .empty:
                            fallback(copy("Loading photo", "照片載入中", "照片加载中", "写真を読み込み中", "사진 불러오는 중"))
                        @unknown default:
                            fallback(copy("Photo unavailable", "照片暫時無法顯示", "照片暂时无法显示", "写真を利用できません", "사진을 표시할 수 없어요"))
                        }
                    }
                case .bundled(let photo):
                    if let image = LiveBundledPhotoImage.image(photo) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: safeW, height: safeH)
                            .clipped()
                            .accessibilityLabel(photo.alt)
                    } else {
                        fallback(copy("Photo could not load", "照片暫時無法載入", "照片暂时无法加载", "写真を読み込めませんでした", "사진을 불러오지 못했어요"))
                    }
                case .missingMetadata:
                    fallback(copy("Business photo unavailable", "暫無店家照片", "暂无店家照片", "店舗写真はありません", "매장 사진이 없어요"))
                case .providerRestricted:
                    fallback(copy("This photo source is unavailable on this map", "此地圖無法顯示這個來源的照片", "此地图无法显示该来源的照片", "このマップではこの提供元の写真を表示できません", "이 지도에서는 해당 출처의 사진을 표시할 수 없어요"))
                case .unsupportedMetadata:
                    fallback(copy("No supported business photo", "尚無適用的商家照片", "暂无可用的商家照片", "対応する店舗写真がありません", "지원되는 매장 사진이 없어요"))
                }
            }
            .frame(width: safeW, height: safeH)
            .clipped()
            .background(Color(hex: "F3F3F6"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fallback(_ status: String) -> some View {
        Image(systemName: place.category.iconName)
            .font(.system(.title2, design: .rounded, weight: .medium))
            .foregroundStyle(Color(hex: "6E6E73"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(copy("Place category", "地點分類", "地点分类", "場所カテゴリー", "장소 카테고리"))
            .accessibilityValue(status)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}
/// Public, licensed Pocket City thumbnails. Never uses imported post screenshots or
/// guesses by brand name. Existing records can match a reviewed street address only
/// when the name and WGS84 coordinate also agree; ambiguous branches stay without a photo.
struct LiveBundledBusinessPhoto: Decodable, Equatable {
    let id: String
    let name: String
    let point: [Double]
    let file: String
    let alt: String
    let credit: String
    let commonsFile: String
    let width: Int
    let height: Int
    let streetAddress: String

    var aspectRatio: CGFloat { CGFloat(width) / CGFloat(height) }
    var original: URL? {
        var url = URLComponents(string: "https://commons.wikimedia.org")!
        url.path = "/wiki/File:" + commonsFile
        return url.url
    }
    var fileURL: URL? {
        guard file.range(of: #"^[A-Za-z0-9_-]+\.jpg$"#, options: .regularExpression) != nil else { return nil }
        return Bundle.main.url(forResource: file, withExtension: nil, subdirectory: "BundledVenuePhotos")
    }
    static let catalog: [Self] = {
        guard let url = Bundle.main.url(forResource: "place-photo-data", withExtension: "js", subdirectory: "BundledVenuePhotos"),
              let module = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return decode(module)
    }()
    static func decode(_ module: String) -> [Self] {
        let text = module.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("export default "), text.hasSuffix(";") else { return [] }
        let json = String(text.dropFirst("export default ".count).dropLast())
        guard let rows = try? JSONDecoder().decode([Self].self, from: Data(json.utf8)),
              Set(rows.map(\.id)).count == rows.count else { return [] }
        return rows.filter { $0.point.count == 2 && $0.point.allSatisfy(\.isFinite)
            && (-180...180).contains($0.point[0]) && (-90...90).contains($0.point[1])
            && (1...20000).contains($0.width) && (1...20000).contains($0.height)
            && !$0.credit.isEmpty && !$0.commonsFile.isEmpty }
    }
    private static let osmIDRegex = try! NSRegularExpression(pattern: #"^osm-(node|way|relation)-(\d+)$"#)
    private static let zhTWLocale = Locale(identifier: "zh_TW")

    private struct CatalogIndex {
        let byID: [String: LiveBundledBusinessPhoto]
        let byNormalizedName: [String: [(photo: LiveBundledBusinessPhoto, normalizedStreet: String)]]
    }

    private static let catalogIndex: CatalogIndex = {
        var byID: [String: LiveBundledBusinessPhoto] = [:]
        var byName: [String: [(photo: LiveBundledBusinessPhoto, normalizedStreet: String)]] = [:]
        for photo in catalog {
            byID[photo.id] = photo
            if !photo.streetAddress.isEmpty {
                byName[normalized(photo.name), default: []].append((photo, normalized(photo.streetAddress)))
            }
        }
        return CatalogIndex(byID: byID, byNormalizedName: byName)
    }()

    static func resolve(_ place: Place) -> Self? {
        guard place.hasWGS84Coordinate else { return nil }
        let matched: LiveBundledBusinessPhoto?
        let providerID = place.providerPlaceId ?? ""
        let canonical = canonicalAtlasID(from: providerID)
        if canonical.hasPrefix("poi/") {
            if let photo = catalogIndex.byID[canonical], photo.point.count == 2,
               isWithinMeters(60, lat1: place.latitude, lon1: place.longitude, lat2: photo.point[1], lon2: photo.point[0]) {
                matched = photo
            } else {
                matched = nil
            }
        } else {
            let normName = normalized(place.name)
            if let candidates = catalogIndex.byNormalizedName[normName], !candidates.isEmpty {
                let normAddress = normalized(place.address)
                let hits = candidates.filter { item in
                    item.photo.point.count == 2
                        && normAddress.hasSuffix(item.normalizedStreet)
                        && isWithinMeters(35, lat1: place.latitude, lon1: place.longitude, lat2: item.photo.point[1], lon2: item.photo.point[0])
                }
                matched = hits.count == 1 ? hits[0].photo : nil
            } else {
                matched = nil
            }
        }
        return matched.flatMap { $0.fileURL == nil ? nil : $0 }
    }

    static func match(_ place: Place, in rows: [Self]) -> Self? {
        guard place.hasWGS84Coordinate, !rows.isEmpty else { return nil }
        let providerID = place.providerPlaceId ?? ""
        let canonical = canonicalAtlasID(from: providerID)
        let hasAtlasID = canonical.hasPrefix("poi/")

        if hasAtlasID {
            var matched: Self?
            for photo in rows where photo.id == canonical && photo.point.count == 2 {
                guard isWithinMeters(60, lat1: place.latitude, lon1: place.longitude, lat2: photo.point[1], lon2: photo.point[0]) else { continue }
                if matched != nil { return nil }
                matched = photo
            }
            return matched
        }

        // Fast 35m degree pre-filter (~0.0005 deg ~= 55m) avoids all ICU Hant-Hans transforms on distant rows.
        var placeNameNormalized: String?
        var placeAddressNormalized: String?
        var matched: Self?
        for photo in rows where photo.point.count == 2 && !photo.streetAddress.isEmpty {
            let dLat = abs(place.latitude - photo.point[1])
            let dLon = abs(place.longitude - photo.point[0])
            guard dLat <= 0.0006 && dLon <= 0.0012 else { continue }
            guard isWithinMeters(35, lat1: place.latitude, lon1: place.longitude, lat2: photo.point[1], lon2: photo.point[0]) else { continue }
            let targetName = placeNameNormalized ?? {
                let v = normalized(place.name)
                placeNameNormalized = v
                return v
            }()
            guard targetName == normalized(photo.name) else { continue }
            let targetAddress = placeAddressNormalized ?? {
                let v = normalized(place.address)
                placeAddressNormalized = v
                return v
            }()
            guard targetAddress.hasSuffix(normalized(photo.streetAddress)) else { continue }
            if matched != nil { return nil }
            matched = photo
        }
        return matched
    }

    private static func canonicalAtlasID(from providerID: String) -> String {
        guard providerID.hasPrefix("osm-") else { return providerID }
        let range = NSRange(providerID.startIndex..<providerID.endIndex, in: providerID)
        return osmIDRegex.stringByReplacingMatches(in: providerID, range: range, withTemplate: "poi/$1/$2")
    }

    private static func isWithinMeters(_ meters: CLLocationDistance, lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Bool {
        guard abs(lat1 - lat2) <= 0.001 && abs(lon1 - lon2) <= 0.002 else { return false }
        return CLLocation(latitude: lat1, longitude: lon1)
            .distance(from: CLLocation(latitude: lat2, longitude: lon2)) <= meters
    }

    private static func normalized(_ text: String) -> String {
        // Fold both spellings to the same script; Hans→Hant cannot infer 麵 from 面 reliably.
        let canonical = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        return canonical.folding(options: [.widthInsensitive, .caseInsensitive], locale: zhTWLocale)
            .replacingOccurrences(of: "臺", with: "台")
            .components(separatedBy: .whitespacesAndNewlines).joined()
    }
}

@MainActor
private enum LiveBundledPhotoImage {
    static let cache = NSCache<NSURL, UIImage>()
    static func image(_ photo: LiveBundledBusinessPhoto) -> UIImage? {
        guard let url = photo.fileURL else { return nil }
        if let image = cache.object(forKey: url as NSURL) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640
              ] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cgImage)
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.setObject(image, forKey: url as NSURL, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }
}

/// Plan 1 Apple MapKit legal photo-pin resolution (100% Google G6 compliant).
///
/// Strictly forbids ALL Google Places photos (both direct Google hosts and Railway
/// `/v0/places/photo` proxy URLs) on Apple MapKit surfaces.
/// Resolution priority:
/// 1. Verified non-Google business photo (`LiveBusinessPhotoSource` bundled or non-Google HTTPS
///    `businessPhotoUrls`, or hydrated non-Google AMap URLs such as `store.is.autonavi.com`).
/// 2. User's saved post/social cover (`place.sourceImageUrl`) when non-Google, non-proxy HTTPS.
/// 3. Native Apple `MKLookAroundSnapshotter` storefront thumbnail for non-Mainland coordinates.
/// 4. Compact monochrome category icon circle.
enum LiveMapPinPhotoSource: Equatable {
    case bundled(LiveBundledBusinessPhoto)
    case verifiedBusiness(URL)
    case savedSourceImage(URL)
    case lookAroundEligible
    case categoryIcon

    /// True only for user-saved post/social preview imagery (`place.sourceImageUrl`),
    /// never for verified business photos or Apple MapKit storefront snapshots.
    var isPostPreviewImage: Bool {
        if case .savedSourceImage = self { return true }
        return false
    }

    nonisolated static func isMapKitSafeRemoteURLNonisolated(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
        // Defense-in-depth: never allow Railway `/v0/places/photo` or Google-wrapped `/v0/places/media` onto Apple MapKit.
        guard !LiveRailwayPlacePhotoClient.isProxyPhotoPath(url),
              !LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(url) else {
            return false
        }
        // Strict Google G6 gate: blocks all Google photo URLs and Google photo CDN hosts (including trailing dots).
        guard !GooglePlacesPhotoURL.isGooglePlacesPhotoURL(url) else {
            return false
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let labels = host.split(separator: ".")
        var ipv4 = in_addr()
        guard labels.count >= 2, !host.contains(":"), !host.contains("["),
              host.withCString({ inet_aton($0, &ipv4) }) == 0,
              !["localhost", "local", "internal", "lan", "home", "test", "invalid"]
                .contains(String(labels.last ?? "")) else { return false }
        if labels.contains("google")
            || labels.contains("googleapis")
            || labels.contains("googleusercontent")
            || labels.contains("gstatic")
            || labels.contains("ggpht")
            || host == "goo.gl" || host.hasSuffix(".goo.gl")
            || host == "g.co" || host.hasSuffix(".g.co") {
            return false
        }
        return true
    }

    static func isMapKitSafeRemoteURL(
        _ url: URL,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL
    ) -> Bool {
        guard isMapKitSafeRemoteURLNonisolated(url) else { return false }
        guard !LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBaseURL) else {
            return false
        }
        guard GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(url) != nil else {
            return false
        }
        return true
    }

    static func isLookAroundEligible(_ place: Place) -> Bool {
        guard place.hasValidCoordinate else { return false }
        let wgs = place.wgs84Coordinate
        return !ChinaCoordinateTransform.isInsideMainlandChina(
            latitude: wgs.latitude,
            longitude: wgs.longitude
        )
    }

    static func resolve(
        _ place: Place,
        hydratedNonGoogleURLs: [URL] = [],
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        excludedPhotoKeys: Set<String> = []
    ) -> Self {
        // Tier 1a & 1b: Verified non-Google bundled or business photo.
        switch LiveBusinessPhotoSource.resolve(place, excludedPhotoKeys: excludedPhotoKeys) {
        case .bundled(let photo):
            return .bundled(photo)
        case .available(let url) where isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL):
            return .verifiedBusiness(url)
        default:
            break
        }

        // Tier 1c: Hydrated non-Google business photo (e.g. AMap `store.is.autonavi.com`).
        for url in hydratedNonGoogleURLs
            where isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL)
                && (excludedPhotoKeys.isEmpty || !excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url))) {
            return .verifiedBusiness(url)
        }

        // Tier 2: User's saved post/social cover image (IG/Threads/XHS food photo) if map-safe HTTPS.
        if let raw = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw),
           isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL),
           excludedPhotoKeys.isEmpty || !excludedPhotoKeys.contains(LiveHiddenPlacePhotoStore.normalizedKey(for: url)) {
            return .savedSourceImage(url)
        }

        // Tier 3: Native Apple MapKit Look Around thumbnail for non-Mainland coordinates.
        if isLookAroundEligible(place) {
            return .lookAroundEligible
        }

        // Tier 4: Compact monochrome category circle.
        return .categoryIcon
    }
}

/// Bounded concurrency & memory cache for Apple MapKit `MKLookAroundSnapshotter` pin thumbnails.
/// Skips Mainland China and invalid coordinates, caches up to 80 `120×120px` images, and applies
/// a 60-minute negative cache on unavailable scenes (without poisoning on task cancellation).
@MainActor
final class LiveMapLookAroundCache {
    static let shared = LiveMapLookAroundCache()
    static let maxCachedImages = 80
    static let maxNegativeEntries = 400
    static let negativeTTL: TimeInterval = 3_600
    static let snapshotPixelSize = CGSize(width: 120, height: 120)

    enum LoadOutcome: Equatable {
        case image(UIImage)
        case unavailable
        case cancelled
    }

    private final class InFlight {
        let task: Task<LoadOutcome, Never>
        var waiters: Int = 0
        init(task: Task<LoadOutcome, Never>) { self.task = task }
    }

    private let imageCache: NSCache<NSString, UIImage>
    private var negativeExpiries: [String: Date] = [:]
    private var inFlight: [String: InFlight] = [:]
    private var activeCount = 0
    private let maxConcurrent: Int
    private let loader: @MainActor (CLLocationCoordinate2D) async -> LoadOutcome
    private let nowProvider: () -> Date

    init(
        maxConcurrent: Int = 3,
        loader: @escaping @MainActor (CLLocationCoordinate2D) async -> LoadOutcome = LiveMapLookAroundCache.defaultLoad,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.loader = loader
        self.nowProvider = nowProvider
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = Self.maxCachedImages
        cache.totalCostLimit = 12 * 1_024 * 1_024
        self.imageCache = cache
    }

    static func isEligibleCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard ChinaCoordinateTransform.isValid(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return false
        }
        return !ChinaCoordinateTransform.isInsideMainlandChina(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }

    static func cacheKey(for coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.4f,%.4f", coordinate.latitude, coordinate.longitude)
    }

    func cachedImage(for coordinate: CLLocationCoordinate2D) -> UIImage? {
        guard Self.isEligibleCoordinate(coordinate) else { return nil }
        return imageCache.object(forKey: Self.cacheKey(for: coordinate) as NSString)
    }

    func isNegativelyCached(for coordinate: CLLocationCoordinate2D) -> Bool {
        guard Self.isEligibleCoordinate(coordinate) else { return false }
        let key = Self.cacheKey(for: coordinate)
        guard let expiry = negativeExpiries[key] else { return false }
        if expiry > nowProvider() { return true }
        negativeExpiries.removeValue(forKey: key)
        return false
    }

    func snapshot(for coordinate: CLLocationCoordinate2D) async -> UIImage? {
        guard Self.isEligibleCoordinate(coordinate) else { return nil }
        let key = Self.cacheKey(for: coordinate)
        if let hit = imageCache.object(forKey: key as NSString) { return hit }
        if isNegativelyCached(for: coordinate) { return nil }

        let entry: InFlight
        if let existing = inFlight[key] {
            entry = existing
        } else {
            let task = Task<LoadOutcome, Never> { @MainActor [weak self] in
                guard let self else { return .cancelled }
                while self.activeCount >= self.maxConcurrent {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return .cancelled }
                }
                guard !Task.isCancelled else { return .cancelled }
                self.activeCount += 1
                defer { self.activeCount -= 1 }

                let outcome = await self.loader(coordinate)
                switch outcome {
                case .image(let img):
                    let cost = img.cgImage.map { $0.bytesPerRow * $0.height } ?? (120 * 120 * 4)
                    self.imageCache.setObject(img, forKey: key as NSString, cost: cost)
                    self.negativeExpiries.removeValue(forKey: key)
                case .unavailable:
                    if !Task.isCancelled {
                        self.recordNegativeMiss(for: key)
                    }
                case .cancelled:
                    break
                }
                return outcome
            }
            entry = InFlight(task: task)
            inFlight[key] = entry
        }

        final class WaiterRelease: @unchecked Sendable {
            private var released = false
            @MainActor
            func release(in cache: LiveMapLookAroundCache?, key: String, entry: InFlight, cancelIfEmpty: Bool) {
                guard !released else { return }
                released = true
                guard let cache, let current = cache.inFlight[key], current === entry else { return }
                current.waiters = max(0, current.waiters - 1)
                if current.waiters == 0 {
                    if cancelIfEmpty { current.task.cancel() }
                    cache.inFlight.removeValue(forKey: key)
                }
            }
        }

        entry.waiters += 1
        let releaseToken = WaiterRelease()
        let outcome = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                releaseToken.release(in: self, key: key, entry: entry, cancelIfEmpty: true)
            }
        }

        releaseToken.release(in: self, key: key, entry: entry, cancelIfEmpty: false)

        guard !Task.isCancelled else { return nil }
        if case .image(let img) = outcome { return img }
        return nil
    }

    private func recordNegativeMiss(for key: String) {
        let now = nowProvider()
        negativeExpiries[key] = now.addingTimeInterval(Self.negativeTTL)
        if negativeExpiries.count > Self.maxNegativeEntries {
            negativeExpiries = negativeExpiries.filter { $0.value > now }
            if negativeExpiries.count > Self.maxNegativeEntries {
                let overflow = negativeExpiries.count - Self.maxNegativeEntries
                for staleKey in negativeExpiries.sorted(by: { $0.value < $1.value }).prefix(overflow).map(\.key) {
                    negativeExpiries.removeValue(forKey: staleKey)
                }
            }
        }
    }

    private nonisolated final class CancellableSceneRequest: @unchecked Sendable {
        let raw: MKLookAroundSceneRequest
        init(_ raw: MKLookAroundSceneRequest) { self.raw = raw }
        func cancel() { raw.cancel() }
    }

    private nonisolated final class CancellableSnapshotter: @unchecked Sendable {
        let raw: MKLookAroundSnapshotter
        init(_ raw: MKLookAroundSnapshotter) { self.raw = raw }
        func cancel() { raw.cancel() }
    }

    @MainActor
    static func defaultLoad(_ coordinate: CLLocationCoordinate2D) async -> LoadOutcome {
#if targetEnvironment(simulator)
        if LivePlanningReviewFixture.isRequested { return .unavailable }
#endif
        guard !Task.isCancelled else { return .cancelled }
        let sceneRequest = CancellableSceneRequest(MKLookAroundSceneRequest(coordinate: coordinate))
        do {
            let scene: MKLookAroundScene? = try await withTaskCancellationHandler {
                try await sceneRequest.raw.scene
            } onCancel: {
                sceneRequest.cancel()
            }
            guard !Task.isCancelled else { return .cancelled }
            guard let scene else { return .unavailable }
            let options = MKLookAroundSnapshotter.Options()
            options.size = Self.snapshotPixelSize
            options.pointOfInterestFilter = .includingAll
            let box = CancellableSnapshotter(MKLookAroundSnapshotter(scene: scene, options: options))
            let snapshot: MKLookAroundSnapshotter.Snapshot = try await withTaskCancellationHandler {
                try await box.raw.snapshot
            } onCancel: {
                box.cancel()
            }
            guard !Task.isCancelled else { return .cancelled }
            return .image(snapshot.image)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .unavailable
        }
    }
}

/// Viewport-level map pin thumbnail prefetcher & in-memory cache (`@MainActor ObservableObject`).
///
/// Lifted out of SwiftUI `Map` `Annotation` so `MKAnnotationView` immediately receives decoded
/// `UIImage` values as external inputs the moment visible pins appear on pan/zoom (no tap needed).
/// Strictly enforces Plan 1 Google G6 boundaries: ZERO Google domains and ZERO `/v0/places/photo`
/// proxy URLs are ever fetched or published for MapKit pins.
@MainActor
final class LiveMapPinImageStore: ObservableObject {
    static let maxPrefetchPins = 48
    static let maxConcurrentFetches = 6
    static let maxCachedThumbnails = 160
    /// Apple Look Around street-view thumbnails are intentionally disabled by default on map POI pins
    /// so venues without genuine food/shop photos render clean editorial category coins instead of road imagery.
    static let usesLookAroundByDefault = false
    nonisolated static let thumbnailMaxPixelSize = 120
    nonisolated static let maximumDownloadBytes = 4 * 1_024 * 1_024
    static let remoteFailureTTL: TimeInterval = 300
    static let mapSafeTransientRetryTTL: TimeInterval = 15

    struct LoadedPinVisual: Equatable {
        let image: UIImage
        let isPostPreview: Bool
        let version: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.version == rhs.version
                && lhs.isPostPreview == rhs.isPostPreview
                && lhs.image === rhs.image
        }
    }

    @Published private(set) var loadedImages: [UUID: LoadedPinVisual] = [:]

    private final class PinTaskBox {
        let token: UUID
        let task: Task<Void, Never>
        var generation: Int
        let hasPublicCover: Bool
        init(token: UUID, task: Task<Void, Never>, generation: Int, hasPublicCover: Bool) {
            self.token = token
            self.task = task
            self.generation = generation
            self.hasPublicCover = hasPublicCover
        }
    }

    private let thumbnailCache: NSCache<NSString, UIImage>
    private var postPreviewFlags: [String: Bool] = [:]
    private var remoteFailureExpiries: [String: Date] = [:]
    private var inFlightTasks: [UUID: PinTaskBox] = [:]
    private var activeViewportIDs: Set<UUID> = []
    private var activeFetchCount = 0
    private var prefetchGeneration = 0
    private var resetEpoch = 0
    private var nextVersion = 1
    private let maxPrefetchPins: Int
    private let maxConcurrent: Int
    private let apiBaseURL: String?
    private let bundledImageLoader: @MainActor (LiveBundledBusinessPhoto) -> UIImage?
    private let remoteImageLoader: @Sendable (URL) async -> UIImage?
    private let amapHydrator: (@MainActor (Place) async -> [URL])?
    private let mapSafeHydrator: (@MainActor (Place) async -> [URL])?
    private let mapSafeOutcomeHydrator: (@MainActor (Place) async -> LiveRailwayPlacePhotoClient.ResolveOutcome)?
    private let lookAroundLoader: @MainActor (CLLocationCoordinate2D) async -> UIImage?
    private let nowProvider: () -> Date
    private var mapSafeHydrationExpiries: [UUID: Date] = [:]

    init(
        maxPrefetchPins: Int = LiveMapPinImageStore.maxPrefetchPins,
        maxConcurrent: Int = LiveMapPinImageStore.maxConcurrentFetches,
        apiBaseURL: String? = LiveRailwayPlacePhotoClient.defaultAPIBaseURL,
        bundledImageLoader: @escaping @MainActor (LiveBundledBusinessPhoto) -> UIImage? = { photo in
            LiveBundledPhotoImage.image(photo)
        },
        remoteImageLoader: @escaping @Sendable (URL) async -> UIImage? = LiveMapPinImageStore.defaultRemoteImageLoader,
        amapHydrator: (@MainActor (Place) async -> [URL])? = nil,
        mapSafeHydrator: (@MainActor (Place) async -> [URL])? = nil,
        lookAroundLoader: @escaping @MainActor (CLLocationCoordinate2D) async -> UIImage? = { _ in nil },
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.maxPrefetchPins = max(1, maxPrefetchPins)
        self.maxConcurrent = max(1, maxConcurrent)
        self.apiBaseURL = apiBaseURL
        self.bundledImageLoader = bundledImageLoader
        self.remoteImageLoader = remoteImageLoader
        self.amapHydrator = amapHydrator
        // Default production path uses the global mapSafeOnly Railway hydrator (AMap + source_og + Wikimedia),
        // preserving transient vs confirmed-404 retry TTLs.
        // When a unit test explicitly injects `amapHydrator` alone, preserve its Mainland-only scope.
        if let mapSafeHydrator {
            self.mapSafeHydrator = mapSafeHydrator
            self.mapSafeOutcomeHydrator = nil
        } else if amapHydrator == nil {
            self.mapSafeHydrator = nil
            self.mapSafeOutcomeHydrator = { place in
                await LiveRailwayPlacePhotoClient.resolvePhotos(
                    for: place,
                    mapSafeOnly: true,
                    apiBaseURL: apiBaseURL
                )
            }
        } else {
            self.mapSafeHydrator = nil
            self.mapSafeOutcomeHydrator = nil
        }
        self.lookAroundLoader = lookAroundLoader
        self.nowProvider = nowProvider
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = Self.maxCachedThumbnails
        cache.totalCostLimit = 8 * 1_024 * 1_024
        self.thumbnailCache = cache
    }

    /// Prioritizes up to `limit` unclustered single pins within the active viewport (1.25× padded),
    /// ordered nearest-to-center first so the exact visible pins load immediately on pan/zoom.
    static func selectViewportPins(
        from singlePins: [LiveMapPlace],
        visibleRegion: MKCoordinateRegion?,
        limit: Int = LiveMapPinImageStore.maxPrefetchPins
    ) -> [LiveMapPlace] {
        guard limit > 0, !singlePins.isEmpty else { return [] }
        var seen = Set<UUID>()
        let unique = singlePins.filter { seen.insert($0.place.id).inserted }
        guard let region = visibleRegion,
              region.center.latitude.isFinite, region.center.longitude.isFinite,
              region.span.latitudeDelta.isFinite, region.span.latitudeDelta > 0,
              region.span.longitudeDelta.isFinite, region.span.longitudeDelta > 0 else {
            return Array(unique.prefix(limit))
        }
        let halfLat = (region.span.latitudeDelta * 0.5) * 1.25
        let halfLon = (region.span.longitudeDelta * 0.5) * 1.25
        func lonDelta(_ a: Double, _ b: Double) -> Double {
            let diff = abs(a - b)
            return min(diff, 360.0 - diff)
        }
        let inViewport = unique.filter { pin in
            abs(pin.coordinate.latitude - region.center.latitude) <= halfLat
                && lonDelta(pin.coordinate.longitude, region.center.longitude) <= halfLon
        }
        let sorted = inViewport.sorted { lhs, rhs in
            let dl = pow(lhs.coordinate.latitude - region.center.latitude, 2)
                + pow(lonDelta(lhs.coordinate.longitude, region.center.longitude), 2)
            let dr = pow(rhs.coordinate.latitude - region.center.latitude, 2)
                + pow(lonDelta(rhs.coordinate.longitude, region.center.longitude), 2)
            if dl != dr { return dl < dr }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(limit))
    }

    /// Synchronous read used inside `Annotation`: returns published visual or instant bundled image.
    func visual(for pin: LiveMapPlace) -> LoadedPinVisual? {
        if let existing = loadedImages[pin.place.id] {
            return existing
        }
        let key = pin.place.id.uuidString
        if let cached = thumbnailCache.object(forKey: key as NSString) {
            return LoadedPinVisual(image: cached, isPostPreview: postPreviewFlags[key] ?? false, version: 0)
        }
        if case .bundled(let photo) = LiveMapPinPhotoSource.resolve(pin.place, apiBaseURL: apiBaseURL),
           let image = bundledImageLoader(photo) {
            return LoadedPinVisual(image: image, isPostPreview: false, version: 0)
        }
        return nil
    }

    func cancelAll() {
        prefetchGeneration &+= 1
        for (_, box) in inFlightTasks {
            box.task.cancel()
        }
        inFlightTasks.removeAll()
    }

    func reset() {
        resetEpoch &+= 1
        cancelAll()
        activeViewportIDs.removeAll()
        loadedImages.removeAll()
        thumbnailCache.removeAllObjects()
        postPreviewFlags.removeAll()
        remoteFailureExpiries.removeAll()
        mapSafeHydrationExpiries.removeAll()
    }

    /// Prefetches thumbnails for up to `maxPrefetchPins` visible single pins with bounded concurrency
    /// (`maxConcurrent`). Generation-owned per-pin tasks ensure a cancelled pan/zoom prefetch never
    /// strands or skips a still-visible pin when a replacement prefetch starts immediately.
    func prefetch(pins: [LiveMapPlace], publicCoverURLs: [UUID: URL] = [:]) async {
        prefetchGeneration &+= 1
        let myGen = prefetchGeneration
        let capturedResetEpoch = resetEpoch

        var seen = Set<UUID>()
        let targets = Array(pins.filter { seen.insert($0.place.id).inserted }.prefix(maxPrefetchPins))
        let targetIDs = Set(targets.map(\.place.id))
        activeViewportIDs = targetIDs

        // Cancel tasks for pins that left the viewport, and purge any already-cancelled tasks.
        for (id, box) in inFlightTasks {
            if !targetIDs.contains(id) {
                box.task.cancel()
                inFlightTasks.removeValue(forKey: id)
            } else if box.task.isCancelled {
                inFlightTasks.removeValue(forKey: id)
            }
        }

        guard !targets.isEmpty, !Task.isCancelled else { return }

        var tasksToAwait: [Task<Void, Never>] = []
        for pin in targets {
            let placeID = pin.place.id
            if loadedImages[placeID] != nil { continue }
            let key = placeID.uuidString
            if let cached = thumbnailCache.object(forKey: key as NSString) {
                publish(image: cached, isPostPreview: postPreviewFlags[key] ?? false, for: placeID, keepIDs: targetIDs)
                continue
            }
            if case .bundled(let photo) = LiveMapPinPhotoSource.resolve(pin.place, apiBaseURL: apiBaseURL),
               let image = bundledImageLoader(photo) {
                cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: targetIDs)
                continue
            }
            let matchedPublicCover = publicCoverURLs[placeID]
            if let existing = inFlightTasks[placeID], !existing.task.isCancelled {
                if matchedPublicCover != nil && !existing.hasPublicCover {
                    // A verified canonical/public cover arrived while a coverless fallback task was running:
                    // supersede the stale task so the pin upgrades immediately instead of waiting on a miss.
                    existing.task.cancel()
                    inFlightTasks.removeValue(forKey: placeID)
                } else {
                    // Claim ownership so an older cancelled prefetch cannot kill a still-visible pin.
                    existing.generation = myGen
                    tasksToAwait.append(existing.task)
                    continue
                }
            }

            let taskToken = UUID()
            let task = Task<Void, Never> { @MainActor [weak self] in
                guard let self else { return }
                while self.activeFetchCount >= self.maxConcurrent {
                    do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
                }
                guard !Task.isCancelled, self.resetEpoch == capturedResetEpoch else { return }
                self.activeFetchCount += 1
                defer {
                    self.activeFetchCount = max(0, self.activeFetchCount - 1)
                    if self.inFlightTasks[placeID]?.token == taskToken {
                        self.inFlightTasks.removeValue(forKey: placeID)
                    }
                }
                await self.loadAndPublish(
                    pin: pin,
                    publicCoverURL: matchedPublicCover,
                    keepIDs: targetIDs,
                    expectedResetEpoch: capturedResetEpoch
                )
            }
            let box = PinTaskBox(
                token: taskToken,
                task: task,
                generation: myGen,
                hasPublicCover: matchedPublicCover != nil
            )
            inFlightTasks[placeID] = box
            tasksToAwait.append(task)
        }

        guard !tasksToAwait.isEmpty else { return }

        await withTaskCancellationHandler {
            for task in tasksToAwait {
                await task.value
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Only cancel tasks still owned by this generation; pins claimed by a newer
                // viewport prefetch keep running cleanly without losing progress.
                for (id, box) in self.inFlightTasks where box.generation == myGen {
                    box.task.cancel()
                    self.inFlightTasks.removeValue(forKey: id)
                }
            }
        }
    }

    private func loadAndPublish(
        pin: LiveMapPlace,
        publicCoverURL: URL?,
        keepIDs: Set<UUID>,
        expectedResetEpoch: Int
    ) async {
        let placeID = pin.place.id
        guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }

        let place = pin.place
        let wgs = place.wgs84Coordinate
        let isMainland = place.hasValidCoordinate
            && ChinaCoordinateTransform.isInsideMainlandChina(
                latitude: wgs.latitude,
                longitude: wgs.longitude
            )

        let excludedMapPhotoKeys = LiveHiddenPlacePhotoStore.shared.hiddenKeys.union(
            LivePlacePhotoRelevanceEvaluator.shared.rejectedOffTopicKeys(for: place.category)
        )

        // Tier 1a & 1b: Direct non-Google bundled or verified business photo.
        switch LiveMapPinPhotoSource.resolve(place, apiBaseURL: apiBaseURL, excludedPhotoKeys: excludedMapPhotoKeys) {
        case .bundled(let photo):
            if let image = bundledImageLoader(photo) {
                cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                return
            }
        case .verifiedBusiness(let url):
            if let image = await loadRemoteIfNotRecentlyFailed(url, category: place.category) {
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                return
            }
        default:
            break
        }

        guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }

        // Tier 1c: Matched publicVenue social cover (both publicVenue pins and saved pins matching a publicVenue).
        if let publicCoverURL,
           LiveMapPinPhotoSource.isMapKitSafeRemoteURL(publicCoverURL, apiBaseURL: apiBaseURL) {
            if let image = await loadRemoteIfNotRecentlyFailed(publicCoverURL, category: place.category) {
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                return
            }
            guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
        }

        // Legacy Mainland-only AMap test hook when explicitly injected without `mapSafeHydrator`.
        if isMainland, let amapHydrator {
            let hydratedURLs = await amapHydrator(place)
                .filter { LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0, apiBaseURL: apiBaseURL) }
            guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
            for url in hydratedURLs {
                if let image = await loadRemoteIfNotRecentlyFailed(url, category: place.category) {
                    guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                    cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                    return
                }
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
            }
        }

        // Tier 2: User's saved post/social cover (`place.sourceImageUrl`) if map-safe non-Google HTTPS.
        if let rawSource = place.sourceImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSource.isEmpty,
           let sourceURL = URL(string: rawSource),
           LiveMapPinPhotoSource.isMapKitSafeRemoteURL(sourceURL, apiBaseURL: apiBaseURL) {
            if let image = await loadRemoteIfNotRecentlyFailed(sourceURL, category: place.category) {
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                cacheAndPublish(image: image, isPostPreview: true, for: placeID, keepIDs: keepIDs)
                return
            }
            guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
        }

        // Tier 3: Railway `mapSafeOnly: true` hydrator (Mainland AMap + Taipei/Global source_og & Wikimedia).
        if mapSafeHydrator != nil || mapSafeOutcomeHydrator != nil {
            let shouldAttemptHydration: Bool = {
                if let expiry = mapSafeHydrationExpiries[placeID] {
                    if expiry > nowProvider() { return false }
                    mapSafeHydrationExpiries.removeValue(forKey: placeID)
                }
                return true
            }()
            if shouldAttemptHydration {
                let hydratedURLs: [URL]
                let emptyTTL: TimeInterval
                if let mapSafeHydrator {
                    hydratedURLs = await mapSafeHydrator(place)
                        .filter { LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0, apiBaseURL: apiBaseURL) }
                    emptyTTL = Self.remoteFailureTTL
                } else if let mapSafeOutcomeHydrator {
                    switch await mapSafeOutcomeHydrator(place) {
                    case .resolved(let set) where !set.requiresGoogleAttribution:
                        hydratedURLs = set.urls.filter {
                            LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0, apiBaseURL: apiBaseURL)
                        }
                        emptyTTL = Self.remoteFailureTTL
                    case .transientError:
                        hydratedURLs = []
                        emptyTTL = Self.mapSafeTransientRetryTTL
                    case .resolved, .notFound:
                        hydratedURLs = []
                        emptyTTL = Self.remoteFailureTTL
                    }
                } else {
                    hydratedURLs = []
                    emptyTTL = Self.remoteFailureTTL
                }
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                if hydratedURLs.isEmpty {
                    mapSafeHydrationExpiries[placeID] = nowProvider().addingTimeInterval(emptyTTL)
                } else {
                    for url in hydratedURLs {
                        if let image = await loadRemoteIfNotRecentlyFailed(url, category: place.category) {
                            guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                            cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                            return
                        }
                        guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                    }
                    mapSafeHydrationExpiries[placeID] = nowProvider().addingTimeInterval(Self.remoteFailureTTL)
                }
            }
        }

        // Tier 4: Native Apple MapKit Look Around thumbnail for non-Mainland coordinates.
        if LiveMapPinPhotoSource.isLookAroundEligible(place) {
            if let image = await lookAroundLoader(pin.coordinate) {
                guard !Task.isCancelled, resetEpoch == expectedResetEpoch else { return }
                cacheAndPublish(image: image, isPostPreview: false, for: placeID, keepIDs: keepIDs)
                return
            }
        }
    }

    private func loadRemoteIfNotRecentlyFailed(_ url: URL, category: PlaceCategory? = nil) async -> UIImage? {
        guard LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBaseURL) else { return nil }
        let normalizedKey = LiveHiddenPlacePhotoStore.normalizedKey(for: url)
        guard !LiveHiddenPlacePhotoStore.shared.isHidden(normalizedKey: normalizedKey) else { return nil }
        if let category,
           LivePlacePhotoRelevanceEvaluator.shared.isRejectedOffTopic(photoKey: normalizedKey, category: category) {
            return nil
        }
        let key = url.absoluteString
        if let expiry = remoteFailureExpiries[key] {
            if expiry > nowProvider() { return nil }
            remoteFailureExpiries.removeValue(forKey: key)
        }
        let image = await remoteImageLoader(url)
        if let image {
            remoteFailureExpiries.removeValue(forKey: key)
            return image
        }
        if !Task.isCancelled {
            recordRemoteFailure(for: key)
        }
        return nil
    }

    private func recordRemoteFailure(for key: String) {
        let now = nowProvider()
        remoteFailureExpiries[key] = now.addingTimeInterval(Self.remoteFailureTTL)
        if remoteFailureExpiries.count > 200 {
            remoteFailureExpiries = remoteFailureExpiries.filter { $0.value > now }
        }
    }

    private func cacheAndPublish(image: UIImage, isPostPreview: Bool, for placeID: UUID, keepIDs: Set<UUID> = []) {
        let key = placeID.uuidString
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? (Self.thumbnailMaxPixelSize * Self.thumbnailMaxPixelSize * 4)
        thumbnailCache.setObject(image, forKey: key as NSString, cost: cost)
        postPreviewFlags[key] = isPostPreview
        publish(image: image, isPostPreview: isPostPreview, for: placeID, keepIDs: keepIDs)
    }

    private func publish(image: UIImage, isPostPreview: Bool, for placeID: UUID, keepIDs: Set<UUID> = []) {
        let version = nextVersion
        nextVersion &+= 1
        loadedImages[placeID] = LoadedPinVisual(image: image, isPostPreview: isPostPreview, version: version)
        if loadedImages.count > Self.maxCachedThumbnails {
            let overflow = loadedImages.count - Self.maxCachedThumbnails
            // Protect the LIVE viewport (`activeViewportIDs`) rather than a stale generation snapshot
            // so adopted in-flight tasks never evict currently visible pins.
            let protectedIDs = activeViewportIDs.isEmpty ? keepIDs : activeViewportIDs
            let evictable = loadedImages
                .filter { $0.key != placeID && !protectedIDs.contains($0.key) }
                .sorted { $0.value.version < $1.value.version }
                .prefix(overflow)
                .map(\.key)
            for staleID in evictable {
                loadedImages.removeValue(forKey: staleID)
            }
        }
    }

    nonisolated static func decodeThumbnail(
        from data: Data,
        maxPixelSize: Int = LiveMapPinImageStore.thumbnailMaxPixelSize
    ) -> UIImage? {
        guard !data.isEmpty, data.count <= maximumDownloadBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(32, maxPixelSize)
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private nonisolated final class MapPinRedirectGateDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let targetURL = request.url,
                  LiveMapPinPhotoSource.isMapKitSafeRemoteURLNonisolated(targetURL) else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private nonisolated static let mapPinRedirectDelegate = MapPinRedirectGateDelegate()
    private nonisolated static let mapPinSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config, delegate: mapPinRedirectDelegate, delegateQueue: nil)
    }()

    nonisolated static func defaultRemoteImageLoader(_ url: URL) async -> UIImage? {
        let isAllowed: Bool = await MainActor.run {
#if targetEnvironment(simulator)
            if LivePlanningReviewFixture.isRequested { return false }
#endif
            return LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url)
        }
        guard !Task.isCancelled, isAllowed else { return nil }
        // Check persistent disk cache off @MainActor for instant zero-VPN pin rendering
        if let cached = await CachedImageStore.shared.cachedDiskImageAsync(for: url) {
            return cached
        }
        let isGoogleWrapped = LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(url)
        guard !isGoogleWrapped else { return nil }
        let preferProxyNow = await MainActor.run {
            CachedImageStore.shared.failoverState.shouldPreferProxyImmediately(for: url)
        }
        let isBlockedHost = LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url)
        if !preferProxyNow {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = isBlockedHost ? 2.5 : 6.0
            request.cachePolicy = .returnCacheDataElseLoad
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            if let host = LiveChinaImageProxyPolicy.normalizedHost(url),
               host == "wikimedia.org" || host.hasSuffix(".wikimedia.org") {
                request.setValue("SavvyMapPins/1.0 (+https://savvy.app)", forHTTPHeaderField: "User-Agent")
            }
            do {
                let (data, response) = try await mapPinSession.data(for: request)
                if !Task.isCancelled,
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   http.expectedContentLength <= Int64(maximumDownloadBytes),
                   data.count <= maximumDownloadBytes,
                   let finalURL = http.url {
                    let finalURLAllowed: Bool = await MainActor.run {
                        LiveMapPinPhotoSource.isMapKitSafeRemoteURL(finalURL)
                    }
                    if !Task.isCancelled, finalURLAllowed,
                       let image = await Task.detached(priority: .utility, operation: { decodeThumbnail(from: data) }).value {
                        await MainActor.run {
                            CachedImageStore.shared.failoverState.recordDirectSuccess(for: url)
                            CachedImageStore.shared.persistImage(image, rawData: data, for: url)
                        }
                        return image
                    }
                }
            } catch {
                // Fall through to non-Google Railway media proxy failover below.
            }
            if !Task.isCancelled, isBlockedHost {
                await MainActor.run {
                    CachedImageStore.shared.failoverState.recordDirectFailure(for: url)
                }
            }
        }
        // Failover strictly for non-Google, non-China-native external HTTPS URLs via authenticated `/v0/places/media`.
        guard !Task.isCancelled,
              !LiveChinaImageProxyPolicy.isChinaNativeFastHost(url),
              !LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(url) else { return nil }
        let proxyURL: URL? = await MainActor.run {
            LiveRailwayPlacePhotoClient.mediaProxyURL(for: url)
        }
        guard let proxyURL,
              !LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(proxyURL),
              let headers = await LiveRailwayPlacePhotoClient.authHeaders() else { return nil }
        var proxyRequest = URLRequest(url: proxyURL)
        proxyRequest.httpMethod = "GET"
        proxyRequest.timeoutInterval = 10
        proxyRequest.cachePolicy = .returnCacheDataElseLoad
        proxyRequest.setValue("image/*", forHTTPHeaderField: "Accept")
        for (name, value) in headers {
            proxyRequest.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: proxyRequest)
            guard !Task.isCancelled,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= maximumDownloadBytes,
                  let image = await Task.detached(priority: .utility, operation: { decodeThumbnail(from: data) }).value else {
                return nil
            }
            await MainActor.run {
                CachedImageStore.shared.persistImage(image, rawData: data, for: url)
            }
            return image
        } catch {
            return nil
        }
    }

    @MainActor
    static func defaultMapSafeHydrator(_ place: Place) async -> [URL] {
        guard case .resolved(let set) = await LiveRailwayPlacePhotoClient.resolvePhotos(for: place, mapSafeOnly: true),
              !set.requiresGoogleAttribution else {
            return []
        }
        return set.urls.filter { LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0) }
    }

    @MainActor
    static func defaultAmapHydrator(_ place: Place) async -> [URL] {
        await defaultMapSafeHydrator(place)
    }
}

/// Pure, synchronous, zero-layout-shift MapKit pin visual rendered inside `Annotation`.
/// All photo downloading, AMap hydration, and `UIImage` decoding happen in `LiveMapPinImageStore`
/// at the `LiveInteractiveMapSurface` level so `MKAnnotationView` updates immediately on pan/zoom.
@MainActor
struct LiveMapPinPhoto: View {
    let category: PlaceCategory
    let visual: LiveMapPinImageStore.LoadedPinVisual?
    let isActive: Bool
    let showsBookmarkBadge: Bool
    let reduceMotion: Bool
    let photoDiameter: CGFloat
    let activePhotoDiameter: CGFloat
    let compactIconDiameter: CGFloat
    let activeIconDiameter: CGFloat
    let selectionSpring: Spring

    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        ZStack(alignment: .bottom) {
            if let visual {
                if visual.isPostPreview {
                    postPreviewCard(Image(uiImage: visual.image).resizable().scaledToFill())
                } else {
                    photoCircle(Image(uiImage: visual.image).resizable().scaledToFill())
                }
            } else {
                compactIconCircle
            }
        }
        // Fixed 40×40pt bottom-aligned box ensures zero layout shift between 30pt icon and 40pt photo.
        .frame(width: photoDiameter, height: photoDiameter, alignment: .bottom)
        .id(visual?.version ?? 0)
    }

    private func photoCircle<Content: View>(_ image: Content) -> some View {
        image
            .frame(width: photoDiameter, height: photoDiameter)
            .clipShape(Circle())
            .overlay(
                Circle().stroke(
                    isActive ? EditsPalette.ink : Color.white,
                    lineWidth: isActive ? 3 : 2.5
                )
            )
            .overlay(
                Circle().stroke(Color.black.opacity(0.10), lineWidth: 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if showsBookmarkBadge { bookmarkBadge.offset(x: 3, y: -3) }
            }
            .scaleEffect(isActive ? activePhotoDiameter / photoDiameter : 1, anchor: .bottom)
            .animation(reduceMotion ? nil : .spring(selectionSpring), value: isActive)
    }

    /// Visually and semantically distinct pin treatment for user-saved post covers
    /// (`place.sourceImageUrl`): rounded-square frame + compact `link` source badge
    /// + explicit post-preview VoiceOver label so post imagery is never confused with
    /// verified branch photos (`AGENTS.md` / `DESIGN.md`).
    private func postPreviewCard<Content: View>(_ image: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return image
            .frame(width: photoDiameter, height: photoDiameter)
            .clipShape(shape)
            .overlay(
                shape.stroke(
                    isActive ? EditsPalette.ink : Color.white,
                    lineWidth: isActive ? 3 : 2.5
                )
            )
            .overlay(
                shape.stroke(Color.black.opacity(0.10), lineWidth: 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if showsBookmarkBadge { bookmarkBadge.offset(x: 3, y: -3) }
            }
            .overlay(alignment: .bottomTrailing) {
                postPreviewLinkBadge.offset(x: 3, y: 3)
            }
            .scaleEffect(isActive ? activePhotoDiameter / photoDiameter : 1, anchor: .bottom)
            .animation(reduceMotion ? nil : .spring(selectionSpring), value: isActive)
            .accessibilityLabel(language.localized(
                english: "Saved post preview",
                traditionalChinese: "收藏貼文預覽圖",
                simplifiedChinese: "收藏帖子预览图",
                japanese: "保存した投稿のプレビュー",
                korean: "저장한 게시물 미리보기"
            ))
    }

    private var postPreviewLinkBadge: some View {
        Image(systemName: "link")
            .font(.system(size: 7.5, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 14, height: 14)
            .background(EditsPalette.ink, in: Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }

    private var compactIconCircle: some View {
        Image(systemName: category.iconName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: compactIconDiameter, height: compactIconDiameter)
            .background(EditsPalette.ink, in: Circle())
            .overlay(
                Circle().stroke(Color.white, lineWidth: isActive ? 2.5 : 2)
            )
            .overlay(
                Circle().stroke(isActive ? EditsPalette.ink : Color.black.opacity(0.14), lineWidth: isActive ? 1.5 : 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if showsBookmarkBadge { bookmarkBadge.offset(x: 3, y: -3) }
            }
            .scaleEffect(isActive ? activeIconDiameter / compactIconDiameter : 1, anchor: .bottom)
            .animation(reduceMotion ? nil : .spring(selectionSpring), value: isActive)
    }

    private var bookmarkBadge: some View {
        Image(systemName: "bookmark.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(4)
            .background(EditsPalette.ink, in: Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

// MARK: - User-Hidden Photo Store & On-Device Vision Relevance Filter

/// Persists user-hidden irrelevant place photos using canonical photo identity keys so hiding a
/// Railway-proxied Google photo also hides its direct Google URL (and vice versa across widths).
@MainActor
final class LiveHiddenPlacePhotoStore: ObservableObject {
    static let shared = LiveHiddenPlacePhotoStore()
    static let storageKey = "savvy.hiddenPlacePhotos.v1"
    static let maxEntries = 500

    nonisolated private static let sizingQueryKeys: Set<String> = [
        "maxwidth", "maxheight", "maxwidthpx", "maxheightpx", "key", "w", "width", "h", "height"
    ]

    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var offTopicRevision: UInt64 = 0
    private let defaults: UserDefaults
    private var orderedKeys: [String]
    private(set) var hiddenKeys: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.storageKey) ?? []
        var unique: [String] = []
        var seen = Set<String>()
        for key in saved.suffix(Self.maxEntries) where !key.isEmpty && seen.insert(key).inserted {
            unique.append(key)
        }
        self.orderedKeys = unique
        self.hiddenKeys = seen
    }

    nonisolated static func normalizedKey(for url: URL) -> String {
        normalizedKey(for: url.absoluteString)
    }

    nonisolated static func normalizedKey(for rawURLString: String) -> String {
        let trimmed: String
        if let first = rawURLString.first, let last = rawURLString.last, !first.isWhitespace, !last.isWhitespace {
            trimmed = rawURLString
        } else {
            trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return "" }
        // Fast path for direct Google Places v1 media URLs (avoids Foundation URLComponents allocation on hot paths).
        if trimmed.hasPrefix("https://places.googleapis.com/v1/") {
            let afterPrefix = trimmed.dropFirst("https://places.googleapis.com/v1/".count)
            let pathPart = afterPrefix.prefix { $0 != "?" && $0 != "#" }
            let cleanPath = pathPart.hasSuffix("/") ? pathPart.dropLast() : pathPart
            if cleanPath.hasSuffix("/media") {
                let ref = cleanPath.dropLast("/media".count)
                if !ref.isEmpty {
                    return "gphoto:\(ref)"
                }
            }
        }
        guard let components = URLComponents(string: trimmed) else {
            return trimmed.lowercased()
        }
        let queryItems = components.queryItems ?? []
        // Collapse Railway proxy `?ref=places/.../photos/...` or `?ref=legacy:<token>`
        // and legacy `?photo_reference=...` / `?photoreference=...`.
        if let refItem = queryItems.first(where: { $0.name.lowercased() == "ref" }),
           let ref = refItem.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ref.isEmpty {
            if ref.lowercased().hasPrefix("legacy:") {
                let legacyToken = String(ref.dropFirst("legacy:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !legacyToken.isEmpty {
                    return "gref:\(legacyToken)"
                }
            }
            return "gphoto:\(ref)"
        }
        if let legacyRef = queryItems.first(where: {
               let lower = $0.name.lowercased()
               return lower == "photo_reference" || lower == "photoreference"
           }),
           let ref = legacyRef.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ref.isEmpty {
            return "gref:\(ref)"
        }
        // Collapse direct Google Places v1 `/v1/places/<id>/photos/<photo>/media` to the exact same `gphoto:` key.
        let host = (components.host ?? "")
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host == "places.googleapis.com" {
            let trimmedPath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
            let lowerPath = trimmedPath.lowercased()
            if lowerPath.hasPrefix("/v1/"), lowerPath.hasSuffix("/media") {
                let start = trimmedPath.index(trimmedPath.startIndex, offsetBy: 4)
                let end = trimmedPath.index(trimmedPath.endIndex, offsetBy: -6)
                if start < end {
                    let ref = String(trimmedPath[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ref.isEmpty {
                        return "gphoto:\(ref)"
                    }
                }
            }
        }
        guard !host.isEmpty else { return "" }
        let scheme = (components.scheme ?? "https").lowercased()
        let path = components.path
        let keptQuery = queryItems
            .filter { !sizingQueryKeys.contains($0.name.lowercased()) }
            .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            .map { item in
                if let val = item.value { return "\(item.name)=\(val)" }
                return item.name
            }
            .joined(separator: "&")
        if keptQuery.isEmpty {
            return "\(scheme)://\(host)\(path)"
        }
        return "\(scheme)://\(host)\(path)?\(keptQuery)"
    }

    func isHidden(normalizedKey key: String) -> Bool {
        !key.isEmpty && hiddenKeys.contains(key)
    }

    func isHidden(url: URL) -> Bool {
        isHidden(normalizedKey: Self.normalizedKey(for: url))
    }

    func isHidden(urlString: String) -> Bool {
        isHidden(normalizedKey: Self.normalizedKey(for: urlString))
    }

    func hide(url: URL) {
        hide(urlString: url.absoluteString)
    }

    func hide(urlString: String) {
        let key = Self.normalizedKey(for: urlString)
        guard !key.isEmpty else { return }
        guard hiddenKeys.insert(key).inserted else { return }
        orderedKeys.append(key)
        if orderedKeys.count > Self.maxEntries {
            let overflow = orderedKeys.count - Self.maxEntries
            let dropped = orderedKeys.prefix(overflow)
            orderedKeys.removeFirst(overflow)
            for item in dropped {
                hiddenKeys.remove(item)
            }
        }
        defaults.set(orderedKeys, forKey: Self.storageKey)
        revision &+= 1
    }

    func unhideAll() {
        guard !orderedKeys.isEmpty || !hiddenKeys.isEmpty else { return }
        orderedKeys.removeAll()
        hiddenKeys.removeAll()
        defaults.removeObject(forKey: Self.storageKey)
        revision &+= 1
    }
}

/// Pure, deterministic category-aware relevance scoring for Vision image-classification labels.
/// Protects legitimate venue/food/interior photos with high precision while filtering obvious
/// Google Maps off-topic photos (clothing racks, parked cars, asphalt roads, receipts).
enum LivePlacePhotoRelevanceScorer {
    enum Verdict: Equatable, Sendable {
        case strongMatch(score: Double)
        case neutral
        case offTopic(score: Double, reason: String)

        var isOffTopic: Bool {
            if case .offTopic = self { return true }
            return false
        }
    }

    private static let foodDrinkPositiveLabels: Set<String> = [
        "food", "dish", "meal", "cuisine", "seafood", "sushi", "sashimi", "fish", "shellfish",
        "ramen", "noodle", "soup", "stew", "broth", "hot_pot", "dumpling", "dim_sum",
        "meat", "steak", "pork", "beef", "chicken", "barbecue", "grill", "roast", "fried_food",
        "rice", "rice_dish", "pasta", "pizza", "burger", "sandwich", "taco", "salad", "vegetable", "fruit",
        "dessert", "cake", "pastry", "bakery", "bread", "cookie", "pie", "ice_cream", "chocolate", "pudding", "pancake", "waffle",
        "coffee", "espresso", "latte", "cappuccino", "tea", "matcha", "beverage", "drink", "juice", "smoothie",
        "cocktail", "beer", "wine", "alcohol", "liquor", "bar", "pub",
        "plate", "bowl", "platter", "tableware", "cutlery", "chopsticks", "mug", "cup", "glassware",
        "restaurant", "cafe", "dining_room", "dining_table", "kitchen", "buffet", "banquet", "bistro"
    ]

    private static let hotelPositiveLabels: Set<String> = [
        "bedroom", "bed", "hotel", "resort", "lobby", "living_room", "suite", "interior", "room",
        "bathroom", "bathtub", "swimming_pool", "pool", "balcony", "terrace", "architecture", "building", "facade", "lounge"
    ]

    private static let shoppingPositiveLabels: Set<String> = [
        "shop", "store", "boutique", "mall", "retail", "shelf", "display_case", "clothing", "apparel",
        "footwear", "shoe", "handbag", "jewelry", "cosmetics", "bookstore", "book", "gift", "interior", "market"
    ]

    private static let apparelOffTopicLabels: Set<String> = [
        "clothing", "apparel", "garment", "shirt", "t_shirt", "dress", "pants", "trousers", "jeans",
        "jacket", "coat", "sweater", "skirt", "pajama", "sleepwear", "lingerie", "underwear", "sock",
        "shoe", "footwear", "sneaker", "boot", "sandal", "hat", "cap", "handbag", "purse", "luggage", "suitcase",
        "textile", "fabric", "laundry", "closet", "wardrobe", "mannequin", "costume", "uniform", "boutique", "clothing_rack", "hanger"
    ]

    private static let vehicleRoadOffTopicLabels: Set<String> = [
        "car", "automobile", "vehicle", "truck", "van", "bus", "motorcycle", "scooter", "moped", "bicycle",
        "parking_lot", "parking", "traffic", "road", "highway", "asphalt", "street_sign", "traffic_light",
        "license_plate", "tire", "wheel", "windshield", "crosswalk"
    ]

    private static let strictClutterOffTopicLabels: Set<String> = [
        "receipt", "screenshot", "qr_code", "barcode", "document", "paperwork", "invoice"
    ]

    private static let foodClutterOffTopicLabels: Set<String> = strictClutterOffTopicLabels.union([
        "text", "handwriting", "flyer", "poster", "billboard", "map", "chart", "diagram"
    ])

    static func evaluate(
        observations: [(identifier: String, confidence: Float)],
        category: PlaceCategory
    ) -> Verdict {
        var maxFood: Float = 0
        var maxHotel: Float = 0
        var maxShopping: Float = 0
        var maxApparel: Float = 0
        var sumApparel: Float = 0
        var maxVehicleRoad: Float = 0
        var sumVehicleRoad: Float = 0
        var maxStrictClutter: Float = 0
        var maxFoodClutter: Float = 0

        for (rawID, rawConf) in observations {
            guard rawConf.isFinite, rawConf > 0 else { continue }
            let conf = min(Float(1.0), rawConf)
            let isCleanLowerASCII = !rawID.isEmpty && rawID.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || $0 == 95 || ($0 >= 48 && $0 <= 57) }
            let id = isCleanLowerASCII ? rawID : rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !id.isEmpty else { continue }

            if foodDrinkPositiveLabels.contains(id) {
                maxFood = max(maxFood, conf)
            }
            if hotelPositiveLabels.contains(id) {
                maxHotel = max(maxHotel, conf)
            }
            if shoppingPositiveLabels.contains(id) {
                maxShopping = max(maxShopping, conf)
            }
            if apparelOffTopicLabels.contains(id) {
                maxApparel = max(maxApparel, conf)
                sumApparel += conf
            }
            if vehicleRoadOffTopicLabels.contains(id) {
                maxVehicleRoad = max(maxVehicleRoad, conf)
                sumVehicleRoad += conf
            }
            if strictClutterOffTopicLabels.contains(id) {
                maxStrictClutter = max(maxStrictClutter, conf)
            }
            if foodClutterOffTopicLabels.contains(id) {
                maxFoodClutter = max(maxFoodClutter, conf)
            }
        }

        switch category {
        case .food, .cafe, .bar:
            // Hard safety invariant: any credible food/drink/dining signal protects the photo.
            if maxFood >= 0.25 {
                return .strongMatch(score: Double(maxFood))
            }
            if maxFood >= 0.22 {
                return .neutral
            }
            if maxApparel >= 0.35 || sumApparel >= 0.55 {
                return .offTopic(score: Double(max(maxApparel, min(1.0, sumApparel))), reason: "apparel")
            }
            if maxVehicleRoad >= 0.45 || sumVehicleRoad >= 0.70 {
                return .offTopic(score: Double(max(maxVehicleRoad, min(1.0, sumVehicleRoad))), reason: "vehicle_road")
            }
            if maxFoodClutter >= 0.60 {
                return .offTopic(score: Double(maxFoodClutter), reason: "clutter")
            }
            return .neutral

        case .stay:
            if maxHotel >= 0.28 {
                return .strongMatch(score: Double(maxHotel))
            }
            if maxHotel >= 0.22 {
                return .neutral
            }
            if maxApparel >= 0.50 || sumApparel >= 0.75 {
                return .offTopic(score: Double(maxApparel), reason: "apparel")
            }
            if maxVehicleRoad >= 0.55 {
                return .offTopic(score: Double(maxVehicleRoad), reason: "vehicle_road")
            }
            if maxStrictClutter >= 0.60 {
                return .offTopic(score: Double(maxStrictClutter), reason: "clutter")
            }
            return .neutral

        case .shopping:
            // Shopping venues legitimately display clothing/apparel! Never reject apparel here.
            if maxShopping >= 0.25 {
                return .strongMatch(score: Double(maxShopping))
            }
            if maxShopping >= 0.20 {
                return .neutral
            }
            if maxVehicleRoad >= 0.60 {
                return .offTopic(score: Double(maxVehicleRoad), reason: "vehicle_road")
            }
            if maxStrictClutter >= 0.65 {
                return .offTopic(score: Double(maxStrictClutter), reason: "clutter")
            }
            return .neutral

        case .attraction:
            // Attractions legitimately include streets, facades, and transport.
            if maxStrictClutter >= 0.65 {
                return .offTopic(score: Double(maxStrictClutter), reason: "clutter")
            }
            return .neutral
        }
    }

    /// Filters out user-hidden and Vision-rejected off-topic photo IDs, then stably promotes
    /// `.strongMatch` photos ahead of `.neutral` / unclassified photos.
    static func orderedVisibleIDs(
        ids: [String],
        keyForID: (String) -> String,
        verdictsByKey: [String: Verdict],
        hiddenKeys: Set<String>,
        protectedIDs: Set<String> = []
    ) -> [String] {
        struct Ranked {
            let id: String
            let originalIndex: Int
            let strongScore: Double?
        }
        var kept: [Ranked] = []
        kept.reserveCapacity(ids.count)
        for (idx, id) in ids.enumerated() {
            let key = keyForID(id)
            if !protectedIDs.contains(id) {
                if !key.isEmpty && hiddenKeys.contains(key) {
                    continue
                }
                if let verdict = verdictsByKey[key], verdict.isOffTopic {
                    continue
                }
            }
            let strongScore: Double? = {
                if case .strongMatch(let score) = verdictsByKey[key] { return score }
                return nil
            }()
            kept.append(Ranked(id: id, originalIndex: idx, strongScore: strongScore))
        }
        kept.sort { lhs, rhs in
            switch (lhs.strongScore, rhs.strongScore) {
            case let (l?, r?):
                // Quantize to fixed 5% score buckets so the comparator forms a strict weak ordering.
                let lBucket = l.isFinite ? Int((l * 20.0).rounded()) : Int.min
                let rBucket = r.isFinite ? Int((r * 20.0).rounded()) : Int.min
                if lBucket != rBucket { return lBucket > rBucket }
                return lhs.originalIndex < rhs.originalIndex
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return lhs.originalIndex < rhs.originalIndex
            }
        }
        return kept.map(\.id)
    }
}

/// Ephemeral in-memory, on-device Apple Vision (`VNClassifyImageRequest`) relevance evaluator.
/// Zero network traffic, $0 cost, and never persists Google photo bytes or derived verdicts to disk.
@MainActor
final class LivePlacePhotoRelevanceEvaluator: ObservableObject {
    static let shared = LivePlacePhotoRelevanceEvaluator()
    static let maxCacheEntries = 300
    static let maxConcurrent = 2

    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var offTopicRevision: UInt64 = 0

    private let classifier: @Sendable (CGImage) async -> [(String, Float)]
    private var verdictsByCacheKey: [String: LivePlacePhotoRelevanceScorer.Verdict] = [:]
    private var insertionOrder: [String] = []
    private var inFlightKeys: Set<String> = []
    private var activeCount = 0

    init(
        classifier: @escaping @Sendable (CGImage) async -> [(String, Float)] = LivePlacePhotoRelevanceEvaluator.defaultVisionClassify
    ) {
        self.classifier = classifier
    }

    private static func cacheKey(photoKey: String, category: PlaceCategory) -> String {
        "\(category.rawValue)|\(photoKey)"
    }

    func verdict(forPhotoKey photoKey: String, category: PlaceCategory) -> LivePlacePhotoRelevanceScorer.Verdict? {
        guard !photoKey.isEmpty else { return nil }
        return verdictsByCacheKey[Self.cacheKey(photoKey: photoKey, category: category)]
    }

    func isRejectedOffTopic(photoKey: String, category: PlaceCategory) -> Bool {
        verdict(forPhotoKey: photoKey, category: category)?.isOffTopic ?? false
    }

    func verdictsSnapshot(for category: PlaceCategory) -> [String: LivePlacePhotoRelevanceScorer.Verdict] {
        let prefix = "\(category.rawValue)|"
        var result: [String: LivePlacePhotoRelevanceScorer.Verdict] = [:]
        for (cacheKey, verdict) in verdictsByCacheKey where cacheKey.hasPrefix(prefix) {
            let photoKey = String(cacheKey.dropFirst(prefix.count))
            result[photoKey] = verdict
        }
        return result
    }

    func rejectedOffTopicKeys(for category: PlaceCategory) -> Set<String> {
        let prefix = "\(category.rawValue)|"
        var rejected = Set<String>()
        for (cacheKey, verdict) in verdictsByCacheKey where verdict.isOffTopic && cacheKey.hasPrefix(prefix) {
            rejected.insert(String(cacheKey.dropFirst(prefix.count)))
        }
        return rejected
    }

    func evaluateIfNeeded(image: UIImage, photoKey: String, category: PlaceCategory) {
        guard !photoKey.isEmpty else { return }
        let key = Self.cacheKey(photoKey: photoKey, category: category)
        guard verdictsByCacheKey[key] == nil, !inFlightKeys.contains(key) else { return }
        guard let cgImage = image.cgImage else { return }
        inFlightKeys.insert(key)
        let classify = self.classifier
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.inFlightKeys.remove(key) }
            while self.activeCount >= Self.maxConcurrent {
                do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self.activeCount += 1
            let observations = await Task.detached(priority: .utility) {
                await classify(cgImage)
            }.value
            self.activeCount = max(0, self.activeCount - 1)
            let verdict = LivePlacePhotoRelevanceScorer.evaluate(
                observations: observations,
                category: category
            )
            self.store(verdict: verdict, forCacheKey: key)
        }
    }

    @discardableResult
    func evaluateNow(image: UIImage, photoKey: String, category: PlaceCategory) async -> LivePlacePhotoRelevanceScorer.Verdict {
        guard !photoKey.isEmpty, let cgImage = image.cgImage else { return .neutral }
        let key = Self.cacheKey(photoKey: photoKey, category: category)
        if let cached = verdictsByCacheKey[key] { return cached }
        let observations = await classifier(cgImage)
        let verdict = LivePlacePhotoRelevanceScorer.evaluate(observations: observations, category: category)
        store(verdict: verdict, forCacheKey: key)
        return verdict
    }

    func reset() {
        verdictsByCacheKey.removeAll()
        insertionOrder.removeAll()
        inFlightKeys.removeAll()
        revision &+= 1
        offTopicRevision &+= 1
    }

    private func store(verdict: LivePlacePhotoRelevanceScorer.Verdict, forCacheKey key: String) {
        if verdictsByCacheKey[key] == nil {
            insertionOrder.append(key)
        }
        verdictsByCacheKey[key] = verdict
        if insertionOrder.count > Self.maxCacheEntries {
            let overflow = insertionOrder.count - Self.maxCacheEntries
            let dropped = insertionOrder.prefix(overflow)
            insertionOrder.removeFirst(overflow)
            for item in dropped {
                verdictsByCacheKey.removeValue(forKey: item)
            }
        }
        // Only wake SwiftUI views when the verdict actually reorders or hides a photo.
        if verdict != .neutral {
            revision &+= 1
            if verdict.isOffTopic {
                offTopicRevision &+= 1
            }
        }
    }

    nonisolated static func defaultVisionClassify(_ cgImage: CGImage) async -> [(String, Float)] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        guard let results = request.results else { return [] }
        return results
            .filter { $0.confidence >= 0.15 }
            .prefix(20)
            .map { ($0.identifier, $0.confidence) }
    }
}
#endif
