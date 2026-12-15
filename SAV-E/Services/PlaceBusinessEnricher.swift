import Foundation
import CoreLocation

/// Actor-isolated in-memory session cache and in-flight request coalescer for
/// Google Places enrichment (both saved places and unsaved Apple Maps POI
/// candidates). Prevents repeat API calls within a session — even when Google
/// returns partial/empty details — and coalesces concurrent `.task` opens into
/// a single outbound Google Places call.
actor PlaceEnrichmentSessionCache {
    static let shared = PlaceEnrichmentSessionCache()

    nonisolated enum Ticket<Value: Sendable>: Sendable {
        case cached(Value)
        case runAsLeader(token: UUID)
    }

    /// Distinguishes distinct live service instances (e.g. test stubs vs production
    /// `GooglePlacesService.shared`) while preventing false hits if ARC recycles a
    /// freed stub's heap address across consecutive calls.
    nonisolated final class ServiceToken: @unchecked Sendable {
        private weak var object: AnyObject?
        private let identifier: ObjectIdentifier?
        let key: String

        init(_ service: GooglePlacesServiceProtocol) {
            let typeKey = String(reflecting: type(of: service))
            if type(of: service) is AnyClass {
                let obj = service as AnyObject
                let id = ObjectIdentifier(obj)
                self.object = obj
                self.identifier = id
                self.key = "\(typeKey)#\(id)"
            } else {
                self.object = nil
                self.identifier = nil
                self.key = typeKey
            }
        }

        func isSameLiveInstance(as other: ServiceToken) -> Bool {
            if let lhsID = identifier, let rhsID = other.identifier {
                guard let lhsObj = object, let rhsObj = other.object else { return false }
                return lhsID == rhsID && lhsObj === rhsObj
            }
            return identifier == nil && other.identifier == nil && key == other.key
        }
    }

    nonisolated struct PlaceKey: Hashable, Sendable {
        let placeID: UUID
        let venueFingerprint: String
        let serviceKey: String
        let includePhotos: Bool
    }

    nonisolated struct CandidateKey: Hashable, Sendable {
        let normalizedKey: String
        let serviceKey: String
        let includePhotos: Bool
    }

    private struct CompletedEntry<Value: Sendable> {
        let attemptedAt: Date
        let serviceToken: ServiceToken
        let value: Value
    }

    private struct InFlightState<Value: Sendable> {
        let token: UUID
        let serviceToken: ServiceToken
        var waiters: [UUID: CheckedContinuation<Ticket<Value>, Never>] = [:]
    }

    private struct Table<Key: Hashable & Sendable, Value: Sendable> {
        let maxEntries: Int
        var completed: [Key: CompletedEntry<Value>] = [:]
        var insertionOrder: [Key] = []
        var inFlight: [Key: InFlightState<Value>] = [:]

        func freshHit(for key: Key, serviceToken: ServiceToken, now: Date) -> Value? {
            guard let entry = completed[key],
                  entry.serviceToken.isSameLiveInstance(as: serviceToken),
                  PlaceBusinessEnricher.isWithinEnrichmentCooldown(entry.attemptedAt, now: now) else {
                return nil
            }
            return entry.value
        }

        func hasMatchingInFlight(for key: Key, serviceToken: ServiceToken) -> Bool {
            guard let state = inFlight[key] else { return false }
            return state.serviceToken.isSameLiveInstance(as: serviceToken)
        }

        mutating func store(key: Key, entry: CompletedEntry<Value>) {
            if completed[key] == nil {
                insertionOrder.append(key)
            }
            completed[key] = entry
            while insertionOrder.count > maxEntries {
                let evicted = insertionOrder.removeFirst()
                completed.removeValue(forKey: evicted)
            }
        }

        mutating func finish(
            key: Key,
            token: UUID,
            serviceToken: ServiceToken,
            attemptedAt: Date,
            value: Value,
            shouldCache: Bool
        ) {
            if shouldCache {
                store(key: key, entry: CompletedEntry(attemptedAt: attemptedAt, serviceToken: serviceToken, value: value))
            }
            guard let state = inFlight[key], state.token == token else { return }
            inFlight.removeValue(forKey: key)
            for continuation in state.waiters.values {
                continuation.resume(returning: .cached(value))
            }
        }

        mutating func reset(emptyValue: Value) {
            completed.removeAll()
            insertionOrder.removeAll()
            let waiters = inFlight.values.flatMap(\.waiters.values)
            inFlight.removeAll()
            for continuation in waiters {
                continuation.resume(returning: .cached(emptyValue))
            }
        }
    }

    private var places: Table<PlaceKey, PlaceBusinessEnricher.Update?>
    private var candidates: Table<CandidateKey, PlaceBusinessEnricher.CandidateEnrichmentPayload?>

    init(maxEntries: Int = 500) {
        let cap = max(16, maxEntries)
        self.places = Table(maxEntries: cap)
        self.candidates = Table(maxEntries: cap)
    }

    func beginPlace(
        key: PlaceKey,
        serviceToken: ServiceToken,
        now: Date,
        bypassCache: Bool
    ) async -> Ticket<PlaceBusinessEnricher.Update?> {
        if !bypassCache, let hit = places.freshHit(for: key, serviceToken: serviceToken, now: now) {
            return .cached(hit)
        }
        if places.hasMatchingInFlight(for: key, serviceToken: serviceToken) {
            return await waitForPlace(key: key, serviceToken: serviceToken, now: now, bypassCache: bypassCache)
        }
        let token = UUID()
        places.inFlight[key] = InFlightState(token: token, serviceToken: serviceToken)
        return .runAsLeader(token: token)
    }

    func finishPlace(
        key: PlaceKey,
        token: UUID,
        serviceToken: ServiceToken,
        attemptedAt: Date,
        value: PlaceBusinessEnricher.Update?,
        shouldCache: Bool
    ) {
        places.finish(
            key: key,
            token: token,
            serviceToken: serviceToken,
            attemptedAt: attemptedAt,
            value: value,
            shouldCache: shouldCache
        )
    }

    func beginCandidate(
        key: CandidateKey,
        serviceToken: ServiceToken,
        now: Date
    ) async -> Ticket<PlaceBusinessEnricher.CandidateEnrichmentPayload?> {
        if let hit = candidates.freshHit(for: key, serviceToken: serviceToken, now: now) {
            return .cached(hit)
        }
        if candidates.hasMatchingInFlight(for: key, serviceToken: serviceToken) {
            return await waitForCandidate(key: key, serviceToken: serviceToken, now: now)
        }
        let token = UUID()
        candidates.inFlight[key] = InFlightState(token: token, serviceToken: serviceToken)
        return .runAsLeader(token: token)
    }

    func finishCandidate(
        key: CandidateKey,
        token: UUID,
        serviceToken: ServiceToken,
        attemptedAt: Date,
        value: PlaceBusinessEnricher.CandidateEnrichmentPayload?,
        shouldCache: Bool
    ) {
        candidates.finish(
            key: key,
            token: token,
            serviceToken: serviceToken,
            attemptedAt: attemptedAt,
            value: value,
            shouldCache: shouldCache
        )
    }

    func reset() {
        places.reset(emptyValue: nil)
        candidates.reset(emptyValue: nil)
    }

    private func waitForPlace(
        key: PlaceKey,
        serviceToken: ServiceToken,
        now: Date,
        bypassCache: Bool
    ) async -> Ticket<PlaceBusinessEnricher.Update?> {
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !bypassCache, let hit = places.freshHit(for: key, serviceToken: serviceToken, now: now) {
                    continuation.resume(returning: .cached(hit))
                    return
                }
                if places.hasMatchingInFlight(for: key, serviceToken: serviceToken) {
                    if Task.isCancelled {
                        continuation.resume(returning: .cached(nil))
                        return
                    }
                    places.inFlight[key]?.waiters[waiterID] = continuation
                } else {
                    let token = UUID()
                    places.inFlight[key] = InFlightState(token: token, serviceToken: serviceToken)
                    continuation.resume(returning: .runAsLeader(token: token))
                }
            }
        } onCancel: {
            Task { await self.cancelPlaceWaiter(key: key, waiterID: waiterID) }
        }
    }

    private func cancelPlaceWaiter(key: PlaceKey, waiterID: UUID) {
        if let continuation = places.inFlight[key]?.waiters.removeValue(forKey: waiterID) {
            continuation.resume(returning: .cached(nil))
        }
    }

    private func waitForCandidate(
        key: CandidateKey,
        serviceToken: ServiceToken,
        now: Date
    ) async -> Ticket<PlaceBusinessEnricher.CandidateEnrichmentPayload?> {
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let hit = candidates.freshHit(for: key, serviceToken: serviceToken, now: now) {
                    continuation.resume(returning: .cached(hit))
                    return
                }
                if candidates.hasMatchingInFlight(for: key, serviceToken: serviceToken) {
                    if Task.isCancelled {
                        continuation.resume(returning: .cached(nil))
                        return
                    }
                    candidates.inFlight[key]?.waiters[waiterID] = continuation
                } else {
                    let token = UUID()
                    candidates.inFlight[key] = InFlightState(token: token, serviceToken: serviceToken)
                    continuation.resume(returning: .runAsLeader(token: token))
                }
            }
        } onCancel: {
            Task { await self.cancelCandidateWaiter(key: key, waiterID: waiterID) }
        }
    }

    private func cancelCandidateWaiter(key: CandidateKey, waiterID: UUID) {
        if let continuation = candidates.inFlight[key]?.waiters.removeValue(forKey: waiterID) {
            continuation.resume(returning: .cached(nil))
        }
    }
}

/// Shared business-details enrichment for the canonical saved-place detail.
/// Resolves Google Places rating / price / hours (and photos ONLY when no
/// zero-cost photo already exists) under a persisted 30-day cooldown plus
/// actor-isolated session caching and request coalescing.
enum PlaceBusinessEnricher {
    nonisolated struct Update: Sendable {
        let photoURLs: [URL]
        let photoRecords: [GooglePlacePhotoRecord]
        let rating: Double?
        let priceRange: String?
        let openingHours: String?
        let weekdayHours: [String]?
        let openingPeriods: [SavePlaceOpeningPeriod]?
        let reservable: Bool?
        let bookingUrl: String?
        let bookingProvider: String?
        let hoursRefreshedAt: Date?
        let resolvedGooglePlaceId: String?
        let replacedProviderMatch: Bool
    }

    nonisolated struct CandidateEnrichmentPayload: Sendable {
        let photoURLs: [String]
        let photoRecords: [GooglePlacePhotoRecord]
        let rating: Double?
        let reviewCount: Int?
        let categoryRawValue: String?
        let address: String
        let priceLevel: Int?
        let openingHours: String?
    }

    /// Minimum interval between automatic Google Places enrichment runs per place.
    nonisolated static let enrichmentCooldown: TimeInterval = 30 * 86_400

    /// Tolerance for slight forward clock skew between devices before treating a
    /// far-future timestamp as corrupted/expired.
    nonisolated static let maxFutureClockSkew: TimeInterval = 86_400

    /// Returns `true` when `timestamp` falls within the active cooldown window
    /// relative to `now` (handling minor forward clock skew safely while not
    /// freezing forever on corrupted far-future timestamps).
    nonisolated static func isWithinEnrichmentCooldown(
        _ timestamp: Date,
        now: Date = Date(),
        cooldown: TimeInterval = enrichmentCooldown
    ) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return age >= -maxFutureClockSkew && age < cooldown
    }

    /// Returns `true` if `raw` points to a paid Google Places photo (direct
    /// Google photo URL, photo reference, or Railway `/v0/places/photo` proxy).
    nonisolated static func isPaidGooglePhotoURLString(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let decoded = GooglePlacesPhotoURL.decodePercentLayers(trimmed)
        if GooglePlacesPhotoURL.looksLikeGooglePlacesPhotoReference(decoded) {
            return true
        }
        guard let url = URL(string: decoded) else { return false }
        if GooglePlacesPhotoURL.isGooglePlacesPhotoURL(url) {
            return true
        }
        let lowerPath = url.path.lowercased()
        return lowerPath == "/v0/places/photo" || lowerPath.hasSuffix("/v0/places/photo")
    }

    /// Returns `true` when `place` has a zero-cost visual that is independent of
    /// `googlePlaceId` (bundled editorial photo, saved social/user `sourceImageUrl`,
    /// or non-Google AMap storefront photo) and must therefore keep Google photo
    /// suppression active even during stale `googlePlaceId` recovery.
    private static func hasProviderIndependentZeroCostPhoto(_ place: Place) -> Bool {
#if SAVVY_MAIN_APP
        if LiveBundledBusinessPhoto.resolve(place) != nil {
            return true
        }
#endif
        if isUsableZeroCostPhotoURLString(place.sourceImageUrl) {
            return true
        }
        if let businessURLs = place.businessPhotoUrls {
            for raw in businessURLs where isUsableZeroCostPhotoURLString(raw) {
                if let host = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(),
                   host == "autonavi.com" || host.hasSuffix(".autonavi.com")
                    || host == "amap.com" || host.hasSuffix(".amap.com") {
                    return true
                }
            }
        }
        return false
    }

    /// Returns `true` when `place` already has at least one `$0` photo
    /// (bundled editorial photo, saved social/user `sourceImageUrl`, or a
    /// non-Google HTTPS/file URL in `businessPhotoUrls`).
    static func hasZeroCostPhoto(_ place: Place) -> Bool {
        if hasProviderIndependentZeroCostPhoto(place) {
            return true
        }
        if let businessURLs = place.businessPhotoUrls,
           businessURLs.contains(where: { isUsableZeroCostPhotoURLString($0) }) {
            return true
        }
        return false
    }

    /// Returns `true` when an unsaved map candidate already carries at least one
    /// `$0` (non-Google) photo URL.
    static func hasZeroCostPhoto(_ candidate: SaveMapCandidate) -> Bool {
        if isUsableZeroCostPhotoURLString(candidate.photoURL) {
            return true
        }
        if let urls = candidate.businessPhotoURLs,
           urls.contains(where: { isUsableZeroCostPhotoURLString($0) }) {
            return true
        }
        return false
    }

    nonisolated private static func isUsableZeroCostPhotoURLString(_ raw: String?) -> Bool {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !isPaidGooglePhotoURLString(trimmed),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" || scheme == "file" else {
            return false
        }
        if scheme == "file" {
            return !url.path.isEmpty
        }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    /// Whether the place is eligible for Google Places enrichment.
    /// Enforces a 30-day cooldown (`enrichedAt`) and never re-calls Google just
    /// because a small shop lacks `priceRange`, `googleRating`, or `< 5` photos.
    static func needsEnrichment(_ place: Place, now: Date = Date()) -> Bool {
        if let enrichedAt = place.enrichedAt,
           isWithinEnrichmentCooldown(enrichedAt, now: now) {
            return false
        }
        let hasExpiredStructuredHours = (place.openingPeriods?.isEmpty == false)
            && needsStructuredHoursRefresh(place, now: now)
        if hasExpiredStructuredHours {
            return true
        }
        let hasUsablePhoto = hasZeroCostPhoto(place) || !place.businessPhotoURLStrings.isEmpty
        let hasOpeningHours = !(place.openingHours?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || (place.openingPeriods?.isEmpty == false)
        return !hasUsablePhoto || !hasOpeningHours
    }

    /// Whether structured opening hours (`openingPeriods`) are missing or older than `maxAge`.
    static func needsStructuredHoursRefresh(
        _ place: Place,
        now: Date = Date(),
        maxAge: TimeInterval = 30 * 86_400
    ) -> Bool {
        guard let periods = place.openingPeriods, !periods.isEmpty else { return true }
        guard let refreshed = place.hoursRefreshedAt else { return true }
        return now.timeIntervalSince(refreshed) >= maxAge
    }

    /// Stable lookup identity fingerprint for a saved place so editing a place's
    /// name, address, coordinates, or `googlePlaceId` never reuses a cached
    /// enrichment result from the previous venue identity.
    static func placeLookupFingerprint(for place: Place) -> String {
        let latBucket = place.latitude.isFinite ? Int((place.latitude * 10_000).rounded()) : 0
        let lonBucket = place.longitude.isFinite ? Int((place.longitude * 10_000).rounded()) : 0
        let normalizedName = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAddress = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedGoogleID = place.googlePlaceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\(normalizedGoogleID)|\(normalizedName)|\(normalizedAddress)|\(latBucket),\(lonBucket)"
    }

    /// Normalized `(quantizedCoord + name)` session cache key for unsaved Apple
    /// Maps POI candidates so repeated taps coalesce and hit Google at most once.
    static func candidateCacheKey(for candidate: SaveMapCandidate) -> String {
        let normalizedTitle = SavePlaceScriptNormalizer.convertSimplifiedToTraditional(candidate.title)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let latBucket = candidate.latitude.isFinite ? Int((candidate.latitude * 10_000).rounded()) : 0
        let lonBucket = candidate.longitude.isFinite ? Int((candidate.longitude * 10_000).rounded()) : 0
        return "\(latBucket),\(lonBucket)|\(normalizedTitle)"
    }

    /// Returns a place with freshly enriched fields merged in, or `nil` if no
    /// enrichment was needed or no matching venue was found. Always stamps
    /// `enrichedAt = now` when enrichment resolves a venue (including partial/empty
    /// details) and coalesces concurrent requests via `PlaceEnrichmentSessionCache`.
    static func enrich(
        _ place: Place,
        service: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        refreshPhotos: Bool = false,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        now: Date = Date(),
        sessionCache: PlaceEnrichmentSessionCache = .shared
    ) async -> Place? {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if LivePlanningReviewFixture.isRequested { return nil }
#endif
        guard mapsPlatformAllowed else { return nil }
        guard refreshPhotos || needsEnrichment(place, now: now) else { return nil }

        let shouldFetchPhotos = refreshPhotos || !hasZeroCostPhoto(place)
        let serviceToken = PlaceEnrichmentSessionCache.ServiceToken(service)
        let cacheKey = PlaceEnrichmentSessionCache.PlaceKey(
            placeID: place.id,
            venueFingerprint: placeLookupFingerprint(for: place),
            serviceKey: serviceToken.key,
            includePhotos: shouldFetchPhotos
        )
        let ticket = await sessionCache.beginPlace(
            key: cacheKey,
            serviceToken: serviceToken,
            now: now,
            bypassCache: refreshPhotos
        )

        let update: Update?
        switch ticket {
        case .cached(let cachedUpdate):
            update = cachedUpdate
        case .runAsLeader(let token):
            let fetched = await businessDetails(
                for: place,
                service: service,
                includePhotos: shouldFetchPhotos,
                refreshPhotos: refreshPhotos,
                now: now
            )
            let wasCancelled = Task.isCancelled
            await sessionCache.finishPlace(
                key: cacheKey,
                token: token,
                serviceToken: serviceToken,
                attemptedAt: now,
                value: fetched.update,
                shouldCache: !wasCancelled && !fetched.isTransientFailure
            )
            if wasCancelled { return nil }
            update = fetched.update
        }

        guard let update else { return nil }
        return applying(update, to: place, refreshPhotos: refreshPhotos, now: now)
    }

    /// Fetches Google Places business photo URLs for an unsaved map candidate.
    /// Returns `nil` if no new photos were found or zero-cost photos already exist.
    static func candidatePhotoURLs(
        for candidate: SaveMapCandidate,
        service: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        includePhotos: Bool? = nil,
        now: Date = Date(),
        sessionCache: PlaceEnrichmentSessionCache = .shared
    ) async -> [String]? {
        let urls = await enrichedCandidate(
            candidate,
            service: service,
            mapsPlatformAllowed: mapsPlatformAllowed,
            includePhotos: includePhotos,
            now: now,
            sessionCache: sessionCache
        )?.businessPhotoURLs
        return urls?.isEmpty == false ? urls : nil
    }

    /// Fully enriches an unsaved map candidate by best-match Google Places lookup,
    /// coalesced and cached per `(normalizedCoord + name)` in `PlaceEnrichmentSessionCache`.
    /// Skips paid Google photo URLs when the candidate already has a zero-cost photo
    /// or when `includePhotos == false`.
    static func enrichedCandidate(
        _ candidate: SaveMapCandidate,
        service: GooglePlacesServiceProtocol = GooglePlacesService.shared,
        mapsPlatformAllowed: Bool = GoogleMapsPlatformAvailability.isAllowed(),
        includePhotos: Bool? = nil,
        now: Date = Date(),
        sessionCache: PlaceEnrichmentSessionCache = .shared
    ) async -> SaveMapCandidate? {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if LivePlanningReviewFixture.isRequested { return nil }
#endif
        guard mapsPlatformAllowed else { return nil }
        let shouldFetchPhotos = includePhotos ?? !hasZeroCostPhoto(candidate)
        let serviceToken = PlaceEnrichmentSessionCache.ServiceToken(service)
        let cacheKey = PlaceEnrichmentSessionCache.CandidateKey(
            normalizedKey: candidateCacheKey(for: candidate),
            serviceKey: serviceToken.key,
            includePhotos: shouldFetchPhotos
        )
        let ticket = await sessionCache.beginCandidate(
            key: cacheKey,
            serviceToken: serviceToken,
            now: now
        )

        let payload: CandidateEnrichmentPayload?
        switch ticket {
        case .cached(let cachedPayload):
            payload = cachedPayload
        case .runAsLeader(let token):
            let fetched = await fetchCandidatePayload(
                for: candidate,
                service: service,
                includePhotos: shouldFetchPhotos
            )
            let wasCancelled = Task.isCancelled
            await sessionCache.finishCandidate(
                key: cacheKey,
                token: token,
                serviceToken: serviceToken,
                attemptedAt: now,
                value: fetched.payload,
                shouldCache: !wasCancelled && !fetched.isTransientFailure
            )
            if wasCancelled { return nil }
            payload = fetched.payload
        }

        guard let payload else { return nil }
        return applying(payload, to: candidate)
    }

    private static func applying(
        _ update: Update,
        to place: Place,
        refreshPhotos: Bool,
        now: Date
    ) -> Place {
        var updated = place
        if !update.photoRecords.isEmpty {
            GooglePlacePhotoSessionStore.remember(update.photoRecords)
        }
        if !update.photoURLs.isEmpty {
            let urls = update.photoURLs.map(\.absoluteString)
            if refreshPhotos || update.replacedProviderMatch {
                // A stale or wrong Google ID rebound to this place. Put the
                // recovered photos first so Home cards do not keep another
                // business's cover.
                updated.businessPhotoUrls = (urls + (updated.businessPhotoUrls ?? []))
                    .removingDuplicatePhotoURLs()
            } else {
                updated.businessPhotoUrls = ((updated.businessPhotoUrls ?? []) + urls)
                    .removingDuplicatePhotoURLs()
            }
        }
        if let resolvedGooglePlaceId = update.resolvedGooglePlaceId {
            updated.googlePlaceId = resolvedGooglePlaceId
        }
        updated.googleRating = updated.googleRating ?? update.rating
        updated.priceRange = updated.priceRange ?? update.priceRange
        // Persist ALL weekday lines instead of truncating to a single day; upgrade
        // legacy single-line hours when a full multi-day schedule arrives, and
        // always overwrite displayed hours when refreshing an expired schedule.
        let needsRefresh = needsStructuredHoursRefresh(place, now: now)
        if let fullHours = update.openingHours {
            let existingLineCount = updated.openingHours?.components(separatedBy: .newlines).filter { !$0.isEmpty }.count ?? 0
            let newLineCount = fullHours.components(separatedBy: .newlines).filter { !$0.isEmpty }.count
            if updated.openingHours == nil || needsRefresh || newLineCount > existingLineCount {
                updated.openingHours = fullHours
            }
        }
        if let weekdayHours = update.weekdayHours, !weekdayHours.isEmpty {
            updated.weekdayHours = weekdayHours
        }
        if let openingPeriods = update.openingPeriods, !openingPeriods.isEmpty {
            updated.openingPeriods = openingPeriods
        }
        if let reservable = update.reservable {
            updated.reservable = updated.reservable ?? reservable
        }
        if let bookingUrl = update.bookingUrl {
            updated.bookingUrl = updated.bookingUrl ?? bookingUrl
        }
        if let bookingProvider = update.bookingProvider {
            updated.bookingProvider = updated.bookingProvider ?? bookingProvider
        }
        if let refreshedAt = update.hoursRefreshedAt, update.openingPeriods?.isEmpty == false {
            updated.hoursRefreshedAt = refreshedAt
        }
        updated.enrichedAt = now
        return updated
    }

    private static func applying(
        _ payload: CandidateEnrichmentPayload,
        to candidate: SaveMapCandidate
    ) -> SaveMapCandidate {
        if !payload.photoRecords.isEmpty {
            GooglePlacePhotoSessionStore.remember(payload.photoRecords)
        }
        var updated = candidate
        if !payload.photoURLs.isEmpty {
            updated.photoURL = updated.photoURL ?? payload.photoURLs.first
            updated.businessPhotoURLs = ((updated.businessPhotoURLs ?? []) + payload.photoURLs)
                .removingDuplicatePhotoURLs()
        }
        updated.rating = updated.rating ?? payload.rating
        updated.reviewCount = updated.reviewCount ?? payload.reviewCount
        if let rawCategory = payload.categoryRawValue,
           let category = PlaceCategory(rawValue: rawCategory) {
            updated.category = category
        }
        // POI taps carry "Selected on map" instead of an address; show the
        // matched street address once Google resolves one.
        let existingSubtitle = updated.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !payload.address.isEmpty, existingSubtitle.isEmpty || existingSubtitle == "Selected on map" {
            updated.subtitle = payload.address
        }
        if let priceLevel = payload.priceLevel,
           !updated.evidence.contains(where: { $0.localizedCaseInsensitiveContains("Price:") }) {
            updated.evidence.append("Price: \(String(repeating: "$", count: max(1, priceLevel)))")
        }
        if let openingHours = payload.openingHours,
           !updated.evidence.contains(where: { $0.localizedCaseInsensitiveContains("Hours:") }) {
            updated.evidence.append("Hours: \(openingHours)")
        }
        return updated
    }

    private enum GoogleMatchLookup {
        case matched(GooglePlaceMatch)
        case noMatch
        case transientFailure
    }

    private static func fetchPlaceDetails(
        placeId: String,
        includePhotos: Bool,
        service: GooglePlacesServiceProtocol
    ) async -> (details: GooglePlaceDetails?, isTransientFailure: Bool) {
        do {
            let details = try await service.getPlaceDetails(placeId: placeId, includePhotos: includePhotos)
            return (details, false)
        } catch GooglePlacesError.noResults {
            return (nil, false)
        } catch {
            return (nil, true)
        }
    }

    private static func fetchCandidatePayload(
        for candidate: SaveMapCandidate,
        service: GooglePlacesServiceProtocol,
        includePhotos: Bool
    ) async -> (payload: CandidateEnrichmentPayload?, isTransientFailure: Bool) {
        let coordinate = CLLocationCoordinate2D(latitude: candidate.latitude, longitude: candidate.longitude)
        let matchLookup = await bestGoogleMatch(
            name: candidate.title,
            address: candidate.subtitle,
            coordinate: coordinate,
            includePhotos: includePhotos,
            service: service
        )
        let match: GooglePlaceMatch
        switch matchLookup {
        case .matched(let found):
            match = found
        case .noMatch:
            return (nil, false)
        case .transientFailure:
            return (nil, true)
        }

        let detailsResult = await fetchPlaceDetails(
            placeId: match.id,
            includePhotos: includePhotos,
            service: service
        )
        let details = detailsResult.details
        let mapsURI = GooglePlacesHTMLAttribution.mapsURL(
            placeId: details?.placeId ?? match.id,
            explicit: details?.googleMapsUri
        )
        let photoRecords: [GooglePlacePhotoRecord] = includePhotos
            ? sessionPhotoRecords(
                details: details,
                fallbackReference: match.photoReference,
                mapsURI: mapsURI,
                service: service
            )
            : []
        let photoURLs = photoRecords.map(\.url.absoluteString)
        let rating = details?.rating ?? match.rating
        let priceLevel = details?.priceLevel ?? match.priceLevel
        let openingHours = details?.openingHours?.first
        let address = (details?.formattedAddress ?? match.address)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryRawValue = PlaceCategory.from(googleTypes: details?.types ?? match.types)?.rawValue
        let hasDetails = !photoURLs.isEmpty ||
            rating != nil ||
            match.reviewCount != nil ||
            priceLevel != nil ||
            openingHours != nil ||
            !address.isEmpty
        guard hasDetails else { return (nil, detailsResult.isTransientFailure) }

        return (
            CandidateEnrichmentPayload(
                photoURLs: photoURLs,
                photoRecords: photoRecords,
                rating: rating,
                reviewCount: match.reviewCount,
                categoryRawValue: categoryRawValue,
                address: address,
                priceLevel: priceLevel,
                openingHours: openingHours
            ),
            false
        )
    }

    private static func businessDetails(
        for place: Place,
        service: GooglePlacesServiceProtocol,
        includePhotos: Bool,
        refreshPhotos: Bool,
        now: Date
    ) async -> (update: Update?, isTransientFailure: Bool) {
        var details: GooglePlaceDetails?
        var fallbackMatch: GooglePlaceMatch?
        var effectiveIncludePhotos = includePhotos
        var hadTransientFailure = false
        if let googlePlaceId = place.googlePlaceId {
            let primaryDetails = await fetchPlaceDetails(
                placeId: googlePlaceId,
                includePhotos: includePhotos,
                service: service
            )
            details = primaryDetails.details
            hadTransientFailure = primaryDetails.isTransientFailure

            // Recover only when the saved provider ID itself failed (stale/invalid ID).
            // Never trigger extra search calls when `getPlaceDetails` succeeded for a valid
            // venue that simply has no photos or when photos were deliberately omitted.
            if details == nil {
                let recoverPhotos = includePhotos || !hasProviderIndependentZeroCostPhoto(place)
                switch await bestGoogleMatch(
                    name: place.name,
                    alternateName: place.businessLookupName,
                    address: place.address,
                    coordinate: place.wgs84Coordinate,
                    includePhotos: recoverPhotos,
                    service: service
                ) {
                case .matched(let recovered):
                    fallbackMatch = recovered
                    let recoveredDetails = await fetchPlaceDetails(
                        placeId: recovered.id,
                        includePhotos: recoverPhotos,
                        service: service
                    )
                    if let recoveredValue = recoveredDetails.details {
                        details = recoveredValue
                        effectiveIncludePhotos = recoverPhotos
                        hadTransientFailure = false
                    } else if recoveredDetails.isTransientFailure {
                        hadTransientFailure = true
                    }
                case .noMatch:
                    break
                case .transientFailure:
                    hadTransientFailure = true
                }
            }
        } else {
            switch await bestGoogleMatch(
                name: place.name,
                alternateName: place.businessLookupName,
                address: place.address,
                coordinate: place.wgs84Coordinate,
                includePhotos: includePhotos,
                service: service
            ) {
            case .matched(let match):
                fallbackMatch = match
                let fetched = await fetchPlaceDetails(
                    placeId: match.id,
                    includePhotos: includePhotos,
                    service: service
                )
                details = fetched.details
                hadTransientFailure = fetched.isTransientFailure
            case .noMatch:
                return (nil, false)
            case .transientFailure:
                return (nil, true)
            }
        }

        guard details != nil || fallbackMatch != nil else {
            return (nil, hadTransientFailure)
        }

        let resolvedGooglePlaceId = details.flatMap { value -> String? in
            let trimmed = value.placeId.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } ?? fallbackMatch?.id
        let replacedProviderMatch = place.googlePlaceId != nil
            && resolvedGooglePlaceId != place.googlePlaceId
        let shouldEmitPhotos = effectiveIncludePhotos || refreshPhotos || (replacedProviderMatch && !hasProviderIndependentZeroCostPhoto(place))
        let mapsURI = GooglePlacesHTMLAttribution.mapsURL(
            placeId: resolvedGooglePlaceId,
            explicit: details?.googleMapsUri
        )
        let photoRecords: [GooglePlacePhotoRecord] = shouldEmitPhotos
            ? sessionPhotoRecords(
                details: details,
                fallbackReference: fallbackMatch?.photoReference,
                mapsURI: mapsURI,
                service: service
            )
            : []
        let photoURLs = photoRecords.map(\.url)
        let priceLevel = details?.priceLevel ?? fallbackMatch?.priceLevel
        let weekdayLines: [String]? = {
            let cleaned = (details?.openingHours ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return cleaned.isEmpty ? nil : cleaned
        }()
        let joinedOpeningHours = weekdayLines?.joined(separator: "\n")
        let openingPeriods: [SavePlaceOpeningPeriod]? = {
            guard let periods = details?.openingPeriods, !periods.isEmpty else { return nil }
            return periods
        }()
        let booking = SaveBookingURLClassifier.classify(details?.websiteUrl)

        return (
            Update(
                photoURLs: photoURLs,
                photoRecords: photoRecords,
                rating: details?.rating ?? fallbackMatch?.rating,
                priceRange: priceLevel.map { String(repeating: "$", count: max(1, $0)) },
                openingHours: joinedOpeningHours,
                weekdayHours: weekdayLines,
                openingPeriods: openingPeriods,
                reservable: details?.reservable,
                bookingUrl: booking?.url,
                bookingProvider: booking?.provider,
                hoursRefreshedAt: openingPeriods != nil ? now : nil,
                resolvedGooglePlaceId: resolvedGooglePlaceId,
                replacedProviderMatch: replacedProviderMatch
            ),
            false
        )
    }

    private static func sessionPhotoRecords(
        details: GooglePlaceDetails?,
        fallbackReference: String?,
        mapsURI: URL?,
        service: GooglePlacesServiceProtocol
    ) -> [GooglePlacePhotoRecord] {
        let photos: [GooglePlacePhoto]
        if let detailed = details?.photos, !detailed.isEmpty {
            photos = Array(detailed.prefix(6))
        } else if let references = details?.photoReferences, !references.isEmpty {
            photos = references.prefix(6).map { GooglePlacePhoto(photoReference: $0) }
        } else if let fallbackReference {
            photos = [GooglePlacePhoto(photoReference: fallbackReference)]
        } else {
            photos = []
        }

        return photos.compactMap { photo in
            guard let url = service.photoURL(reference: photo.photoReference, maxWidth: 900) else {
                return nil
            }
            return GooglePlacePhotoRecord(
                url: url,
                authors: photo.authorAttributions ?? GooglePlacesHTMLAttribution.authors(from: photo.htmlAttributions),
                googleMapsURI: photo.googleMapsUri.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } ?? mapsURI
            )
        }
    }

    private static func bestGoogleMatch(
        name: String,
        alternateName: String? = nil,
        address: String,
        coordinate: CLLocationCoordinate2D,
        includePhotos: Bool,
        service: GooglePlacesServiceProtocol
    ) async -> GoogleMatchLookup {
        do {
            let matches = try await service.searchPlace(
                query: "\(name) \(address)",
                near: coordinate,
                includePhotos: includePhotos
            )
            if let best = matches
                .compactMap({ match -> (match: GooglePlaceMatch, score: Double)? in
                    guard let score = PlaceBusinessMatchPolicy.score(
                        name: name,
                        alternateName: alternateName,
                        coordinate: coordinate,
                        match: match
                    ) else { return nil }
                    return (match, score)
                })
                .min(by: { $0.score < $1.score })?
                .match {
                return .matched(best)
            }
            return .noMatch
        } catch GooglePlacesError.noResults {
            return .noMatch
        } catch {
            return .transientFailure
        }
    }
}

/// Tight Home/detail photo matching. A same-name hit 2 km away, or a nameless
/// shop 35 m away, can bind another place's cover to a Map Stamp card.
enum PlaceBusinessMatchPolicy {
    static let namedMatchMaxDistanceMeters: CLLocationDistance = 250
    static let minimumSharedNameLength = 4

    static func score(
        name: String,
        alternateName: String? = nil,
        coordinate: CLLocationCoordinate2D,
        match: GooglePlaceMatch
    ) -> Double? {
        let lookupNames = [name, alternateName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let candidate = CLLocation(latitude: match.latitude, longitude: match.longitude)
        let distance = target.distance(from: candidate)
        guard namesAlign(lookupNames, matchName: match.name) else { return nil }
        guard distance < namedMatchMaxDistanceMeters else { return nil }
        return distance
    }

    static func namesAlign(_ lookupNames: [String], matchName: String) -> Bool {
        lookupNames.contains { distinctiveOverlap($0, matchName) }
    }

    private static func distinctiveOverlap(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalize(lhs)
        let right = normalize(rhs)
        if left.isEmpty || right.isEmpty { return false }
        if left == right { return true }
        let shorter = left.count <= right.count ? left : right
        let longer = left.count <= right.count ? right : left
        guard shorter.count >= minimumSharedNameLength else { return false }
        return longer.contains(shorter)
    }

    private static func normalize(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension Array where Element == String {
    func removingDuplicatePhotoURLs() -> [String] {
        var seen: Set<String> = []
        return filter { seen.insert($0).inserted }
    }
}
