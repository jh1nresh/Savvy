import Combine
import CoreLocation
import CryptoKit
import Foundation

/// Loads canonical unbiased social consensus ("別人怎麼說") + Inbound China survival kits.
///
/// Strategy:
/// 1. Hydrates off-MainActor from bundled `CanonicalSocialPackSnapshot.json` (or synchronously
///    when requested in tests) so launch stays responsive and Saved/Map work offline.
/// 2. Optionally refreshes from the backend public consensus API (`GET /public/v0/places`)
///    and live on-demand review endpoint (`POST /public/v0/places/:id/reviews/refresh`).
/// 3. Strictly excludes any `quarantine` or ad-flagged (`anti_shill_flags` non-empty) links.
/// 4. Maintains a pre-ranked discovery index + 0.05° spatial grid for sub-millisecond viewport queries.
@MainActor
final class CanonicalSocialConsensusStore: ObservableObject {
    static let shared = CanonicalSocialConsensusStore()

    @Published private(set) var places: [CanonicalPlaceRecord] = []
    /// Monotonic revision bumped on every mutation to `places` / `index` so downstream caches
    /// (such as `SavvyStarterBundleService`'s city index) invalidate in O(1) on any in-place update.
    private(set) var revision: UInt64 = 0
    @Published private(set) var isRefreshing = false
    @Published private(set) var refreshingPlaceIDs: Set<String> = []
    @Published private(set) var lastUpdatedVersion: String?
    @Published private(set) var submittedFeedbackKeys: Set<String> = []

    private let feedbackDefaults: UserDefaults
    private static let feedbackStorageKey = "savvy.consensus.feedback.submitted.v1"

    private var index = ConsensusIndex()
    private let apiBaseURL: String?
    private let session: URLSession
    private var hasAttemptedRemoteRefresh = false
    private var bundledHydrationTask: Task<Void, Never>?
    private var inFlightRefreshes: [String: Task<PlaceReviewRefreshStatus, Never>] = [:]
    private var inFlightFeedbackKeys: Set<String> = []

    /// Configurable backend endpoint paths (aligned 100% with `ios/backend/src/canonicalSocialPlaces.ts`).
    static let defaultPublicPlacesPath = "/public/v0/places"
    static let defaultPublicPlaceMatchPath = "/public/v0/places/match"
    /// Bundled reviewed snapshot size ceiling (supports 73-city global reviewed pack up to 64 MB minified).
    static let maxBundledSnapshotBytes = 64_000_000
    /// Above this cell count, `discoveryPlaces` scans the pre-ranked list with early exit at `limit`.
    private static let maxSpatialGridQueryCells = 600

    init(
        bundle: Bundle = .main,
        apiBaseURL: String? = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
        session: URLSession = .shared,
        feedbackDefaults: UserDefaults = .standard,
        loadBundledSynchronously: Bool = false
    ) {
        self.apiBaseURL = apiBaseURL
        self.session = session
        self.feedbackDefaults = feedbackDefaults
        self.submittedFeedbackKeys = Set(feedbackDefaults.stringArray(forKey: Self.feedbackStorageKey) ?? [])
        if loadBundledSynchronously {
            loadBundledSnapshot(from: bundle)
        } else {
            startBundledSnapshotHydration(from: bundle)
        }
    }

    // MARK: - Loading

    func loadBundledSnapshot(from bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "CanonicalSocialPackSnapshot", withExtension: "json"),
              let built = ConsensusIndex.build(fromURL: url, maxBytes: Self.maxBundledSnapshotBytes) else {
            return
        }
        applyBuiltIndex(built.index, version: built.version)
    }

    /// Awaits any in-flight off-MainActor bundled snapshot hydration (no-op if already loaded).
    func waitForBundledSnapshot() async {
        await bundledHydrationTask?.value
    }

    private func startBundledSnapshotHydration(from bundle: Bundle) {
        guard let url = bundle.url(forResource: "CanonicalSocialPackSnapshot", withExtension: "json") else {
            return
        }
        let maxBytes = Self.maxBundledSnapshotBytes
        bundledHydrationTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                ConsensusIndex.build(fromURL: url, maxBytes: maxBytes)
            }.value
            guard let self, let built else { return }
            self.applyBuiltIndex(built.index, version: built.version)
        }
    }

    private func applyBuiltIndex(_ built: ConsensusIndex, version: String?) {
        if index.resolvedBySavvyID.isEmpty {
            index = built
            places = built.places
            revision &+= 1
            lastUpdatedVersion = version ?? lastUpdatedVersion
        } else {
            let allLinks = built.linksByPlaceID.values.flatMap { $0 }
            ingest(places: built.places, links: allLinks, version: version, overwrite: false)
        }
    }

    func refreshFromBackendIfNeeded(city: String? = nil, creator: String? = nil) async {
        guard !hasAttemptedRemoteRefresh || city != nil || creator != nil else { return }
        hasAttemptedRemoteRefresh = true
        await refreshFromBackend(city: city, creator: creator, pageSize: 250, maxPages: 4)
    }

    func refreshFromBackend(
        city: String? = nil,
        creator: String? = nil,
        bbox: (minLat: Double, minLng: Double, maxLat: Double, maxLng: Double)? = nil,
        pageSize: Int = 250,
        maxPages: Int = 20
    ) async {
        guard let baseComponents = endpointComponents(percentEncodedSuffix: Self.defaultPublicPlacesPath) else {
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        let boundedLimit = max(1, min(pageSize, 500))
        let boundedPages = max(1, min(maxPages, 40))
        var offset = 0

        for _ in 0..<boundedPages {
            var components = baseComponents
            var queryItems: [URLQueryItem] = [
                URLQueryItem(name: "limit", value: String(boundedLimit)),
                URLQueryItem(name: "offset", value: String(offset))
            ]
            if let city, !city.isEmpty {
                queryItems.append(URLQueryItem(name: "city", value: city.lowercased()))
            }
            if let creator, !creator.isEmpty {
                queryItems.append(URLQueryItem(name: "creator", value: creator))
            }
            if let bbox,
               bbox.minLat.isFinite, bbox.minLng.isFinite, bbox.maxLat.isFinite, bbox.maxLng.isFinite {
                queryItems.append(URLQueryItem(
                    name: "bbox",
                    value: "\(bbox.minLat),\(bbox.minLng),\(bbox.maxLat),\(bbox.maxLng)"
                ))
            }
            components.queryItems = queryItems
            guard let url = components.url else { break }

            do {
                let (data, response) = try await session.data(for: Self.jsonRequest(url: url, timeout: 8))
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      data.count <= 8_000_000 else {
                    break
                }
                if let envelope = try? JSONDecoder().decode(CanonicalPlacesListEnvelope.self, from: data) {
                    let combinedLinks = (envelope.socialLinks ?? []) + envelope.places.flatMap { $0.socialLinks ?? [] }
                    let hasTopLevelLinks = envelope.socialLinks != nil
                    ingest(
                        places: envelope.places,
                        links: combinedLinks,
                        version: envelope.packVersion ?? envelope.places.first?.packVersion,
                        overwrite: hasTopLevelLinks,
                        authoritativeLinks: hasTopLevelLinks
                    )
                    if envelope.hasMore == true, let next = envelope.nextOffset, next > offset {
                        offset = next
                        continue
                    }
                    break
                } else if let pack = try? JSONDecoder().decode(CanonicalSocialPack.self, from: data) {
                    ingest(
                        places: pack.places,
                        links: pack.socialLinks,
                        version: pack.packVersion,
                        overwrite: true,
                        authoritativeLinks: true
                    )
                    break
                } else {
                    break
                }
            } catch {
                break
            }
        }
    }

    /// Viewport-scoped refresh for scalable 2D MapKit browsing as global place count grows.
    func refreshViewport(minLat: Double, minLng: Double, maxLat: Double, maxLng: Double) async {
        await refreshFromBackend(
            bbox: (minLat: minLat, minLng: minLng, maxLat: maxLat, maxLng: maxLng),
            pageSize: 250,
            maxPages: 4
        )
    }

    /// Triggers an on-demand 2025-2026 review crawl + consensus distillation on Railway
    /// (`POST /public/v0/places/:savvy_place_id/reviews/refresh`) and merges the returned place on `@MainActor`.
    /// Concurrent calls for the same `savvyPlaceID` coalesce onto the single in-flight request.
    func refreshPlaceReviews(savvyPlaceID: String) async -> PlaceReviewRefreshStatus {
        let trimmedID = savvyPlaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, trimmedID != ".", trimmedID != ".." else {
            return .failed(message: "Missing place ID")
        }
        if let existingTask = inFlightRefreshes[trimmedID] {
            return await existingTask.value
        }
        guard let url = endpointComponents(
            percentEncodedSuffix: "/public/v0/places/\(Self.encodePathSegment(trimmedID))/reviews/refresh"
        )?.url else {
            return .failed(message: "Backend URL unavailable")
        }

        refreshingPlaceIDs.insert(trimmedID)
        let task = Task<PlaceReviewRefreshStatus, Never> { @MainActor [weak self] in
            guard let self else { return .failed(message: "Store deallocated") }
            defer {
                self.refreshingPlaceIDs.remove(trimmedID)
                self.inFlightRefreshes.removeValue(forKey: trimmedID)
            }
            return await self.performRefreshPlaceReviews(savvyPlaceID: trimmedID, url: url)
        }
        inFlightRefreshes[trimmedID] = task
        return await task.value
    }

    private func performRefreshPlaceReviews(savvyPlaceID: String, url: URL) async -> PlaceReviewRefreshStatus {
        let request = Self.jsonRequest(url: url, method: "POST", timeout: 30, body: Data("{}".utf8))
        let previousRecord = index.resolvedBySavvyID[savvyPlaceID]?.place
        let hadEnglishBefore = previousRecord?.unbiasedConsensus.hasEnglishConsensus ?? false
        let previousSourceCount = previousRecord?.unbiasedConsensus.sourceCount ?? 0

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(message: "Invalid server response")
            }
            if http.statusCode == 429 { return .rateLimited }
            guard (200..<300).contains(http.statusCode) else {
                let serverReason = (try? JSONDecoder().decode(PlaceReviewRefreshEnvelope.self, from: data))?.reason
                return .failed(message: serverReason ?? "HTTP \(http.statusCode)")
            }
            guard data.count <= 4_000_000,
                  let envelope = try? JSONDecoder().decode(PlaceReviewRefreshEnvelope.self, from: data) else {
                return .failed(message: "Unable to parse refresh response")
            }

            if let refreshedPlace = envelope.place {
                let combinedLinks = (envelope.socialLinks ?? []) + (refreshedPlace.socialLinks ?? [])
                ingest(
                    places: [refreshedPlace],
                    links: combinedLinks,
                    version: envelope.packVersion ?? refreshedPlace.packVersion,
                    overwrite: true,
                    authoritativeLinks: true
                )
            }

            let reason = envelope.reason?.lowercased() ?? ""
            if envelope.cached == true || reason.contains("cache") || reason.contains("cooldown") || reason.contains("24h") {
                return .cached24h
            }
            if reason.contains("rate") || reason.contains("429") { return .rateLimited }
            let added = envelope.addedLinks.map { max(0, $0) }
                ?? max(0, (envelope.place?.unbiasedConsensus.sourceCount ?? previousSourceCount) - previousSourceCount)
            if added > 0 { return .updated(addedLinks: added) }
            if envelope.refreshed == true && !hadEnglishBefore && (envelope.place?.unbiasedConsensus.hasEnglishConsensus == true) {
                return .updated(addedLinks: 0)
            }
            return .noneFound
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// Returns top-ranked discovery places inside a map viewport, ordered by review richness.
    /// Uses a 0.05° spatial grid with unboxed coordinate arrays for zoomed-in viewports and
    /// early-exit scan on the pre-ranked list for wide/antimeridian viewports. Thread-safe via `@MainActor`.
    func discoveryPlaces(
        in bbox: (minLat: Double, minLng: Double, maxLat: Double, maxLng: Double),
        limit: Int = 60,
        reviewedOnly: Bool = false
    ) -> [ResolvedPlaceConsensus] {
        index.discoveryPlaces(
            in: bbox,
            limit: limit,
            reviewedOnly: reviewedOnly,
            maxGridCells: Self.maxSpatialGridQueryCells
        )
    }

    /// Ingests places and strictly filters out quarantined / ad-flagged social links.
    /// When `overwrite` and `authoritativeLinks` are both `true`, any previously cached links
    /// for the incoming places that are absent from the refreshed payload (e.g. quarantined or
    /// removed by the backend) are evicted instead of remaining stale in memory.
    func ingest(
        places incomingPlaces: [CanonicalPlaceRecord],
        links incomingLinks: [PlaceSocialSource],
        version: String?,
        overwrite: Bool = false,
        authoritativeLinks: Bool = false
    ) {
        guard !incomingPlaces.isEmpty else { return }
        index.ingest(
            places: incomingPlaces,
            links: incomingLinks,
            overwrite: overwrite,
            authoritativeLinks: authoritativeLinks
        )
        places = index.places
        revision &+= 1
        lastUpdatedVersion = version ?? lastUpdatedVersion
    }

    // MARK: - Matching APIs (Saved + Map)

    func resolve(for place: Place) -> ResolvedPlaceConsensus? {
        if let direct = resolveByDirectID(place.id.uuidString) { return direct }
        return matchPlace(
            name: place.name,
            address: place.address,
            latitude: place.hasValidCoordinate ? place.latitude : nil,
            longitude: place.hasValidCoordinate ? place.longitude : nil,
            googlePlaceId: place.googlePlaceId,
            provider: place.locationProvider?.rawValue,
            providerPlaceId: place.providerPlaceId
        ).flatMap { index.resolvedBySavvyID[$0.savvyPlaceId] }
    }

    /// On-demand fallback query to `GET /public/v0/places/match` when a place isn't in local cache yet.
    func fetchMatchIfNeeded(for place: Place) async {
        if resolve(for: place) != nil { return }
        await fetchRemoteMatch(
            googlePlaceId: place.googlePlaceId,
            amapId: place.locationProvider == .amap ? place.providerPlaceId : nil,
            appleMuid: place.locationProvider == .appleMaps ? place.providerPlaceId : nil,
            name: place.name
        )
    }

    private func fetchRemoteMatch(
        googlePlaceId: String?,
        amapId: String?,
        appleMuid: String?,
        name: String
    ) async {
        guard var components = endpointComponents(percentEncodedSuffix: Self.defaultPublicPlaceMatchPath) else {
            return
        }
        var queryItems: [URLQueryItem] = []
        if let gid = Self.cleanedID(googlePlaceId) { queryItems.append(URLQueryItem(name: "google_place_id", value: gid)) }
        if let aid = Self.cleanedID(amapId) { queryItems.append(URLQueryItem(name: "amap_id", value: aid)) }
        if let muid = Self.cleanedID(appleMuid) { queryItems.append(URLQueryItem(name: "apple_muid", value: muid)) }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { queryItems.append(URLQueryItem(name: "name", value: trimmedName)) }
        guard !queryItems.isEmpty else { return }
        components.queryItems = queryItems
        guard let url = components.url else { return }

        do {
            let (data, response) = try await session.data(for: Self.jsonRequest(url: url, timeout: 6))
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= 2_000_000,
                  let detail = try? JSONDecoder().decode(CanonicalPlaceDetailEnvelope.self, from: data) else {
                return
            }
            let combinedLinks = (detail.socialLinks ?? []) + (detail.place.socialLinks ?? [])
            ingest(
                places: [detail.place],
                links: combinedLinks,
                version: detail.packVersion ?? detail.place.packVersion,
                overwrite: true,
                authoritativeLinks: true
            )
        } catch {}
    }

    func resolve(name: String, address: String? = nil, latitude: Double? = nil, longitude: Double? = nil, googlePlaceId: String? = nil) -> ResolvedPlaceConsensus? {
        matchPlace(
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: googlePlaceId
        ).flatMap { index.resolvedBySavvyID[$0.savvyPlaceId] }
    }

    /// Return every exact index hit. A confirmation must not break a branch tie by popularity.
    func screenshotMatches(named name: String) -> [CanonicalPlaceRecord] {
        index.placesByNormalizedName[Self.normalizedMatchKey(name)] ?? []
    }

    func resolvedPlace(bySavvyID savvyPlaceId: String) -> ResolvedPlaceConsensus? {
        index.resolvedBySavvyID[savvyPlaceId]
    }

    func allResolved(city: String? = nil, creatorHandle: String? = nil) -> [ResolvedPlaceConsensus] {
        let normalizedCity = city?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedCreator = creatorHandle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let creatorSlug = normalizedCreator?.replacingOccurrences(of: "@", with: "")
        return places.compactMap { record in
            if let normalizedCity, !normalizedCity.isEmpty, record.city.lowercased() != normalizedCity {
                return nil
            }
            guard let resolved = index.resolvedBySavvyID[record.savvyPlaceId] else { return nil }
            if let normalizedCreator, !normalizedCreator.isEmpty {
                let hasCreator = resolved.verifiedSources.contains {
                    $0.creatorHandle.lowercased() == normalizedCreator
                        || $0.creatorId?.lowercased() == creatorSlug
                }
                if !hasCreator { return nil }
            }
            return resolved
        }
    }

    // MARK: - Internal Matching & URL Helpers

    private func resolveByDirectID(_ rawID: String) -> ResolvedPlaceConsensus? {
        if let hit = index.resolvedBySavvyID[rawID] { return hit }
        if let hit = index.placesByStableSavedID[rawID] ?? index.placesByStableSavedID[rawID.uppercased()] {
            return index.resolvedBySavvyID[hit.savvyPlaceId]
        }
        return nil
    }

    private func matchPlace(
        name: String,
        address: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        googlePlaceId: String? = nil,
        provider: String? = nil,
        providerPlaceId: String? = nil
    ) -> CanonicalPlaceRecord? {
        // 1. Exact external reference match
        if let gid = Self.cleanedID(googlePlaceId), let hit = index.placesByGoogleID[gid] { return hit }
        if let pid = Self.cleanedID(providerPlaceId) {
            if provider == "amap", let hit = index.placesByAmapID[pid] { return hit }
            if provider == "apple_maps", let hit = index.placesByAppleMUID[pid] { return hit }
            if let hit = index.resolvedBySavvyID[pid]?.place ?? index.placesByGoogleID[pid] ?? index.placesByAmapID[pid] {
                return hit
            }
        }

        let targetNameKey = Self.normalizedMatchKey(name)
        guard !targetNameKey.isEmpty else { return nil }

        // 2. Exact normalized name match (disambiguated by coordinate distance, branch qualifier, or address)
        if let exactCandidates = index.placesByNormalizedName[targetNameKey],
           let best = bestCandidate(exactCandidates, queryName: name, latitude: latitude, longitude: longitude, address: address) {
            return best
        }

        // 3. Substring name match only when corroborated by close proximity (<= 450m / 1800m).
        // Scans only the 3×3 neighborhood of 0.05° cells (~±5.5 km) using unboxed coordsByRank.
        if let lat = latitude, let lng = longitude, CanonicalCoordinate(lat: lat, lng: lng).isValid {
            let centerLatC = SpatialGridCell.latBucket(lat)
            let centerLngC = SpatialGridCell.lngBucket(lng)
            var nearby: [CanonicalPlaceRecord] = []
            for dLat: Int32 in -1...1 {
                for dLng: Int32 in -1...1 {
                    let cell = SpatialGridCell(latBucket: centerLatC &+ dLat, lngBucket: centerLngC &+ dLng)
                    guard let bucket = index.spatialGrid[cell] else { continue }
                    for idx in bucket {
                        let c = index.coordsByRank[idx]
                        let dist = Self.metersDistance(lat1: lat, lng1: lng, lat2: c.lat, lng2: c.lng)
                        guard dist <= 1800 else { continue }
                        let record = index.rankedResolved[idx].place
                        let threshold: Double = (record.coordPrecision == "station_anchor" || record.coordPrecision == "city_centroid") ? 1800 : 450
                        guard dist <= threshold else { continue }
                        let recordKeys = index.normalizedKeysByPlaceID[record.savvyPlaceId] ?? {
                            var localMemo: [String: String] = [:]
                            return Self.extractNormalizedKeys(for: record, memo: &localMemo)
                        }()
                        if recordKeys.contains(where: { $0.count >= 2 && (targetNameKey.contains($0) || $0.contains(targetNameKey)) }) {
                            nearby.append(record)
                        }
                    }
                }
            }
            if let best = bestCandidate(nearby, queryName: name, latitude: lat, longitude: lng, address: address) {
                return best
            }
        }

        return nil
    }

    private func bestCandidate(
        _ candidates: [CanonicalPlaceRecord],
        queryName: String,
        latitude: Double?,
        longitude: Double?,
        address: String?
    ) -> CanonicalPlaceRecord? {
        guard !candidates.isEmpty else { return nil }
        let validCoord: (lat: Double, lng: Double)? = {
            guard let lat = latitude, let lng = longitude, CanonicalCoordinate(lat: lat, lng: lng).isValid else { return nil }
            return (lat, lng)
        }()
        let queryBranch = Self.extractExplicitBranchQualifier(from: queryName)
        let compatible: [(place: CanonicalPlaceRecord, dist: Double?)] = candidates.compactMap { cand in
            let dist = validCoord.map {
                Self.metersDistance(lat1: $0.lat, lng1: $0.lng, lat2: cand.canonicalWgs84.lat, lng2: cand.canonicalWgs84.lng)
            }
            guard Self.isBranchQualifierCompatible(queryBranch: queryBranch, candidate: cand, distanceMeters: dist) else { return nil }
            return (cand, dist)
        }
        guard !compatible.isEmpty else { return nil }

        if validCoord != nil {
            var best: CanonicalPlaceRecord?
            var bestDist = Double.infinity
            for (cand, dist) in compatible {
                guard let d = dist else { continue }
                let maxMeters: Double = (cand.coordPrecision == "station_anchor" || cand.coordPrecision == "city_centroid") ? 15_000 : 3_000
                if d <= maxMeters && d < bestDist {
                    bestDist = d
                    best = cand
                }
            }
            return best
        }

        // Without coordinates, return a unique candidate or unique branch qualifier match,
        // or a single corroborating address match — never break a multi-branch tie arbitrarily via `.first`.
        if candidates.count == 1 || (queryBranch != nil && compatible.count == 1) {
            return compatible[0].place
        }
        if let address, !address.isEmpty {
            let addrKey = Self.normalizedMatchKey(address)
            if !addrKey.isEmpty {
                let addrMatches = compatible.map(\.place).filter {
                    let candAddr = Self.normalizedMatchKey($0.address ?? $0.district ?? "")
                    return !candAddr.isEmpty && (addrKey.contains(candAddr) || candAddr.contains(addrKey))
                }
                if addrMatches.count == 1 { return addrMatches[0] }
            }
        }
        return nil
    }

    private func endpointComponents(percentEncodedSuffix suffix: String) -> URLComponents? {
        guard let rawBase = apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBase.isEmpty,
              var components = URLComponents(string: rawBase) else {
            return nil
        }
        let encodedBase = components.percentEncodedPath.hasSuffix("/")
            ? String(components.percentEncodedPath.dropLast())
            : components.percentEncodedPath
        components.percentEncodedPath = encodedBase + suffix
        return components
    }

    nonisolated private static func jsonRequest(
        url: URL,
        method: String = "GET",
        timeout: TimeInterval,
        body: Data? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    nonisolated private static func encodePathSegment(_ segment: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    nonisolated fileprivate static func cleanedID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    nonisolated fileprivate static func extractNormalizedKeys(
        for place: CanonicalPlaceRecord,
        memo: inout [String: String]
    ) -> [String] {
        var keys: [String] = []
        var seenRaw = Set<String>()
        var seenKeys = Set<String>()
        func add(_ raw: String?) {
            guard let raw, !raw.isEmpty, seenRaw.insert(raw).inserted else { return }
            let key: String
            if let cached = memo[raw] {
                key = cached
            } else {
                let computed = normalizedMatchKey(raw)
                memo[raw] = computed
                key = computed
            }
            if !key.isEmpty && seenKeys.insert(key).inserted { keys.append(key) }
        }
        add(place.canonicalName)
        add(place.localizedNames?.zhHant)
        add(place.localizedNames?.zhHans)
        add(place.localizedNames?.en)
        for alias in place.aliases ?? [] { add(alias) }
        return keys
    }

    /// Deterministic saved-place UUID string derived from SHA-256 of `"savvy:\(savvyPlaceId)"`.
    nonisolated static func stableSavedPlaceID(for savvyPlaceId: String) -> String {
        let digest = SHA256.hash(data: Data("savvy:\(savvyPlaceId)".utf8))
        let hex: [UInt8] = [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 65, 66, 67, 68, 69, 70] // 0-9A-F
        var out: [UInt8] = []
        out.reserveCapacity(36)
        var i = 0
        for byte in digest {
            if i == 4 || i == 6 || i == 8 || i == 10 { out.append(45) } // '-'
            out.append(hex[Int(byte >> 4)])
            out.append(hex[Int(byte & 0x0F)])
            i += 1
            if i == 16 { break }
        }
        return String(decoding: out, as: UTF8.self)
    }

    nonisolated static func stableSavedUUID(for savvyPlaceId: String) -> UUID {
        UUID(uuidString: stableSavedPlaceID(for: savvyPlaceId)) ?? UUID()
    }

    nonisolated static func normalizedMatchKey(_ raw: String) -> String {
        let utf8 = raw.utf8
        // Zero-bridge UTF-8 fast path for pure ASCII (US/AU names & English localized names).
        if utf8.allSatisfy({ $0 < 0x80 }) {
            let strippedASCII = normalizeASCII(utf8, stripParens: true)
            return strippedASCII.isEmpty ? normalizeASCII(utf8, stripParens: false) : strippedASCII
        }

        let strippedCandidate = stripParentheticals(raw)
        let stripped = strippedCandidate.unicodeScalars.contains(where: isAlphanumericScalar) ? strippedCandidate : raw
        var hasCJK = false
        var hasLatinExtended = false
        var needsFold = false
        for s in stripped.unicodeScalars {
            let v = s.value
            if !hasCJK && isCJKScalar(v) { hasCJK = true }
            if !hasLatinExtended && ((0x00C0...0x036F).contains(v) || (0x1E00...0x1EFF).contains(v)) { hasLatinExtended = true }
            if !needsFold && ((0x41...0x5A).contains(v) || (v >= 0x80 && !(0x4E00...0x9FFF).contains(v) && !(0x3400...0x4DBF).contains(v))) {
                needsFold = true
            }
        }

        let traditional = hasCJK
            ? (stripped.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? stripped)
            : stripped

        // Strip Latin combining diacritical marks (0x0300...0x036F) only when Latin-extended scalars exist,
        // preserving Japanese dakuten (0x3099/0x309A), Kana, and Korean Hangul intact.
        let diacriticFolded: String
        if hasLatinExtended {
            let nfd = traditional.decomposedStringWithCanonicalMapping
            diacriticFolded = String(String.UnicodeScalarView(
                nfd.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) }
            ))
        } else {
            diacriticFolded = traditional
        }

        // NFKC -> NFC ensures half-width Katakana (ﾊﾟﾝｹｰｷ) and NFD Korean Hangul/JP Dakuten unify to canonical NFC.
        let folded = needsFold
            ? diacriticFolded.precomposedStringWithCompatibilityMapping.precomposedStringWithCanonicalMapping.lowercased()
            : diacriticFolded

        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(folded.unicodeScalars.count)
        for s in folded.unicodeScalars {
            switch s.value {
            case 0x81FA: scalars.append(Unicode.Scalar(0x53F0)!) // 臺 -> 台
            case 0x9EB5, 0x9EBA: scalars.append(Unicode.Scalar(0x9762)!) // 麵, 麺 -> 面
            case 0x0111: scalars.append("d") // đ -> d (Vietnamese)
            case 0x00DF: scalars.append("s"); scalars.append("s") // ß -> ss
            case 0x0153: scalars.append("o"); scalars.append("e") // œ -> oe
            case 0x00E6: scalars.append("a"); scalars.append("e") // æ -> ae
            case 0x00F8: scalars.append("o") // ø -> o
            case 0x0142: scalars.append("l") // ł -> l
            default:
                if isAlphanumericScalar(s) { scalars.append(s) }
            }
        }
        return String(scalars)
    }

    @inline(__always)
    nonisolated private static func isAlphanumericScalar(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        if v < 0x80 {
            return (v >= 0x30 && v <= 0x39) || (v >= 0x61 && v <= 0x7A) || (v >= 0x41 && v <= 0x5A)
        }
        if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xAC00...0xD7A3).contains(v) {
            return true
        }
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    nonisolated private static func normalizeASCII(_ utf8: String.UTF8View, stripParens: Bool) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(utf8.count)
        var openCheckpoints: [Int] = []
        for b in utf8 {
            if stripParens && b == 0x28 { // '('
                openCheckpoints.append(out.count)
            } else if stripParens && b == 0x29 { // ')'
                if let start = openCheckpoints.popLast() {
                    out.removeSubrange(start..<out.count)
                }
            } else if b >= 0x41 && b <= 0x5A { // A-Z -> a-z
                out.append(b | 0x20)
            } else if (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) {
                out.append(b)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    nonisolated private static let editorialNonBranchDescriptors: Set<String> = [
        "老店", "百年老店", "老字號名店", "老字号名店", "名店", "網紅店", "网红店",
        "人氣店", "人气店", "必吃店", "寶藏店", "宝藏店", "排隊店", "排队店", "探店", "好店", "新店",
    ]

    nonisolated private static let cjkBranchSuffixes: [String] = [
        "旗艦店", "旗舰店", "概念店", "形象店", "直營店", "直营店",
        "專賣店", "专卖店", "體驗店", "体验店", "總店", "总店",
        "分店", "門市", "门市", "專櫃", "专柜", "店",
    ]

    nonisolated private static let latinBranchSuffixes: [String] = [
        " flagship store", " flagship", " branch", " store", " location", " outlet",
    ]

    /// Extracts a normalized geographic/store branch token from explicit parentheticals like
    /// `（寶慶路店）` -> `"寶慶路"`, `（廣東路總店）` -> `"廣東路"`, or `(Shibuya Branch)` -> `"shibuya"`,
    /// ignoring editorial descriptors like `（百年老店）` or `(2F)`.
    nonisolated static func extractExplicitBranchQualifier(from raw: String) -> String? {
        guard raw.contains("(") || raw.contains("（") else { return nil }
        var groups: [String] = []
        var stack: [Int] = []
        let chars = Array(raw)
        for i in chars.indices {
            let ch = chars[i]
            if ch == "(" || ch == "（" {
                stack.append(i + 1)
            } else if ch == ")" || ch == "）", let start = stack.popLast(), stack.isEmpty, start < i {
                groups.append(String(chars[start..<i]))
            }
        }
        for group in groups.reversed() {
            let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !editorialNonBranchDescriptors.contains(trimmed) else { continue }
            for suffix in cjkBranchSuffixes where trimmed.hasSuffix(suffix) {
                let stem = String(trimmed.dropLast(suffix.count))
                let key = normalizedMatchKey(stem)
                if key.count >= 2 { return key }
            }
            let lower = trimmed.lowercased()
            for suffix in latinBranchSuffixes where lower.hasSuffix(suffix) {
                let stem = String(lower.dropLast(suffix.count))
                let key = normalizedMatchKey(stem)
                if key.count >= 3 { return key }
            }
        }
        return nil
    }

    nonisolated private static func isBranchQualifierCompatible(
        queryBranch: String?,
        candidate: CanonicalPlaceRecord,
        distanceMeters: Double?
    ) -> Bool {
        guard let queryBranch, !queryBranch.isEmpty else { return true }
        if let distanceMeters, distanceMeters <= 120 { return true }

        let names = ([
            candidate.canonicalName,
            candidate.localizedNames?.zhHant,
            candidate.localizedNames?.zhHans,
            candidate.localizedNames?.en,
        ] + (candidate.aliases ?? []).map(Optional.some)).compactMap { $0 }

        var candBranches: [String] = []
        for src in names {
            if let b = extractExplicitBranchQualifier(from: src), !candBranches.contains(b) {
                candBranches.append(b)
            }
        }
        if !candBranches.isEmpty {
            return candBranches.contains { $0.contains(queryBranch) || queryBranch.contains($0) }
        }

        if let distanceMeters, distanceMeters <= 250 { return true }
        let fields = [candidate.address, candidate.district, candidate.city].compactMap { $0 } + names
        return fields.contains { field in
            !field.isEmpty && normalizedMatchKey(field).contains(queryBranch)
        }
    }

    /// Strips nested balanced parentheticals (`(...)` and `（...）`), preserving text after any unclosed opener.
    nonisolated private static func stripParentheticals(_ raw: String) -> String {
        guard raw.contains("(") || raw.contains("（") else { return raw }
        var out: [Character] = []
        out.reserveCapacity(raw.count)
        var openCheckpoints: [Int] = []
        for ch in raw {
            if ch == "(" || ch == "（" {
                openCheckpoints.append(out.count)
            } else if ch == ")" || ch == "）" {
                if let start = openCheckpoints.popLast() {
                    out.removeSubrange(start..<out.count)
                }
            } else {
                out.append(ch)
            }
        }
        return String(out)
    }

    nonisolated private static func isCJKScalar(_ v: UInt32) -> Bool {
        (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0x20000...0x2FA1F).contains(v)
    }

    /// Allocation-free Haversine distance in meters (avoids Objective-C `CLLocation` allocations on hot paths).
    nonisolated static func metersDistance(lat1: Double, lng1: Double, lat2: Double, lng2: Double) -> Double {
        let degToRad = Double.pi / 180.0
        let dLat = (lat2 - lat1) * degToRad
        let dLng = (lng2 - lng1) * degToRad
        let sinHalfLat = sin(dLat * 0.5)
        let sinHalfLng = sin(dLng * 0.5)
        let a = sinHalfLat * sinHalfLat
            + cos(lat1 * degToRad) * cos(lat2 * degToRad) * sinHalfLng * sinHalfLng
        return 6_371_000.0 * 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    // MARK: - Anonymized Trust Feedback (Zero PII)

    private static func feedbackKey(savvyPlaceId: String, signal: PlaceTrustFeedbackSignal) -> String {
        "\(savvyPlaceId)|\(signal.rawValue)"
    }

    func hasSubmittedFeedback(savvyPlaceId: String, signal: PlaceTrustFeedbackSignal) -> Bool {
        submittedFeedbackKeys.contains(Self.feedbackKey(savvyPlaceId: savvyPlaceId, signal: signal))
    }

    /// Posts a 1-tap anonymized trust/reality signal to `POST /public/v0/places/:savvy_place_id/feedback`.
    /// When a backend URL is configured, only marks the signal as submitted after remote acceptance so
    /// failed or offline attempts remain retryable. When `apiBaseURL` is `nil` (local/offline-only mode),
    /// records the signal locally immediately.
    @discardableResult
    func submitFeedback(
        savvyPlaceId: String,
        signal: PlaceTrustFeedbackSignal,
        surface: PlaceTrustFeedbackSurface,
        socialLinkId: String? = nil,
        reasonText: String? = nil
    ) async -> Bool {
        let key = Self.feedbackKey(savvyPlaceId: savvyPlaceId, signal: signal)
        guard !submittedFeedbackKeys.contains(key) else { return true }
        guard !inFlightFeedbackKeys.contains(key) else { return false }

        let trimmedID = savvyPlaceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, trimmedID != ".", trimmedID != ".." else { return false }

        guard let url = endpointComponents(
            percentEncodedSuffix: "/public/v0/places/\(Self.encodePathSegment(trimmedID))/feedback"
        )?.url else {
            // Local-only mode (no backend configured): persist locally.
            if apiBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                recordSubmittedFeedback(key)
                return true
            }
            return false
        }

        let trimmedReason = reasonText?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)
        let payload = PlaceTrustFeedbackPayload(
            signalType: signal.rawValue,
            socialLinkId: socialLinkId,
            clientSurface: surface.rawValue,
            reasonText: trimmedReason.flatMap { $0.isEmpty ? nil : String($0) }
        )
        guard let body = try? JSONEncoder().encode(payload) else { return false }

        inFlightFeedbackKeys.insert(key)
        defer { inFlightFeedbackKeys.remove(key) }

        do {
            let (data, response) = try await session.data(for: Self.jsonRequest(url: url, method: "POST", timeout: 6, body: body))
            if let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let decoded = try? JSONDecoder().decode(PlaceTrustFeedbackResponse.self, from: data),
               decoded.ok {
                recordSubmittedFeedback(key)
                return true
            }
        } catch {}
        return false
    }

    private func recordSubmittedFeedback(_ key: String) {
        submittedFeedbackKeys.insert(key)
        feedbackDefaults.set(Array(submittedFeedbackKeys.prefix(500)), forKey: Self.feedbackStorageKey)
    }
}

// MARK: - Spatial Grid & Off-MainActor Snapshot Builder

nonisolated private struct SpatialGridCell: Hashable, Sendable {
    static let cellDegrees: Double = 0.05
    let key: Int64

    static func latBucket(_ lat: Double) -> Int32 {
        Int32(floor(max(-90.0, min(90.0, lat)) / cellDegrees))
    }

    static func lngBucket(_ lng: Double) -> Int32 {
        Int32(floor(max(-180.0, min(180.0, lng)) / cellDegrees))
    }

    init(latBucket: Int32, lngBucket: Int32) {
        self.key = (Int64(latBucket) << 32) | Int64(UInt32(bitPattern: lngBucket))
    }

    init(lat: Double, lng: Double) {
        self.init(latBucket: Self.latBucket(lat), lngBucket: Self.lngBucket(lng))
    }
}

nonisolated private struct ConsensusIndex: Sendable {
    struct RankCoord: Sendable {
        let lat: Double
        let lng: Double
        let isValid: Bool
        let passesReviewedOnly: Bool
    }

    var places: [CanonicalPlaceRecord] = []
    var placesByStableSavedID: [String: CanonicalPlaceRecord] = [:]
    var linksByPlaceID: [String: [PlaceSocialSource]] = [:]
    var resolvedBySavvyID: [String: ResolvedPlaceConsensus] = [:]
    var rankedResolved: [ResolvedPlaceConsensus] = []
    var coordsByRank: [RankCoord] = []
    var spatialGrid: [SpatialGridCell: [Int]] = [:]
    var placesByGoogleID: [String: CanonicalPlaceRecord] = [:]
    var placesByAmapID: [String: CanonicalPlaceRecord] = [:]
    var placesByAppleMUID: [String: CanonicalPlaceRecord] = [:]
    var placesByNormalizedName: [String: [CanonicalPlaceRecord]] = [:]
    var normalizedKeysByPlaceID: [String: [String]] = [:]

    static func build(fromURL url: URL, maxBytes: Int) -> (index: ConsensusIndex, version: String?)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= maxBytes,
              let pack = try? JSONDecoder().decode(CanonicalSocialPack.self, from: data),
              !pack.places.isEmpty else {
            return nil
        }
        var built = ConsensusIndex()
        built.ingest(places: pack.places, links: pack.socialLinks, overwrite: true, authoritativeLinks: true)
        return (built, pack.packVersion)
    }

    mutating func ingest(
        places incomingPlaces: [CanonicalPlaceRecord],
        links incomingLinks: [PlaceSocialSource],
        overwrite: Bool,
        authoritativeLinks: Bool = false
    ) {
        var acceptedPlacesByID: [String: CanonicalPlaceRecord] = [:]
        acceptedPlacesByID.reserveCapacity(incomingPlaces.count)

        for place in incomingPlaces {
            let id = place.savvyPlaceId
            // An embedded `social_links` array (even `[]`) is an authoritative server snapshot for this place.
            let isAuthoritativePlace = overwrite || place.socialLinks != nil
            if let existing = acceptedPlacesByID[id] ?? resolvedBySavvyID[id]?.place {
                if isAuthoritativePlace || Self.shouldReplace(existing: existing, with: place) {
                    acceptedPlacesByID[id] = place
                }
            } else {
                acceptedPlacesByID[id] = place
            }
        }

        // Strict quarantine / anti-shill gate at ingestion boundary.
        var incomingByPlace: [String: [PlaceSocialSource]] = [:]
        var explicitReplacementIDs = Set<String>()
        for place in incomingPlaces where (overwrite && authoritativeLinks) || place.socialLinks != nil {
            explicitReplacementIDs.insert(place.savvyPlaceId)
        }
        for link in incomingLinks {
            if overwrite { explicitReplacementIDs.insert(link.savvyPlaceId) }
            guard link.isVerifiedUnbiased else { continue }
            Self.upsertLink(link, into: &incomingByPlace[link.savvyPlaceId, default: []])
        }
        for place in incomingPlaces {
            for link in place.socialLinks ?? [] where link.isVerifiedUnbiased {
                Self.upsertLink(link, into: &incomingByPlace[link.savvyPlaceId, default: []])
            }
        }

        var linkTouchedIDs = Set<String>()
        for placeID in explicitReplacementIDs {
            linksByPlaceID[placeID] = Self.sortLinks(incomingByPlace[placeID] ?? [])
            linkTouchedIDs.insert(placeID)
        }
        for (placeID, freshLinks) in incomingByPlace where !explicitReplacementIDs.contains(placeID) {
            var bucket = linksByPlaceID[placeID] ?? []
            for link in freshLinks { Self.upsertLink(link, into: &bucket) }
            linksByPlaceID[placeID] = Self.sortLinks(bucket)
            linkTouchedIDs.insert(placeID)
        }

        let isFreshBulkLoad = resolvedBySavvyID.isEmpty
        var normalizationMemo: [String: String] = [:]
        normalizationMemo.reserveCapacity(min(acceptedPlacesByID.count * 3, 16_384))
        for (id, place) in acceptedPlacesByID {
            if !isFreshBulkLoad, let previous = resolvedBySavvyID[id]?.place {
                removeIndexEntries(for: previous)
            }
            insertIndexEntries(for: place, memo: &normalizationMemo)
        }

        let allTouchedIDs = Set(acceptedPlacesByID.keys).union(linkTouchedIDs)
        for placeID in allTouchedIDs {
            if let record = acceptedPlacesByID[placeID] ?? resolvedBySavvyID[placeID]?.place {
                resolvedBySavvyID[placeID] = ResolvedPlaceConsensus(
                    place: record,
                    verifiedSources: linksByPlaceID[placeID] ?? []
                )
            }
        }

        // Fast path for single-place refresh: avoids copying/sorting thousands of records.
        if acceptedPlacesByID.count == 1, let updated = acceptedPlacesByID.values.first, !places.isEmpty {
            if let existingIdx = places.firstIndex(where: { $0.savvyPlaceId == updated.savvyPlaceId }) {
                if places[existingIdx].canonicalName == updated.canonicalName {
                    places[existingIdx] = updated
                } else {
                    places.remove(at: existingIdx)
                    insertSortedPlace(updated)
                }
            } else {
                insertSortedPlace(updated)
            }
        } else if !acceptedPlacesByID.isEmpty {
            let rawPlaces = resolvedBySavvyID.values.map(\.place)
            var order = Array(rawPlaces.indices)
            order.sort {
                rawPlaces[$0].canonicalName.utf8.lexicographicallyPrecedes(rawPlaces[$1].canonicalName.utf8)
            }
            places = order.map { rawPlaces[$0] }
        }

        if allTouchedIDs.count == 1, let singleID = allTouchedIDs.first,
           let updatedResolved = resolvedBySavvyID[singleID], !rankedResolved.isEmpty {
            if let oldIdx = rankedResolved.firstIndex(where: { $0.place.savvyPlaceId == singleID }) {
                rankedResolved.remove(at: oldIdx)
            }
            var lo = 0
            var hi = rankedResolved.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if Self.ranksBefore(rankedResolved[mid], updatedResolved) { lo = mid + 1 } else { hi = mid }
            }
            rankedResolved.insert(updatedResolved, at: lo)
        } else {
            rankedResolved = Self.sortForDiscovery(Array(resolvedBySavvyID.values))
        }

        var coords: [RankCoord] = []
        coords.reserveCapacity(rankedResolved.count)
        var grid: [SpatialGridCell: [Int]] = [:]
        grid.reserveCapacity(min(rankedResolved.count, 2048))
        for (idx, resolved) in rankedResolved.enumerated() {
            let c = resolved.place.canonicalWgs84
            let valid = c.isValid
            coords.append(RankCoord(
                lat: c.lat,
                lng: c.lng,
                isValid: valid,
                passesReviewedOnly: resolved.effectiveSourceCount > 0 || resolved.consensus.hasSubstantiveContent
            ))
            if valid {
                grid[SpatialGridCell(lat: c.lat, lng: c.lng), default: []].append(idx)
            }
        }
        coordsByRank = coords
        spatialGrid = grid
    }

    func discoveryPlaces(
        in bbox: (minLat: Double, minLng: Double, maxLat: Double, maxLng: Double),
        limit: Int,
        reviewedOnly: Bool,
        maxGridCells: Int
    ) -> [ResolvedPlaceConsensus] {
        guard limit > 0,
              !rankedResolved.isEmpty,
              bbox.minLat.isFinite, bbox.maxLat.isFinite,
              bbox.minLng.isFinite, bbox.maxLng.isFinite else {
            return []
        }

        let lowLat = max(-90.0, min(90.0, min(bbox.minLat, bbox.maxLat)))
        let highLat = max(-90.0, min(90.0, max(bbox.minLat, bbox.maxLat)))
        let crossesAntimeridian = bbox.minLng > bbox.maxLng
        let minLng = max(-180.0, min(180.0, bbox.minLng))
        let maxLng = max(-180.0, min(180.0, bbox.maxLng))

        if !crossesAntimeridian {
            let minLatC = SpatialGridCell.latBucket(lowLat)
            let maxLatC = SpatialGridCell.latBucket(highLat)
            let minLngC = SpatialGridCell.lngBucket(minLng)
            let maxLngC = SpatialGridCell.lngBucket(maxLng)
            let latSpan = Int(maxLatC) - Int(minLatC) + 1
            let lngSpan = Int(maxLngC) - Int(minLngC) + 1
            let cellCount = latSpan * lngSpan

            if latSpan > 0 && lngSpan > 0 && cellCount <= maxGridCells {
                var matchedIndices: [Int] = []
                matchedIndices.reserveCapacity(min(limit * 2, 128))
                for latC in minLatC...maxLatC {
                    for lngC in minLngC...maxLngC {
                        guard let bucket = spatialGrid[SpatialGridCell(latBucket: latC, lngBucket: lngC)] else { continue }
                        var cellTaken = 0
                        for idx in bucket {
                            let c = coordsByRank[idx]
                            guard c.lat >= lowLat, c.lat <= highLat, c.lng >= minLng, c.lng <= maxLng else { continue }
                            if reviewedOnly && !c.passesReviewedOnly { continue }
                            matchedIndices.append(idx)
                            cellTaken += 1
                            // Each bucket is sorted by ascending rank index: no cell can contribute > `limit` winners.
                            if cellTaken == limit { break }
                        }
                    }
                }
                if matchedIndices.isEmpty { return [] }
                if cellCount > 1 { matchedIndices.sort() }
                let take = min(limit, matchedIndices.count)
                var results: [ResolvedPlaceConsensus] = []
                results.reserveCapacity(take)
                for i in 0..<take { results.append(rankedResolved[matchedIndices[i]]) }
                return results
            }
        }

        // Wide or antimeridian viewport: scan unboxed `coordsByRank` in exact rank order with early exit at `limit`.
        var results: [ResolvedPlaceConsensus] = []
        results.reserveCapacity(min(limit, rankedResolved.count))
        for idx in coordsByRank.indices {
            let c = coordsByRank[idx]
            guard c.isValid, c.lat >= lowLat, c.lat <= highLat else { continue }
            let inLng = crossesAntimeridian ? (c.lng >= minLng || c.lng <= maxLng) : (c.lng >= minLng && c.lng <= maxLng)
            guard inLng else { continue }
            if reviewedOnly && !c.passesReviewedOnly { continue }
            results.append(rankedResolved[idx])
            if results.count == limit { break }
        }
        return results
    }

    private mutating func insertSortedPlace(_ place: CanonicalPlaceRecord) {
        var lo = 0
        var hi = places.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if places[mid].canonicalName.utf8.lexicographicallyPrecedes(place.canonicalName.utf8) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        places.insert(place, at: lo)
    }

    private mutating func insertIndexEntries(for place: CanonicalPlaceRecord, memo: inout [String: String]) {
        placesByStableSavedID[CanonicalSocialConsensusStore.stableSavedPlaceID(for: place.savvyPlaceId)] = place
        if let gid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.googlePlaceId) {
            placesByGoogleID[gid] = place
        }
        if let aid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.amapId) {
            placesByAmapID[aid] = place
        }
        if let muid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.appleMuid) {
            placesByAppleMUID[muid] = place
        }
        let keys = CanonicalSocialConsensusStore.extractNormalizedKeys(for: place, memo: &memo)
        normalizedKeysByPlaceID[place.savvyPlaceId] = keys
        for key in keys {
            placesByNormalizedName[key, default: []].append(place)
        }
    }

    private mutating func removeIndexEntries(for place: CanonicalPlaceRecord) {
        let stableID = CanonicalSocialConsensusStore.stableSavedPlaceID(for: place.savvyPlaceId)
        if placesByStableSavedID[stableID]?.savvyPlaceId == place.savvyPlaceId {
            placesByStableSavedID.removeValue(forKey: stableID)
        }
        if let gid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.googlePlaceId),
           placesByGoogleID[gid]?.savvyPlaceId == place.savvyPlaceId {
            placesByGoogleID.removeValue(forKey: gid)
        }
        if let aid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.amapId),
           placesByAmapID[aid]?.savvyPlaceId == place.savvyPlaceId {
            placesByAmapID.removeValue(forKey: aid)
        }
        if let muid = CanonicalSocialConsensusStore.cleanedID(place.externalRefs.appleMuid),
           placesByAppleMUID[muid]?.savvyPlaceId == place.savvyPlaceId {
            placesByAppleMUID.removeValue(forKey: muid)
        }
        if let oldKeys = normalizedKeysByPlaceID.removeValue(forKey: place.savvyPlaceId) {
            for key in oldKeys {
                if var list = placesByNormalizedName[key] {
                    list.removeAll { $0.savvyPlaceId == place.savvyPlaceId }
                    placesByNormalizedName[key] = list.isEmpty ? nil : list
                }
            }
        }
    }

    private static func shouldReplace(existing: CanonicalPlaceRecord, with incoming: CanonicalPlaceRecord) -> Bool {
        let oldC = existing.unbiasedConsensus
        let newC = incoming.unbiasedConsensus
        if newC.sourceCount < oldC.sourceCount { return false }
        if oldC.hasEnglishConsensus && !newC.hasEnglishConsensus { return false }
        if newC.sourceCount > oldC.sourceCount { return true }
        if newC.hasEnglishConsensus && !oldC.hasEnglishConsensus { return true }
        if !newC.validMustOrder.isEmpty && oldC.validMustOrder.isEmpty { return true }
        return incoming.updatedAt > existing.updatedAt
    }

    private static func upsertLink(_ link: PlaceSocialSource, into bucket: inout [PlaceSocialSource]) {
        if let idx = bucket.firstIndex(where: { $0.linkId == link.linkId }) {
            bucket[idx] = link
        } else {
            bucket.append(link)
        }
    }

    private static func sortLinks(_ bucket: [PlaceSocialSource]) -> [PlaceSocialSource] {
        bucket.sorted { lhs, rhs in
            let lhsCreator = lhs.trustTier == "verified_creator"
            let rhsCreator = rhs.trustTier == "verified_creator"
            if lhsCreator != rhsCreator { return lhsCreator }
            let lhsWeight = lhs.freshnessWeight ?? 0
            let rhsWeight = rhs.freshnessWeight ?? 0
            if lhsWeight != rhsWeight { return lhsWeight > rhsWeight }
            return lhs.publishedAt > rhs.publishedAt
        }
    }

    private static func ranksBefore(_ lhs: ResolvedPlaceConsensus, _ rhs: ResolvedPlaceConsensus) -> Bool {
        let lhsHasReviews = lhs.effectiveSourceCount > 0
        let rhsHasReviews = rhs.effectiveSourceCount > 0
        if lhsHasReviews != rhsHasReviews { return lhsHasReviews }
        if lhs.effectiveSourceCount != rhs.effectiveSourceCount {
            return lhs.effectiveSourceCount > rhs.effectiveSourceCount
        }
        if lhs.hasEnglishConsensus != rhs.hasEnglishConsensus { return lhs.hasEnglishConsensus }
        if lhs.hasMustOrder != rhs.hasMustOrder { return lhs.hasMustOrder }
        if lhs.effectiveCreatorCount != rhs.effectiveCreatorCount {
            return lhs.effectiveCreatorCount > rhs.effectiveCreatorCount
        }
        let lhsFreshness = lhs.consensus.freshnessScore ?? 0
        let rhsFreshness = rhs.consensus.freshnessScore ?? 0
        if lhsFreshness != rhsFreshness { return lhsFreshness > rhsFreshness }
        return lhs.place.savvyPlaceId.utf8.lexicographicallyPrecedes(rhs.place.savvyPlaceId.utf8)
    }

    private static func sortForDiscovery(_ items: [ResolvedPlaceConsensus]) -> [ResolvedPlaceConsensus] {
        var order = Array(items.indices)
        order.sort { ranksBefore(items[$0], items[$1]) }
        return order.map { items[$0] }
    }
}

// MARK: - Trust Feedback Wire Contract (Zero PII, Zero notes key)

nonisolated enum PlaceTrustFeedbackSignal: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case helpfulConsensus = "helpful_consensus"
    case suspectedAdShill = "suspected_ad_shill"
    case placeClosed = "place_closed"
    case coordWrong = "coord_wrong"
    case foreignCardOk = "foreign_card_ok"
    case foreignCardFailed = "foreign_card_failed"
    case englishMenuOk = "english_menu_ok"

    var id: String { rawValue }

    func chipTitle(chinese: Bool) -> String {
        chipTitle(language: chinese ? .traditionalChinese : .english)
    }

    func chipTitle(language: AppLanguage) -> String {
        switch self {
        case .helpfulConsensus:
            return language.localized(
                english: "👍 Helpful",
                traditionalChinese: "👍 有幫助",
                simplifiedChinese: "👍 有帮助",
                japanese: "👍 参考になった",
                korean: "👍 도움됨"
            )
        case .suspectedAdShill:
            return language.localized(
                english: "⚠️ Suspected ad",
                traditionalChinese: "⚠️ 疑似業配",
                simplifiedChinese: "⚠️ 疑似推广",
                japanese: "⚠️ PR・ステマの疑い",
                korean: "⚠️ 광고 의심"
            )
        case .placeClosed:
            return language.localized(
                english: "❌ Closed",
                traditionalChinese: "❌ 已歇業",
                simplifiedChinese: "❌ 已歇业",
                japanese: "❌ 閉店済み",
                korean: "❌ 폐업함"
            )
        case .coordWrong:
            return language.localized(
                english: "📍 Wrong pin",
                traditionalChinese: "📍 定位有誤",
                simplifiedChinese: "📍 定位有误",
                japanese: "📍 位置が違う",
                korean: "📍 위치 오류"
            )
        case .foreignCardOk:
            return language.localized(
                english: "✅ Foreign card OK",
                traditionalChinese: "✅ 可刷外卡",
                simplifiedChinese: "✅ 可刷外卡",
                japanese: "✅ 海外カード可",
                korean: "✅ 해외 카드 가능"
            )
        case .foreignCardFailed:
            return language.localized(
                english: "⚠️ Foreign card failed",
                traditionalChinese: "⚠️ 刷不了外卡",
                simplifiedChinese: "⚠️ 刷不了外卡",
                japanese: "⚠️ 海外カード不可",
                korean: "⚠️ 해외 카드 불가"
            )
        case .englishMenuOk:
            return language.localized(
                english: "🌐 English menu",
                traditionalChinese: "🌐 有英文菜單",
                simplifiedChinese: "🌐 有英文菜单",
                japanese: "🌐 英語メニューあり",
                korean: "🌐 영어 메뉴 있음"
            )
        }
    }
}

nonisolated enum PlaceTrustFeedbackSurface: String, Codable, Equatable, Sendable {
    case iosMap = "ios_map"
    case iosSaved = "ios_saved"
}

nonisolated struct PlaceTrustFeedbackPayload: Encodable, Equatable, Sendable {
    let signalType: String
    let socialLinkId: String?
    let clientSurface: String
    let reasonText: String?

    enum CodingKeys: String, CodingKey {
        case signalType = "signal_type"
        case socialLinkId = "social_link_id"
        case clientSurface = "client_surface"
        case reasonText = "reason_text"
    }
}

nonisolated struct PlaceTrustFeedbackResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let accepted: Bool
    let deduplicated: Bool
    let feedbackId: String
    let savvyPlaceId: String
    let signalType: String

    enum CodingKeys: String, CodingKey {
        case ok
        case accepted
        case deduplicated
        case feedbackId = "feedback_id"
        case savvyPlaceId = "savvy_place_id"
        case signalType = "signal_type"
    }
}
