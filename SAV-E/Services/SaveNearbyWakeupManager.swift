import CoreLocation
import Foundation
import UserNotifications

// MARK: - Policy & Constants

/// Pure policy and invariants for street-level nearby saved-place wakeup reminders.
/// Enforces CoreLocation's hard 20-region ceiling (up to 19 nearest unvisited places +
/// 1 outer re-center exit fence), street-level 150–250m radius, strict anti-spam
/// budgets, and contextual 2-step opt-in eligibility.
nonisolated enum SaveNearbyWakeupPolicy {
    /// CoreLocation hard limit per app.
    static let maxMonitoredRegions = 20
    /// Up to 19 nearest unvisited places; the 20th slot is reserved for the outer re-center exit fence.
    static let maxPlaceRegions = 19

    /// Street-level fence radius (default 200m, strictly bounded to 150–250m; never 500m).
    static let defaultFenceRadiusMeters: CLLocationDistance = 200
    static let minFenceRadiusMeters: CLLocationDistance = 150
    static let maxFenceRadiusMeters: CLLocationDistance = 250

    /// Outer re-center exit fence radius bounds (used to rotate the 19 monitored places as the user moves).
    /// 100m is CoreLocation's documented minimum reliable circular region radius, allowing dense clusters
    /// (>19 saved places within 1km) to rotate before walking past the nearest excluded venue.
    static let minOuterRecenterRadiusMeters: CLLocationDistance = 100
    static let maxOuterRecenterRadiusMeters: CLLocationDistance = 5_000
    static let defaultStandaloneOuterRadiusMeters: CLLocationDistance = 1_000

    /// Contextual opt-in threshold: never prompt on cold launch or with an empty map.
    static let minOptInSavedPlacesCount = 2
    /// Milestone at which a one-time native iOS Alert invites the user to enable
    /// on-device 200m nearby reminders (staggered before the 5-place App Store review prompt).
    static let proactivePromptSavedPlacesCount = 3

    /// Anti-spam limits.
    static let minIntervalBetweenNotifications: TimeInterval = 4 * 3_600
    static let maxNotificationsPer24Hours = 2
    static let rollingWindowDuration: TimeInterval = 24 * 3_600
    static let perPlaceMuteDuration: TimeInterval = 7 * 24 * 3_600
    /// Tolerate slight backwards NTP adjustments without letting a small clock rollback bypass cooldown.
    static let maxClockRollbackTolerance: TimeInterval = 4 * 3_600

    /// Optional transit/speed guard: skip notifications when moving faster than ~21.6 km/h (6 m/s).
    static let maxWalkingSpeedMetersPerSecond: CLLocationSpeed = 6.0

    /// Region identifiers owned by the nearby wakeup engine.
    static let regionIdentifierPrefix = "savvy.wakeup."
    static let placeRegionPrefix = "savvy.wakeup.place."
    static let outerRecenterRegionIdentifier = "savvy.wakeup.recenter.outer"

    /// Notification deep-link payload keys.
    static let payloadActionKey = "action"
    static let payloadActionValue = "nearby_wakeup"
    static let payloadPlaceIDKey = "placeId"
    static let payloadBookingURLKey = "bookingUrl"
    static let payloadBookingProviderKey = "bookingProvider"

    static func clampedFenceRadius(_ requested: CLLocationDistance) -> CLLocationDistance {
        guard requested.isFinite else { return defaultFenceRadiusMeters }
        return min(max(requested, minFenceRadiusMeters), maxFenceRadiusMeters)
    }

    static func isOptInEligible(savedPlacesCount: Int) -> Bool {
        savedPlacesCount >= minOptInSavedPlacesCount
    }

    static func evaluateProactivePrompt(
        savedPlacesCount: Int,
        isEnabled: Bool,
        hasResponded: Bool,
        notificationAuthorizationStatus: UNAuthorizationStatus,
        locationAuthorizationStatus: CLAuthorizationStatus,
        isReviewerDemo: Bool = false,
        isAutomatedTestRun: Bool = false,
        requiredPlaces: Int = proactivePromptSavedPlacesCount
    ) -> SaveNearbyWakeupProactivePromptDecision {
        if isReviewerDemo {
            return .ineligibleReviewerDemo
        }
        if isAutomatedTestRun {
            return .ineligibleAutomatedTest
        }
        if isEnabled {
            return .ineligibleAlreadyEnabled
        }
        if hasResponded {
            return .ineligibleAlreadyResponded
        }
        let threshold = max(minOptInSavedPlacesCount, requiredPlaces)
        guard savedPlacesCount >= threshold else {
            return .ineligibleBelowMilestone(requiredPlaces: threshold)
        }
        if notificationAuthorizationStatus == .denied {
            return .ineligibleNotificationsDenied
        }
        if locationAuthorizationStatus == .denied || locationAuthorizationStatus == .restricted {
            return .ineligibleLocationDenied
        }
        return .eligible
    }

    static func hasValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        guard latitude.isFinite, longitude.isFinite else { return false }
        guard latitude >= -90.0, latitude <= 90.0 else { return false }
        guard longitude >= -180.0, longitude <= 180.0 else { return false }
        if abs(latitude) < 0.0001 && abs(longitude) < 0.0001 {
            return false
        }
        return true
    }

    static func placeRegionIdentifier(for placeID: UUID) -> String {
        "\(placeRegionPrefix)\(placeID.uuidString)"
    }

    static func placeID(fromRegionIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(placeRegionPrefix) else { return nil }
        let suffix = String(identifier.dropFirst(placeRegionPrefix.count))
        return UUID(uuidString: suffix)
    }

    static func isOwnedRegionIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(regionIdentifierPrefix)
    }

    static func sanitizedHTTPURLString(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Proactive Prompt Decision

nonisolated enum SaveNearbyWakeupProactivePromptDecision: Equatable, Sendable {
    case eligible
    case ineligibleReviewerDemo
    case ineligibleAutomatedTest
    case ineligibleAlreadyEnabled
    case ineligibleAlreadyResponded
    case ineligibleBelowMilestone(requiredPlaces: Int)
    case ineligibleNotificationsDenied
    case ineligibleLocationDenied
    case deferredUntilChromeClears
    case noPendingPrompt
}

// MARK: - Notification Deep-Link Payload

nonisolated enum SaveNearbyWakeupNotification {
    static let didTapPlace = Notification.Name("savvy.nearbyWakeup.didTapPlace")
}

nonisolated struct SaveNearbyWakeupPayload: Equatable, Sendable {
    let placeID: UUID
    let isFriend: Bool
    let bookingURL: URL?
    let bookingProvider: String?

    init(placeID: UUID, bookingURL: URL? = nil, bookingProvider: String? = nil, isFriend: Bool = false) {
        self.placeID = placeID
        self.isFriend = isFriend
        self.bookingURL = bookingURL
        self.bookingProvider = bookingProvider
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let action = userInfo[SaveNearbyWakeupPolicy.payloadActionKey] as? String,
              action == SaveNearbyWakeupPolicy.payloadActionValue || action == "nearby_friend",
              let rawPlaceID = userInfo[SaveNearbyWakeupPolicy.payloadPlaceIDKey] as? String,
              let placeID = UUID(uuidString: rawPlaceID) else {
            return nil
        }
        self.placeID = placeID
        self.isFriend = action == "nearby_friend"
        if isFriend {
            bookingURL = nil
            bookingProvider = nil
            return
        }
        if let rawURL = userInfo[SaveNearbyWakeupPolicy.payloadBookingURLKey] as? String,
           let cleanURLString = SaveNearbyWakeupPolicy.sanitizedHTTPURLString(rawURL) {
            self.bookingURL = URL(string: cleanURLString)
        } else {
            self.bookingURL = nil
        }
        if let rawProvider = userInfo[SaveNearbyWakeupPolicy.payloadBookingProviderKey] as? String {
            let trimmed = rawProvider.trimmingCharacters(in: .whitespacesAndNewlines)
            self.bookingProvider = trimmed.isEmpty ? nil : trimmed
        } else {
            self.bookingProvider = nil
        }
    }

    var userInfo: [String: String] {
        if isFriend {
            return [SaveNearbyWakeupPolicy.payloadActionKey: "nearby_friend",
                    SaveNearbyWakeupPolicy.payloadPlaceIDKey: placeID.uuidString]
        }
        var dict: [String: String] = [
            SaveNearbyWakeupPolicy.payloadActionKey: SaveNearbyWakeupPolicy.payloadActionValue,
            SaveNearbyWakeupPolicy.payloadPlaceIDKey: placeID.uuidString,
        ]
        if let bookingURL {
            dict[SaveNearbyWakeupPolicy.payloadBookingURLKey] = bookingURL.absoluteString
        }
        if let bookingProvider, !bookingProvider.isEmpty {
            dict[SaveNearbyWakeupPolicy.payloadBookingProviderKey] = bookingProvider
        }
        return dict
    }
}

// MARK: - Dynamic 20-Region Fence Planner (Pure & Hot-Path Optimized)

nonisolated struct SaveNearbyWakeupPlaceFence: Equatable, Sendable {
    let placeID: UUID
    let regionIdentifier: String
    let latitude: Double
    let longitude: Double
    let radiusMeters: CLLocationDistance
    let distanceMeters: CLLocationDistance

    func makeCircularRegion() -> CLCircularRegion {
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            radius: radiusMeters,
            identifier: regionIdentifier
        )
        region.notifyOnEntry = true
        region.notifyOnExit = false
        return region
    }
}

nonisolated struct SaveNearbyWakeupOuterFence: Equatable, Sendable {
    let regionIdentifier: String
    let latitude: Double
    let longitude: Double
    let radiusMeters: CLLocationDistance

    func makeCircularRegion() -> CLCircularRegion {
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            radius: radiusMeters,
            identifier: regionIdentifier
        )
        region.notifyOnEntry = false
        region.notifyOnExit = true
        return region
    }
}

nonisolated struct SaveNearbyWakeupFencePlan: Equatable, Sendable {
    let placeFences: [SaveNearbyWakeupPlaceFence]
    let outerRecenterFence: SaveNearbyWakeupOuterFence?

    var totalRegionCount: Int {
        placeFences.count + (outerRecenterFence == nil ? 0 : 1)
    }

    func makeCircularRegions() -> [CLCircularRegion] {
        var regions = placeFences.map { $0.makeCircularRegion() }
        if let outerRecenterFence {
            regions.append(outerRecenterFence.makeCircularRegion())
        }
        return regions
    }
}

/// Compact 32-byte POD geo-point (zero ARC references) extracted once when saved places change,
/// so repeated anchor rotations (`didExitRegion` / significant location changes) scan pure
/// cache-friendly coordinates with zero `Place` struct copies or ARC refcount traffic.
nonisolated struct SaveNearbyWakeupGeoPoint: Equatable, Sendable {
    let placeID: UUID
    let latitude: Double
    let longitude: Double
}

nonisolated enum SaveNearbyWakeupFencePlanner {
    private static let earthRadiusMeters = 6_371_000.0
    private static let degreesToRadians = Double.pi / 180.0

    /// Extracts valid, unvisited, deduplicated compact geo-points from `places`.
    static func makeGeoPoints(from places: [Place]) -> [SaveNearbyWakeupGeoPoint] {
        var points: [SaveNearbyWakeupGeoPoint] = []
        points.reserveCapacity(places.count)
        var seenIDs = Set<UUID>()
        seenIDs.reserveCapacity(places.count)
        for place in places {
            guard place.status != .visited,
                  SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: place.latitude, longitude: place.longitude) else { continue }
            let wgs84 = ChinaCoordinateTransform.wgs84Coordinate(
                latitude: place.latitude,
                longitude: place.longitude,
                coordinateSystem: (place.coordinateSystem ?? .wgs84).rawValue
            )
            guard SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: wgs84.latitude, longitude: wgs84.longitude),
                  seenIDs.insert(place.id).inserted else { continue }
            points.append(SaveNearbyWakeupGeoPoint(
                placeID: place.id,
                latitude: wgs84.latitude,
                longitude: wgs84.longitude
            ))
        }
        return points
    }

    /// Selects up to `maxPlaceRegions` (hard-capped at 19) nearest unvisited places with valid
    /// coordinates plus 1 outer re-center exit fence (strictly `<= 20` regions total).
    static func planFences(
        places: [Place],
        anchor: CLLocationCoordinate2D,
        radiusMeters: CLLocationDistance = SaveNearbyWakeupPolicy.defaultFenceRadiusMeters,
        maxPlaceRegions: Int = SaveNearbyWakeupPolicy.maxPlaceRegions
    ) -> SaveNearbyWakeupFencePlan {
        guard !places.isEmpty else {
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }
        return planFences(
            points: makeGeoPoints(from: places),
            anchor: anchor,
            radiusMeters: radiusMeters,
            maxPlaceRegions: maxPlaceRegions
        )
    }

    /// Hot-path fence planner over compact 32-byte `SaveNearbyWakeupGeoPoint` records:
    /// - Zero `Place` copies, zero ARC refcount operations, zero `CLLocation` allocations, zero `Set<UUID>` allocations.
    /// - Single `O(N)` pass with a fixed-size top-20 buffer (19 selected + 1 runner-up).
    /// - Exact spherical meridian lower bound (`|lat - anchorLat| <= maxAbsLatDeg`) rejects out-of-band points
    ///   in 2 floating-point ops before any trig (`sin`/`cos`).
    static func planFences(
        points: [SaveNearbyWakeupGeoPoint],
        anchor: CLLocationCoordinate2D,
        friendTokens: Set<UUID> = [],
        radiusMeters: CLLocationDistance = SaveNearbyWakeupPolicy.defaultFenceRadiusMeters,
        maxPlaceRegions: Int = SaveNearbyWakeupPolicy.maxPlaceRegions
    ) -> SaveNearbyWakeupFencePlan {
        let clampedRadius = SaveNearbyWakeupPolicy.clampedFenceRadius(radiusMeters)
        let effectiveMaxPlaces = min(max(0, maxPlaceRegions), SaveNearbyWakeupPolicy.maxPlaceRegions)
        let totalCount = points.count
        guard effectiveMaxPlaces > 0,
              totalCount > 0,
              SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: anchor.latitude, longitude: anchor.longitude) else {
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }

        let keepCount = effectiveMaxPlaces + 1 // Up to 19 selected + 1 runner-up to size the outer fence.
        let anchorLat = anchor.latitude
        let anchorLon = anchor.longitude
        let anchorLatRad = anchorLat * degreesToRadians
        let anchorLonRad = anchorLon * degreesToRadians
        let cosAnchorLat = cos(anchorLatRad)
        let radiansToDegrees = 180.0 / Double.pi

        struct CandidateEntry {
            let placeID: UUID
            let latitude: Double
            let longitude: Double
            let haversineKey: Double
        }

        var topEntries: [CandidateEntry] = []
        topEntries.reserveCapacity(keepCount + 1)
        var maxAbsLatDeg = 181.0
        var worstKey = Double.infinity

        @inline(__always)
        func isUUIDOrderedBefore(_ lhs: UUID, _ rhs: UUID) -> Bool {
            let a = lhs.uuid
            let b = rhs.uuid
            if a.0 != b.0 { return a.0 < b.0 }
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 < b.2 }
            if a.3 != b.3 { return a.3 < b.3 }
            if a.4 != b.4 { return a.4 < b.4 }
            if a.5 != b.5 { return a.5 < b.5 }
            if a.6 != b.6 { return a.6 < b.6 }
            if a.7 != b.7 { return a.7 < b.7 }
            if a.8 != b.8 { return a.8 < b.8 }
            if a.9 != b.9 { return a.9 < b.9 }
            if a.10 != b.10 { return a.10 < b.10 }
            if a.11 != b.11 { return a.11 < b.11 }
            if a.12 != b.12 { return a.12 < b.12 }
            if a.13 != b.13 { return a.13 < b.13 }
            if a.14 != b.14 { return a.14 < b.14 }
            return a.15 < b.15
        }

        @inline(__always)
        func isOrderedBefore(_ lhs: CandidateEntry, _ rhs: CandidateEntry) -> Bool {
            if lhs.haversineKey != rhs.haversineKey {
                return lhs.haversineKey < rhs.haversineKey
            }
            return isUUIDOrderedBefore(lhs.placeID, rhs.placeID)
        }

        points.withUnsafeBufferPointer { buffer in
            for index in 0..<totalCount {
                let point = buffer[index]
                let lat = point.latitude
                let absDLatDeg = abs(lat - anchorLat)
                if absDLatDeg > maxAbsLatDeg { continue }

                let lon = point.longitude
                guard SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: lat, longitude: lon) else { continue }

                let latRad = lat * degreesToRadians
                let halfDLat = sin((latRad - anchorLatRad) * 0.5)
                let sin2Lat = halfDLat * halfDLat
                if sin2Lat > worstKey { continue }

                let halfDLon = sin((lon * degreesToRadians - anchorLonRad) * 0.5)
                let h = sin2Lat + cosAnchorLat * cos(latRad) * halfDLon * halfDLon

                if topEntries.count == keepCount && h > worstKey {
                    continue
                }

                let placeID = point.placeID
                let entry = CandidateEntry(
                    placeID: placeID,
                    latitude: lat,
                    longitude: lon,
                    haversineKey: h
                )

                if topEntries.count == keepCount && !isOrderedBefore(entry, topEntries[keepCount - 1]) {
                    continue
                }

                var existingIndex: Int?
                for idx in 0..<topEntries.count where topEntries[idx].placeID == placeID {
                    existingIndex = idx
                    break
                }
                if let existingIndex {
                    if !isOrderedBefore(entry, topEntries[existingIndex]) {
                        continue
                    }
                    topEntries.remove(at: existingIndex)
                }

                var insertIndex = topEntries.count
                while insertIndex > 0 && isOrderedBefore(entry, topEntries[insertIndex - 1]) {
                    insertIndex -= 1
                }
                if topEntries.count == keepCount {
                    topEntries.removeLast()
                }
                topEntries.insert(entry, at: insertIndex)

                if topEntries.count == keepCount {
                    worstKey = topEntries[keepCount - 1].haversineKey
                    maxAbsLatDeg = (2.0 * asin(min(1.0, sqrt(max(0.0, worstKey)))) + 1e-12) * radiansToDegrees
                }
            }
        }

        guard !topEntries.isEmpty else {
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }

        let selectedCount = min(effectiveMaxPlaces, topEntries.count)
        var placeFences: [SaveNearbyWakeupPlaceFence] = []
        placeFences.reserveCapacity(selectedCount)

        for index in 0..<selectedCount {
            let item = topEntries[index]
            let meters = distanceMeters(fromHaversineKey: item.haversineKey)
            placeFences.append(
                SaveNearbyWakeupPlaceFence(
                    placeID: item.placeID,
                    regionIdentifier: friendTokens.contains(item.placeID)
                        ? SaveNearbyWakeupPolicy.friendPrefix + item.placeID.uuidString
                        : SaveNearbyWakeupPolicy.placeRegionIdentifier(for: item.placeID),
                    latitude: item.latitude,
                    longitude: item.longitude,
                    radiusMeters: clampedRadius,
                    distanceMeters: meters
                )
            )
        }

        let outerRadius: CLLocationDistance
        if topEntries.count > selectedCount {
            let runnerUpMeters = distanceMeters(fromHaversineKey: topEntries[selectedCount].haversineKey)
            let runnerUpEntryBoundary = max(0, runnerUpMeters - clampedRadius)
            let targetOuterRadius = min(runnerUpMeters * 0.5, runnerUpEntryBoundary)
            outerRadius = min(
                SaveNearbyWakeupPolicy.maxOuterRecenterRadiusMeters,
                max(SaveNearbyWakeupPolicy.minOuterRecenterRadiusMeters, targetOuterRadius)
            )
        } else {
            let farthestSelectedMeters = placeFences.last?.distanceMeters ?? 0
            outerRadius = min(
                SaveNearbyWakeupPolicy.maxOuterRecenterRadiusMeters,
                max(
                    SaveNearbyWakeupPolicy.defaultStandaloneOuterRadiusMeters,
                    farthestSelectedMeters + SaveNearbyWakeupPolicy.minOuterRecenterRadiusMeters
                )
            )
        }

        let outerFence = SaveNearbyWakeupOuterFence(
            regionIdentifier: SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier,
            latitude: anchor.latitude,
            longitude: anchor.longitude,
            radiusMeters: outerRadius
        )

        return SaveNearbyWakeupFencePlan(
            placeFences: placeFences,
            outerRecenterFence: outerFence
        )
    }

    @inline(__always)
    private static func distanceMeters(fromHaversineKey h: Double) -> CLLocationDistance {
        2.0 * earthRadiusMeters * asin(min(1.0, sqrt(max(0.0, h))))
    }
}

// MARK: - Verifiable Copy Builder

nonisolated struct SaveNearbyWakeupNotificationContent: Equatable, Sendable {
    let identifier: String
    let title: String
    let body: String
    let payload: SaveNearbyWakeupPayload
}

enum SaveNearbyWakeupCopyBuilder {
    static func build(
        for place: Place,
        at now: Date,
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese
    ) -> SaveNearbyWakeupNotificationContent {
        let trimmedName = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? "Saved place" : trimmedName
        let ageText = relativeSavedAge(createdAt: place.createdAt, now: now, calendar: calendar, language: language)
        let platformText = platformDisplayName(place.sourcePlatform, language: language)
        let closingText = place.nextClosingLabel(at: now, calendar: calendar, language: language)
        let cleanBookingURL = SaveNearbyWakeupPolicy.sanitizedHTTPURLString(place.bookingUrl)
        let cleanBookingProvider = normalizedBookingProvider(place.bookingProvider)
        let bookingHint: String? = cleanBookingURL != nil
            ? bookingHintText(provider: cleanBookingProvider, language: language)
            : nil

        let title = language.localized(
            english: "\(displayName) is nearby",
            traditionalChinese: "附近有你存的【\(displayName)】",
            simplifiedChinese: "附近有你存的【\(displayName)】",
            japanese: "保存した「\(displayName)」が近くにあります",
            korean: "저장한 '\(displayName)'이(가) 근처에 있어요"
        )

        let body = composeBody(
            displayName: displayName,
            ageText: ageText,
            platformText: platformText,
            closingText: closingText,
            bookingHint: bookingHint,
            language: language
        )

        let payload = SaveNearbyWakeupPayload(
            placeID: place.id,
            bookingURL: cleanBookingURL.flatMap(URL.init(string:)),
            bookingProvider: cleanBookingProvider
        )
        let timestampSeconds = Int(now.timeIntervalSince1970)
        let identifier = "savvy.wakeup.notif.\(place.id.uuidString).\(timestampSeconds)"

        return SaveNearbyWakeupNotificationContent(
            identifier: identifier,
            title: title,
            body: body,
            payload: payload
        )
    }

    private static func composeBody(
        displayName: String,
        ageText: String,
        platformText: String?,
        closingText: String?,
        bookingHint: String?,
        language: AppLanguage
    ) -> String {
        let details = [closingText, bookingHint].compactMap { $0 }

        switch language {
        case .traditionalChinese:
            let origin: String
            if let platformText {
                origin = "你 \(ageText)從 \(platformText) 存的【\(displayName)】就在附近"
            } else {
                origin = "你 \(ageText)存的【\(displayName)】就在附近"
            }
            if details.isEmpty { return origin }
            return "\(origin)（\(details.joined(separator: "・"))）"

        case .simplifiedChinese:
            let origin: String
            if let platformText {
                origin = "你 \(ageText)从 \(platformText) 存的【\(displayName)】就在附近"
            } else {
                origin = "你 \(ageText)存的【\(displayName)】就在附近"
            }
            if details.isEmpty { return origin }
            return "\(origin)（\(details.joined(separator: "・"))）"

        case .english:
            let origin: String
            if let platformText {
                origin = "Saved \(ageText) from \(platformText): \(displayName) is nearby"
            } else {
                origin = "Saved \(ageText): \(displayName) is nearby"
            }
            if details.isEmpty { return "\(origin)." }
            return "\(origin) (\(details.joined(separator: " · ")))."

        case .japanese:
            let origin: String
            if let platformText {
                origin = "\(ageText)に\(platformText)から保存した「\(displayName)」が近くにあります"
            } else {
                origin = "\(ageText)に保存した「\(displayName)」が近くにあります"
            }
            if details.isEmpty { return origin }
            return "\(origin)（\(details.joined(separator: "・"))）"

        case .korean:
            let origin: String
            if let platformText {
                origin = "\(ageText) \(platformText)에서 저장한 '\(displayName)'이(가) 근처에 있어요"
            } else {
                origin = "\(ageText) 저장한 '\(displayName)'이(가) 근처에 있어요"
            }
            if details.isEmpty { return origin }
            return "\(origin) (\(details.joined(separator: " · ")))"
        }
    }

    static func relativeSavedAge(
        createdAt: Date,
        now: Date,
        calendar: Calendar = .current,
        language: AppLanguage
    ) -> String {
        let clampedCreatedAt = min(createdAt, now)
        let components = calendar.dateComponents([.year, .month, .day], from: clampedCreatedAt, to: now)
        let years = max(0, components.year ?? 0)
        let months = max(0, components.month ?? 0)
        let days = max(0, components.day ?? 0)

        if years >= 1 {
            return language.localized(
                english: years == 1 ? "1 year ago" : "\(years) years ago",
                traditionalChinese: "\(years) 年前",
                simplifiedChinese: "\(years) 年前",
                japanese: "\(years)年前",
                korean: "\(years)년 전"
            )
        }
        if months >= 1 {
            return language.localized(
                english: months == 1 ? "1 month ago" : "\(months) months ago",
                traditionalChinese: "\(months) 個月前",
                simplifiedChinese: "\(months) 个月前",
                japanese: "\(months)か月前",
                korean: "\(months)개월 전"
            )
        }
        if days >= 14 {
            let weeks = days / 7
            return language.localized(
                english: "\(weeks) weeks ago",
                traditionalChinese: "\(weeks) 週前",
                simplifiedChinese: "\(weeks) 周前",
                japanese: "\(weeks)週間前",
                korean: "\(weeks)주 전"
            )
        }
        if days >= 1 {
            return language.localized(
                english: days == 1 ? "1 day ago" : "\(days) days ago",
                traditionalChinese: "\(days) 天前",
                simplifiedChinese: "\(days) 天前",
                japanese: "\(days)日前",
                korean: "\(days)일 전"
            )
        }
        return language.localized(
            english: "today",
            traditionalChinese: "今天",
            simplifiedChinese: "今天",
            japanese: "今日",
            korean: "오늘"
        )
    }

    private static func platformDisplayName(_ platform: SourcePlatform, language: AppLanguage) -> String? {
        switch platform {
        case .other:
            return nil
        case .xiaohongshu:
            return language.localized(
                english: "Xiaohongshu",
                traditionalChinese: "小紅書",
                simplifiedChinese: "小红书",
                japanese: "RED",
                korean: "샤오홍슈"
            )
        case .douyin:
            return language.localized(
                english: "Douyin",
                traditionalChinese: "抖音",
                simplifiedChinese: "抖音",
                japanese: "Douyin",
                korean: "더우인"
            )
        case .dianping:
            return language.localized(
                english: "Dianping",
                traditionalChinese: "大眾點評",
                simplifiedChinese: "大众点评",
                japanese: "大衆点評",
                korean: "따종디엔핑"
            )
        case .meituan:
            return language.localized(
                english: "Meituan",
                traditionalChinese: "美團",
                simplifiedChinese: "美团",
                japanese: "Meituan",
                korean: "메이퇀"
            )
        case .amap:
            return language.localized(
                english: "Amap",
                traditionalChinese: "高德地圖",
                simplifiedChinese: "高德地图",
                japanese: "高徳地図",
                korean: "고덕지도"
            )
        case .baidu:
            return language.localized(
                english: "Baidu Maps",
                traditionalChinese: "百度地圖",
                simplifiedChinese: "百度地图",
                japanese: "百度地図",
                korean: "바이두 지도"
            )
        case .instagram, .threads, .tiktok, .googleMaps, .appleMaps, .taobaoInstantCommerce:
            return platform.displayName
        }
    }

    private static func normalizedBookingProvider(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "inline": return "inline"
        case "opentable": return "OpenTable"
        case "tablecheck": return "TableCheck"
        case "resy": return "Resy"
        case "sevenrooms": return "SevenRooms"
        case "eztable": return "EZTABLE"
        case "tabelog": return "Tabelog"
        default: return trimmed
        }
    }

    private static func bookingHintText(provider: String?, language: AppLanguage) -> String {
        if let provider {
            return language.localized(
                english: "Book via \(provider)",
                traditionalChinese: "可透過 \(provider) 訂位",
                simplifiedChinese: "可通过 \(provider) 预订",
                japanese: "\(provider)で予約可",
                korean: "\(provider) 예약 가능"
            )
        }
        return language.localized(
            english: "Online booking available",
            traditionalChinese: "可線上訂位",
            simplifiedChinese: "可在线预订",
            japanese: "オンライン予約可",
            korean: "온라인 예약 가능"
        )
    }
}

// MARK: - Anti-Spam State Machine & Persistence Store

nonisolated struct SaveNearbyWakeupState: Codable, Equatable, Sendable {
    var recentFireTimestamps: [Date] = []
    var mutedPlacesUntil: [UUID: Date] = [:]

    mutating func prune(relativeTo now: Date) {
        let lowerBound = now.addingTimeInterval(-SaveNearbyWakeupPolicy.rollingWindowDuration)
        let upperBound = now.addingTimeInterval(SaveNearbyWakeupPolicy.maxClockRollbackTolerance)
        recentFireTimestamps = recentFireTimestamps
            .filter { $0 > lowerBound && $0 <= upperBound }
            .sorted()

        let maxAllowedExpiry = now.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration)
        var cleanedMutes: [UUID: Date] = [:]
        cleanedMutes.reserveCapacity(mutedPlacesUntil.count)
        for (placeID, expiry) in mutedPlacesUntil where expiry > now {
            cleanedMutes[placeID] = min(expiry, maxAllowedExpiry)
        }
        mutedPlacesUntil = cleanedMutes
    }
}

nonisolated enum SaveNearbyWakeupDecision: Equatable, Sendable {
    case notify(SaveNearbyWakeupNotificationContent)
    case suppressedDisabled
    case suppressedNotificationsDenied
    case suppressedVisited
    case suppressedInvalidCoordinate
    case suppressedFastTransit(speedMetersPerSecond: Double)
    case suppressedClosed
    case suppressedPerPlaceMute(until: Date)
    case suppressedCooldown4h(nextEligibleAt: Date)
    case suppressedDailyCap(count: Int)
}

nonisolated protocol SaveNearbyWakeupStateStoring: Sendable {
    func load() -> SaveNearbyWakeupState
    func save(_ state: SaveNearbyWakeupState)
    func clear()
}

nonisolated final class UserDefaultsSaveNearbyWakeupStateStore: SaveNearbyWakeupStateStoring, @unchecked Sendable {
    static let defaultKey = "savvy.nearbyWakeup.state.v1"

    private let userDefaults: UserDefaults
    private let key: String
    private let lock = NSLock()

    init(userDefaults: UserDefaults = .standard, key: String = defaultKey) {
        self.userDefaults = userDefaults
        self.key = key
    }

    func load() -> SaveNearbyWakeupState {
        lock.lock()
        defer { lock.unlock() }
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(SaveNearbyWakeupState.self, from: data) else {
            return SaveNearbyWakeupState()
        }
        return decoded
    }

    func save(_ state: SaveNearbyWakeupState) {
        lock.lock()
        defer { lock.unlock() }
        guard let encoded = try? JSONEncoder().encode(state) else { return }
        userDefaults.set(encoded, forKey: key)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        userDefaults.removeObject(forKey: key)
    }
}

nonisolated final class InMemorySaveNearbyWakeupStateStore: SaveNearbyWakeupStateStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var state: SaveNearbyWakeupState

    init(initialState: SaveNearbyWakeupState = SaveNearbyWakeupState()) {
        self.state = initialState
    }

    func load() -> SaveNearbyWakeupState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func save(_ newState: SaveNearbyWakeupState) {
        lock.lock()
        defer { lock.unlock() }
        state = newState
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        state = SaveNearbyWakeupState()
    }
}

/// Pure, deterministic anti-spam and truth-verification engine for region entry events.
struct SaveNearbyWakeupStateMachine: Sendable {
    let store: any SaveNearbyWakeupStateStoring

    init(store: any SaveNearbyWakeupStateStoring = UserDefaultsSaveNearbyWakeupStateStore()) {
        self.store = store
    }

    /// Evaluates whether entering a place's fence should fire a local notification.
    /// If approved, atomically persists the fire timestamp and 7-day per-place mute.
    func evaluateEntry(
        place: Place,
        isEnabled: Bool = true,
        at now: Date = Date(),
        calendar: Calendar = .current,
        language: AppLanguage = .traditionalChinese,
        locationSpeed: CLLocationSpeed? = nil
    ) -> SaveNearbyWakeupDecision {
        guard isEnabled else {
            return .suppressedDisabled
        }
        guard place.status != .visited else {
            return .suppressedVisited
        }
        let wgs84 = place.wgs84Coordinate
        guard SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: place.latitude, longitude: place.longitude),
              SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: wgs84.latitude, longitude: wgs84.longitude) else {
            return .suppressedInvalidCoordinate
        }
        if let speed = locationSpeed,
           speed.isFinite,
           speed >= 0,
           speed > SaveNearbyWakeupPolicy.maxWalkingSpeedMetersPerSecond {
            return .suppressedFastTransit(speedMetersPerSecond: speed)
        }
        if let isOpen = place.isOpenNow(at: now, calendar: calendar), !isOpen {
            return .suppressedClosed
        }

        var muteIDs = place.savedIDs
        if let venueMuteID = SaveFriendReminderPoint.muteID(for: place) {
            muteIDs.insert(venueMuteID)
        }
        return evaluateBudget(ids: muteIDs, at: now) {
            SaveNearbyWakeupCopyBuilder.build(for: place, at: now, calendar: calendar, language: language)
        }
    }

    func evaluateBudget(ids: Set<UUID>, at now: Date, content: () -> SaveNearbyWakeupNotificationContent) -> SaveNearbyWakeupDecision {
        var state = store.load()
        state.prune(relativeTo: now)

        // 7-day per-place mute across primary ID and merged aliases (also guarantees rapid duplicate entry idempotency).
        for candidateID in ids {
            if let muteUntil = state.mutedPlacesUntil[candidateID], muteUntil > now {
                store.save(state)
                return .suppressedPerPlaceMute(until: muteUntil)
            }
        }

        // Max 1 notification per 4 hours.
        if let lastFire = state.recentFireTimestamps.last {
            let elapsed = now.timeIntervalSince(lastFire)
            if elapsed < SaveNearbyWakeupPolicy.minIntervalBetweenNotifications {
                store.save(state)
                return .suppressedCooldown4h(
                    nextEligibleAt: lastFire.addingTimeInterval(SaveNearbyWakeupPolicy.minIntervalBetweenNotifications)
                )
            }
        }

        // Max 2 notifications per rolling 24 hours.
        if state.recentFireTimestamps.count >= SaveNearbyWakeupPolicy.maxNotificationsPer24Hours {
            store.save(state)
            return .suppressedDailyCap(count: state.recentFireTimestamps.count)
        }

        state.recentFireTimestamps.append(now)
        let muteExpiry = now.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration)
        for candidateID in ids {
            state.mutedPlacesUntil[candidateID] = muteExpiry
        }
        store.save(state)
        return .notify(content())
    }

    func mutePlace(_ placeID: UUID, aliases: [UUID] = [], at now: Date = Date()) {
        var state = store.load()
        state.prune(relativeTo: now)
        let muteExpiry = now.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration)
        state.mutedPlacesUntil[placeID] = muteExpiry
        for alias in aliases {
            state.mutedPlacesUntil[alias] = muteExpiry
        }
        store.save(state)
    }

    func reset() {
        store.clear()
    }
}

// MARK: - Lightweight On-Device Place Snapshot for Background Wakeups

/// Persists only the minimal on-device snapshot needed when iOS wakes the app in the
/// background for `didEnterRegion` before SwiftUI views mount. Cleared on sign-out / account switch.
private nonisolated struct SaveNearbyWakeupPlaceSnapshotStore {
    private let userDefaults: UserDefaults
    private let snapshotKey = "savvy.nearbyWakeup.placesSnapshot.v1"
    private let ownerKey = "savvy.nearbyWakeup.ownerID.v1"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func save(places: [Place], ownerID: String?) {
        let unvisited = places.filter {
            $0.status != .visited
                && SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
        }
        guard let data = try? JSONEncoder().encode(unvisited) else { return }
        userDefaults.set(data, forKey: snapshotKey)
        if let ownerID {
            userDefaults.set(ownerID, forKey: ownerKey)
        }
    }

    func loadPlaces() -> [Place] {
        guard let data = userDefaults.data(forKey: snapshotKey),
              let places = try? JSONDecoder().decode([Place].self, from: data) else {
            return []
        }
        return places
    }

    func loadOwnerID() -> String? {
        userDefaults.string(forKey: ownerKey)
    }

    func clear() {
        userDefaults.removeObject(forKey: snapshotKey)
        userDefaults.removeObject(forKey: ownerKey)
    }
}

// MARK: - Platform Adapters (Testable Protocol Boundaries)

@MainActor
protocol SaveGeofenceRegionMonitoring: AnyObject {
    var monitoredRegions: Set<CLRegion> { get }
    var isCircularRegionMonitoringAvailable: Bool { get }
    var lastKnownLocation: CLLocation? { get }
    func startMonitoring(for region: CLRegion)
    func stopMonitoring(for region: CLRegion)
    func startMonitoringSignificantLocationChanges()
    func stopMonitoringSignificantLocationChanges()
}

@MainActor
protocol SaveWakeupNotificationScheduling: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func schedule(_ content: SaveNearbyWakeupNotificationContent) async throws
}

@MainActor
private final class SystemGeofenceMonitorAdapter: SaveGeofenceRegionMonitoring {
    let manager: CLLocationManager

    init(manager: CLLocationManager) {
        self.manager = manager
    }

    var monitoredRegions: Set<CLRegion> {
        manager.monitoredRegions
    }

    var isCircularRegionMonitoringAvailable: Bool {
        CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    }

    var lastKnownLocation: CLLocation? {
        manager.location
    }

    func startMonitoring(for region: CLRegion) {
        manager.startMonitoring(for: region)
    }

    func stopMonitoring(for region: CLRegion) {
        manager.stopMonitoring(for: region)
    }

    func startMonitoringSignificantLocationChanges() {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        manager.startMonitoringSignificantLocationChanges()
    }

    func stopMonitoringSignificantLocationChanges() {
        manager.stopMonitoringSignificantLocationChanges()
    }
}

private struct SystemWakeupNotificationScheduler: SaveWakeupNotificationScheduling {
    func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    func schedule(_ content: SaveNearbyWakeupNotificationContent) async throws {
        let mutable = UNMutableNotificationContent()
        mutable.title = content.title
        mutable.body = content.body
        mutable.sound = .default
        mutable.userInfo = content.payload.userInfo

        let request = UNNotificationRequest(
            identifier: content.identifier,
            content: mutable,
            trigger: nil
        )
        try await UNUserNotificationCenter.current().add(request)
    }
}

// MARK: - UserNotifications Delegate

@MainActor
final class SaveNearbyWakeupNotificationDelegate: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = SaveNearbyWakeupNotificationDelegate()
    private var isInstalled = false

    func install() {
        guard !isInstalled else { return }
        isInstalled = true
        let center = UNUserNotificationCenter.current()
        // Never overwrite an already-installed SaveAppDelegate (which routes both
        // nearby wakeup payloads and async-job APNs payloads).
        if center.delegate == nil {
            center.delegate = self
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard SaveNearbyWakeupPayload(userInfo: notification.request.content.userInfo) != nil else {
            return []
        }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        SaveNearbyWakeupManager.shared.handleNotificationTap(
            userInfo: response.notification.request.content.userInfo
        )
    }
}

// MARK: - Opt-In Copy Helpers

nonisolated enum SaveNearbyWakeupCopy {
    static func toggleTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Nearby saved reminders",
            traditionalChinese: "路過收藏提醒",
            simplifiedChinese: "路过收藏提醒",
            japanese: "近くの保存スポット通知",
            korean: "근처 저장 장소 알림"
        )
    }

    static func toggleDetail(
        enabled: Bool,
        isEligible: Bool,
        authorizationStatus: CLAuthorizationStatus,
        notificationAuthorizationStatus: UNAuthorizationStatus = .notDetermined,
        language: AppLanguage
    ) -> String {
        if !isEligible {
            return language.localized(
                english: "Save at least 2 places to turn on on-device nearby reminders.",
                traditionalChinese: "收藏至少 2 個地點即可開啟本機路過提醒。",
                simplifiedChinese: "收藏至少 2 个地点即可开启本机路过提醒。",
                japanese: "2件以上保存すると、端末内での近くのリマインダーを有効にできます。",
                korean: "장소를 2곳 이상 저장하면 기기 내 근처 알림을 켤 수 있어요."
            )
        }
        if notificationAuthorizationStatus == .denied {
            return language.localized(
                english: "Notifications are off in iOS Settings. Allow notifications to receive nearby reminders.",
                traditionalChinese: "iOS 通知權限未開啟。請在設定中允許通知以接收路過提醒。",
                simplifiedChinese: "iOS 通知权限未开启。请在设置中允许通知以接收路过提醒。",
                japanese: "iOS設定で通知がオフです。近くのリマインダーを受け取るには通知を許可してください。",
                korean: "iOS 설정에서 알림이 꺼져 있어요. 근처 알림을 받으려면 설정에서 알림을 허용해 주세요."
            )
        }
        if enabled {
            switch authorizationStatus {
            case .denied, .restricted:
                return language.localized(
                    english: "Location is off in iOS Settings. Allow Always location to receive nearby reminders.",
                    traditionalChinese: "iOS 定位權限未開啟。請在設定中允許「永遠」取用位置以接收提醒。",
                    simplifiedChinese: "iOS 定位权限未开启。请在设置中允许“始终”访问位置以接收提醒。",
                    japanese: "iOS設定で位置情報がオフです。通知を受け取るには「常に」を許可してください。",
                    korean: "iOS 설정에서 위치가 꺼져 있어요. 알림을 받으려면 위치 권한을 '항상'으로 허용해 주세요."
                )
            case .authorizedWhenInUse:
                return language.localized(
                    english: "Checks saved places on-device only (never uploaded). Allow Always location in Settings for background reminders.",
                    traditionalChinese: "僅在本機比對收藏地點（絕不上傳背景定位）。若要在背景接收提醒，請在設定允許「永遠」。",
                    simplifiedChinese: "仅在本机比对收藏地点（绝不上传后台定位）。若要在后台接收提醒，请在设置允许“始终”。",
                    japanese: "端末内のみで判定（背景位置は送信しません）。バックグラウンド通知には設定で「常に」を許可してください。",
                    korean: "기기 내에서만 확인하며 백그라운드 위치는 전송되지 않아요. 백그라운드 알림은 설정에서 '항상'을 허용해 주세요."
                )
            default:
                return language.localized(
                    english: "Checks open saved spots within 200m on-device (max 2/day). Background location is never uploaded.",
                    traditionalChinese: "僅在本機比對 200m 內營業中的收藏地點（每日最多 2 則），絕不上傳背景定位。",
                    simplifiedChinese: "仅在本机比对 200m 内营业中的收藏地点（每日最多 2 条），绝不上传后台定位。",
                    japanese: "200m以内の営業中の保存スポットを端末内のみで確認（1日最大2回）。位置情報は送信しません。",
                    korean: "200m 이내 영업 중인 저장 장소만 기기 내에서 확인(하루 최대 2회). 백그라운드 위치는 전송되지 않아요."
                )
            }
        }
        return language.localized(
            english: "Optional: remind me when an open saved place is within 200m. Checked on-device only, never uploaded.",
            traditionalChinese: "選用功能：路過 200m 內營業中的收藏地點時提醒。僅在本機檢查，絕不上傳背景定位。",
            simplifiedChinese: "可选功能：路过 200m 内营业中的收藏地点时提醒。仅在本机检查，绝不上传后台定位。",
            japanese: "任意機能：200m以内に営業中の保存スポットがある時に通知。端末内のみで判定し送信しません。",
            korean: "선택 기능: 200m 이내 영업 중인 저장 장소를 지날 때 알림. 기기 내에서만 확인하며 전송하지 않아요."
        )
    }

    static func openSettingsLabel(language: AppLanguage) -> String {
        language.localized(
            english: "Open iOS Settings",
            traditionalChinese: "前往 iOS 設定",
            simplifiedChinese: "前往 iOS 设置",
            japanese: "iOS設定を開く",
            korean: "iOS 설정 열기"
        )
    }

    static func proactivePromptTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Remind you near saved spots?",
            traditionalChinese: "路過收藏地點時提醒你？",
            simplifiedChinese: "路过收藏地点时提醒你？",
            japanese: "保存スポットの近くで通知しますか？",
            korean: "저장한 장소 근처에서 알려드릴까요?"
        )
    }

    static func proactivePromptMessage(language: AppLanguage) -> String {
        language.localized(
            english: "Get a gentle heads-up when an open saved place is within 200m (max 2/day). Checked on-device only — background location is never uploaded.",
            traditionalChinese: "路過 200m 內營業中的收藏地點時提醒你（每日最多 2 則）。僅在本機比對，絕不上傳背景定位。",
            simplifiedChinese: "路过 200m 内营业中的收藏地点时提醒你（每日最多 2 条）。仅在本机比对，绝不上传后台定位。",
            japanese: "200m以内に営業中の保存スポットがある時に通知します（1日最大2回）。端末内のみで判定し、位置情報は送信しません。",
            korean: "200m 이내 영업 중인 저장 장소를 지날 때 알려드려요(하루 최대 2회). 기기 내에서만 확인하며 위치 정보는 전송되지 않아요."
        )
    }

    static func proactivePromptEnableButton(language: AppLanguage) -> String {
        language.localized(
            english: "Turn On Reminders",
            traditionalChinese: "開啟提醒",
            simplifiedChinese: "开启提醒",
            japanese: "通知をオンにする",
            korean: "알림 켜기"
        )
    }

    static func proactivePromptDismissButton(language: AppLanguage) -> String {
        language.localized(
            english: "Not Now",
            traditionalChinese: "先不用",
            simplifiedChinese: "暂不",
            japanese: "今はしない",
            korean: "나중에"
        )
    }
}

// MARK: - CLLocationManager Coordinator

@MainActor
final class SaveNearbyWakeupManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = SaveNearbyWakeupManager()

    nonisolated static let enabledDefaultsKey = "savvy.nearbyWakeup.enabled.v1"
    nonisolated static let radiusDefaultsKey = "savvy.nearbyWakeup.radiusMeters.v1"
    nonisolated static let proactivePromptRespondedDefaultsKey = "savvy.nearbyWakeup.proactivePromptResponded.v1"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var monitoredPlaceCount: Int = 0
    @Published private(set) var notificationAuthorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var blockedByDeniedNotifications: Bool = false
    @Published private(set) var pendingOpenedPlaceID: UUID?
    @Published private(set) var pendingFriendToken: UUID?
    @Published private(set) var friendRefreshFailed = false
    @Published private var friendConsent: String?
    private let friendOwner: @MainActor () -> String?
    private let friendSource: @MainActor (String) async throws -> [SaveFriendReminderPoint]
    private let requestFriendLocation: @MainActor () -> Void
    private var friendRevision: UInt64 = 0
    private var evaluatingFriendEntry: UInt64?
    private var changingFriendAudience: UUID?
    private enum FriendLoadState {
        case unloaded
        case loaded
        case failedTransient
        case revoked
    }

    private var friendPoints: [SaveFriendReminderPoint] = []
    private var friendGeoPoints: [SaveNearbyWakeupGeoPoint] = []
    private var friendMuteIDsByToken: [UUID: UUID] = [:]
    private var friendLoadState: FriendLoadState = .unloaded
    @Published private(set) var isProactivePromptPresented: Bool = false

    private let userDefaults: UserDefaults
    private let stateMachine: SaveNearbyWakeupStateMachine
    private let snapshotStore: SaveNearbyWakeupPlaceSnapshotStore
    private let locationManager: CLLocationManager?
    private let monitor: any SaveGeofenceRegionMonitoring
    private let notificationScheduler: any SaveWakeupNotificationScheduling
    private let nowProvider: () -> Date
    private let calendarProvider: () -> Calendar
    private let languageProvider: () -> AppLanguage
    private let automatedTestProvider: () -> Bool
    private let locationAuthorizationStatusProvider: () -> CLAuthorizationStatus
    private let onProactivePromptQueued: () -> Void

    private var cachedPlacesByID: [UUID: Place] = [:]
    private var cachedGeoPoints: [SaveNearbyWakeupGeoPoint] = []
    private var lastAnchorCoordinate: CLLocationCoordinate2D?
    private var activeOwnerID: String?
    private var optInGeneration: UInt64 = 0
    private var pendingProactivePromptSavedCount: Int?
    private var isEvaluatingProactivePrompt = false

    var hasRespondedToProactivePrompt: Bool {
        userDefaults.bool(forKey: Self.proactivePromptRespondedDefaultsKey)
    }

    var hasPendingProactivePrompt: Bool {
        pendingProactivePromptSavedCount != nil
    }

    var hasPendingOrPresentedProactivePrompt: Bool {
        isProactivePromptPresented || hasPendingProactivePrompt
    }

    var fenceRadiusMeters: CLLocationDistance {
        get {
            let stored = userDefaults.double(forKey: Self.radiusDefaultsKey)
            return stored > 0
                ? SaveNearbyWakeupPolicy.clampedFenceRadius(stored)
                : SaveNearbyWakeupPolicy.defaultFenceRadiusMeters
        }
        set {
            let clamped = SaveNearbyWakeupPolicy.clampedFenceRadius(newValue)
            userDefaults.set(clamped, forKey: Self.radiusDefaultsKey)
            if monitorsEither {
                refreshMonitoredRegionsIfPossible()
            }
        }
    }

    convenience override init() {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = true
        let adapter = SystemGeofenceMonitorAdapter(manager: manager)
        self.init(
            userDefaults: .standard,
            stateStore: UserDefaultsSaveNearbyWakeupStateStore(userDefaults: .standard),
            locationManager: manager,
            monitor: adapter,
            notificationScheduler: SystemWakeupNotificationScheduler()
        )
    }

    init(
        userDefaults: UserDefaults,
        stateStore: any SaveNearbyWakeupStateStoring,
        locationManager: CLLocationManager? = nil,
        monitor: any SaveGeofenceRegionMonitoring,
        notificationScheduler: any SaveWakeupNotificationScheduling,
        friendOwner: @escaping @MainActor () -> String? = {
            let auth = PrivyAuthService.shared
            return auth.isReviewerDemo ? nil : auth.currentUserId
        },
        friendSource: @escaping @MainActor (String) async throws -> [SaveFriendReminderPoint] = {
            try await SaveFriendReminderPage.load(owner: $0)
        },
        requestFriendLocation: @escaping @MainActor () -> Void = { LocationService.shared.requestAlwaysAfterOptIn() },
        nowProvider: @escaping () -> Date = Date.init,
        calendarProvider: @escaping () -> Calendar = { .current },
        languageProvider: @escaping () -> AppLanguage = { SaveNearbyWakeupManager.resolveCurrentLanguage() },
        automatedTestProvider: @escaping () -> Bool = {
            let args = ProcessInfo.processInfo.arguments
            let env = ProcessInfo.processInfo.environment
            return args.contains(where: { $0.hasPrefix("--uitest") })
                || env["XCTestConfigurationFilePath"] != nil
        },
        locationAuthorizationStatusProvider: @escaping () -> CLAuthorizationStatus = {
            LocationService.shared.authorizationStatus
        },
        onProactivePromptQueued: @escaping () -> Void = {
            SaveAppStoreReviewPrompt.shared.cancelPendingRequest()
        }
    ) {
        self.userDefaults = userDefaults
        self.stateMachine = SaveNearbyWakeupStateMachine(store: stateStore)
        self.snapshotStore = SaveNearbyWakeupPlaceSnapshotStore(userDefaults: userDefaults)
        self.locationManager = locationManager
        self.monitor = monitor
        self.notificationScheduler = notificationScheduler
        self.friendConsent = userDefaults.string(forKey: Self.friendConsentKey)
        self.friendOwner = friendOwner
        self.friendSource = friendSource
        self.requestFriendLocation = requestFriendLocation
        self.nowProvider = nowProvider
        self.calendarProvider = calendarProvider
        self.languageProvider = languageProvider
        self.automatedTestProvider = automatedTestProvider
        self.locationAuthorizationStatusProvider = locationAuthorizationStatusProvider
        self.onProactivePromptQueued = onProactivePromptQueued
        self.isEnabled = userDefaults.bool(forKey: Self.enabledDefaultsKey)
        super.init()
        locationManager?.delegate = self

        let restoredPlaces = snapshotStore.loadPlaces()
        if !restoredPlaces.isEmpty {
            updatePlaceCache(restoredPlaces)
        }
    }

    // MARK: - Opt-In Controls

    func refreshNotificationAuthorizationStatus() async {
        let status = await notificationScheduler.authorizationStatus()
        notificationAuthorizationStatus = status
        if status == .denied {
            if isEnabled {
                blockedByDeniedNotifications = true
            }
        } else {
            blockedByDeniedNotifications = false
        }
    }

    /// Explicitly turns nearby reminders ON or OFF from Settings/Profile.
    /// NEVER called on cold launch; requires >= 2 saved places before requesting permissions.
    @discardableResult
    func setEnabled(
        _ enabled: Bool,
        places: [Place],
        ownerID: String? = nil,
        currentLocation: CLLocation? = nil
    ) async -> Bool {
        if enabled, let ownerID, let previous = activeOwnerID ?? snapshotStore.loadOwnerID(), previous != ownerID {
            handleAccountChange(currentUserId: ownerID)
        }
        optInGeneration &+= 1
        let generation = optInGeneration

        if !enabled {
            isEnabled = false
            blockedByDeniedNotifications = false
            pendingProactivePromptSavedCount = nil
            isProactivePromptPresented = false
            userDefaults.set(true, forKey: Self.proactivePromptRespondedDefaultsKey)
            userDefaults.set(false, forKey: Self.enabledDefaultsKey)
            rebuildFriendGeoPoints()
            refreshMonitoredRegionsIfPossible()
            return false
        }

        guard SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: places.count) else {
            isEnabled = false
            blockedByDeniedNotifications = false
            userDefaults.set(false, forKey: Self.enabledDefaultsKey)
            rebuildFriendGeoPoints()
            refreshMonitoredRegionsIfPossible()
            return false
        }

        pendingProactivePromptSavedCount = nil
        isProactivePromptPresented = false
        userDefaults.set(true, forKey: Self.proactivePromptRespondedDefaultsKey)

        if let ownerID { activeOwnerID = ownerID }

        let grantedNotifications = await notificationScheduler.requestAuthorization()
        let status = await notificationScheduler.authorizationStatus()

        guard generation == optInGeneration else {
            return false
        }
        notificationAuthorizationStatus = status

        guard grantedNotifications && status != .denied else {
            isEnabled = false
            blockedByDeniedNotifications = true
            userDefaults.set(false, forKey: Self.enabledDefaultsKey)
            rebuildFriendGeoPoints()
            refreshMonitoredRegionsIfPossible()
            return false
        }

        blockedByDeniedNotifications = false
        _ = LocationService.shared.requestAlwaysAuthorizationIfEligible(savedPlacesCount: places.count)

        isEnabled = true
        userDefaults.set(true, forKey: Self.enabledDefaultsKey)
        syncMonitoredPlaces(places, ownerID: ownerID, anchorLocation: currentLocation)
        return true
    }

    // MARK: - Explicit friend recommendations

    private static let friendConsentKey = "savvy.nearbyWakeup.friendConsent.v1"

    private func consentID(_ owner: String) -> String {
        SaveRecipientPlaceIdentity.id(source: "friend-alerts", ownerSubject: owner).uuidString
    }

    func friendRemindersEnabled(for owner: String) -> Bool {
        !owner.isEmpty && friendOwner() == owner && friendConsent == consentID(owner)
    }

    func needsFriendPermissions(for owner: String) -> Bool {
        notificationAuthorizationStatus == .denied ||
            (friendRemindersEnabled(for: owner) && locationAuthorizationStatusProvider() != .authorizedAlways)
    }

    private var monitorsFriends: Bool {
        guard changingFriendAudience == nil, friendConsent != nil, let owner = friendOwner() else { return false }
        return friendRemindersEnabled(for: owner) && locationAuthorizationStatusProvider() == .authorizedAlways
            && notificationAuthorizationStatus != .denied
    }

    private var monitorsEither: Bool { isEnabled || monitorsFriends }

    private var needsFriendRecoveryRefresh: Bool {
        monitorsFriends && (friendLoadState == .unloaded || friendLoadState == .failedTransient)
    }

    private var preservesUnloadedFriendFences: Bool {
        monitorsFriends && friendLoadState == .unloaded
    }

    private static func isRevokedFriendAccessError(_ error: Error) -> Bool {
        guard let supabaseError = error as? SupabaseError else { return false }
        switch supabaseError {
        case .notAuthenticated:
            return true
        case .apiError(let statusCode, _):
            return statusCode == 401 || statusCode == 403
        default:
            return false
        }
    }

    private func clearFriendReminders() {
        friendRevision &+= 1
        friendConsent = nil
        userDefaults.removeObject(forKey: Self.friendConsentKey)
        pendingFriendToken = nil
        friendMuteIDsByToken = [:]
        friendPoints = []
        friendGeoPoints = []
        friendRefreshFailed = false
        friendLoadState = .unloaded
    }

    /// Only invoked by the Friends toggle. No personal save-count requirement.
    func setFriendReminders(_ enabled: Bool, owner: String) async {
        guard !owner.isEmpty, friendOwner() == owner else { return }
        if !enabled {
            clearFriendReminders()
            refreshMonitoredRegionsIfPossible()
            return
        }
        if let prior = activeOwnerID ?? snapshotStore.loadOwnerID(), prior != owner {
            handleAccountChange(currentUserId: owner)
        }
        activeOwnerID = owner
        friendRevision &+= 1
        let ticket = friendRevision
        let granted = await notificationScheduler.requestAuthorization()
        let status = await notificationScheduler.authorizationStatus()
        guard ticket == friendRevision, friendOwner() == owner, !Task.isCancelled else { return }
        notificationAuthorizationStatus = status
        guard granted && (status == .authorized || status == .provisional) else {
            clearFriendReminders()
            refreshMonitoredRegionsIfPossible()
            return
        }
        friendConsent = consentID(owner)
        userDefaults.set(friendConsent, forKey: Self.friendConsentKey)
        requestFriendLocation()
        await refreshFriendReminders()
    }

    /// Invalidate a crossing before an unfollow can reach the server. Re-read
    /// after either result because an interrupted write may have succeeded.
    func updateFriendAudience(owner: String, _ change: @MainActor () async throws -> Void) async throws {
        guard !owner.isEmpty, owner == friendOwner(), changingFriendAudience == nil else { throw CancellationError() }
        let mutation = UUID()
        changingFriendAudience = mutation
        friendRevision &+= 1
        pendingFriendToken = nil
        friendPoints = []
        friendLoadState = .loaded
        rebuildFriendGeoPoints()
        refreshMonitoredRegionsIfPossible()
        let result: Result<Void, Error>
        do { result = .success(try await change()) }
        catch { result = .failure(error) }
        guard changingFriendAudience == mutation else { throw CancellationError() }
        changingFriendAudience = nil
        if owner == friendOwner() { await refreshFriendReminders() }
        try result.get()
    }

    /// Fetch the same set for every location. Reject partial pages and revoked
    /// access. Nothing from this response goes in the personal place snapshot.
    @discardableResult
    func refreshFriendReminders(forEntry: Bool = false) async -> Bool {
        // A foreground read may not cancel a crossing. A newer consent or
        // audience revision must supersede the crossing even if its fetch stalls.
        guard changingFriendAudience == nil, evaluatingFriendEntry != friendRevision,
              friendConsent != nil, let owner = friendOwner(), friendRemindersEnabled(for: owner) else { return false }
        friendRevision &+= 1
        let ticket = friendRevision
        if forEntry { evaluatingFriendEntry = ticket }
        defer { if evaluatingFriendEntry == ticket { evaluatingFriendEntry = nil } }
        let status = await notificationScheduler.authorizationStatus()
        guard ticket == friendRevision, friendRemindersEnabled(for: owner) else { return false }
        notificationAuthorizationStatus = status
        guard monitorsFriends, status == .authorized || status == .provisional else {
            friendPoints = []
            friendRefreshFailed = false
            friendLoadState = .revoked
            rebuildFriendGeoPoints()
            refreshMonitoredRegionsIfPossible()
            return false
        }
        do {
            let points = try await friendSource(owner)
            guard ticket == friendRevision, monitorsFriends, friendRemindersEnabled(for: owner),
                  !Task.isCancelled else { return false }
            friendPoints = points
            friendRefreshFailed = false
            friendLoadState = .loaded
        } catch {
            if Task.isCancelled { return false }
            guard ticket == friendRevision, friendRemindersEnabled(for: owner) else { return false }
            if Self.isRevokedFriendAccessError(error) {
                friendPoints = []
                friendLoadState = .revoked
            } else if friendLoadState != .unloaded {
                // Retain last-known monitoring geometry (or OS friend fences while
                // `.unloaded` after cold launch) so future crossings or SLC wakeups
                // can retry once connectivity returns. Notifications still require
                // a fresh successful fetch before firing.
                friendLoadState = .failedTransient
            }
            friendRefreshFailed = true
        }
        rebuildFriendGeoPoints()
        refreshMonitoredRegionsIfPossible()
        return !friendRefreshFailed
    }

    private func rebuildFriendGeoPoints() {
        friendGeoPoints = []
        friendMuteIDsByToken = [:]
        guard !friendPoints.isEmpty, let owner = friendOwner(), monitorsFriends else { return }
        var excluded = Set<String>()
        for place in cachedPlacesByID.values where isEnabled || place.status == .visited {
            if let key = SaveFriendReminderPoint.key(place) { excluded.insert(key) }
        }
        for point in friendPoints {
            guard let key = point.venueKey, !excluded.contains(key), let geo = point.geoPoint(owner: owner),
                  cachedPlacesByID[geo.placeID] == nil else { continue }
            excluded.insert(key)
            friendMuteIDsByToken[geo.placeID] = SaveFriendReminderPoint.muteID(key: key)
            friendGeoPoints.append(geo)
        }
    }

    private func processFriendEntry(_ token: UUID, speed: CLLocationSpeed?) async -> SaveNearbyWakeupDecision {
        guard monitorsFriends, let owner = friendOwner() else { return .suppressedDisabled }
        if let speed, speed.isFinite, speed > SaveNearbyWakeupPolicy.maxWalkingSpeedMetersPerSecond {
            return .suppressedFastTransit(speedMetersPerSecond: speed)
        }
        guard await refreshFriendReminders(forEntry: true), monitorsFriends, friendRemindersEnabled(for: owner),
              let venueMuteID = friendMuteIDsByToken[token] else { return .suppressedDisabled }
        let decision = stateMachine.evaluateBudget(ids: [token, venueMuteID], at: nowProvider()) {
            SaveNearbyWakeupCopyBuilder.friend(token: token, language: languageProvider())
        }
        if case .notify(let content) = decision { try? await notificationScheduler.schedule(content) }
        return decision
    }

    func consumeFriendReminder(owner: String) -> UUID? {
        guard friendRemindersEnabled(for: owner) else { return nil }
        defer { pendingFriendToken = nil }
        return pendingFriendToken
    }

    // MARK: - Proactive 3-Place Alert Prompt

    @discardableResult
    func queueProactivePromptIfEligible(
        savedPlacesCount: Int,
        isReviewerDemo: Bool = false
    ) -> SaveNearbyWakeupProactivePromptDecision {
        let decision = SaveNearbyWakeupPolicy.evaluateProactivePrompt(
            savedPlacesCount: savedPlacesCount,
            isEnabled: isEnabled,
            hasResponded: hasRespondedToProactivePrompt,
            notificationAuthorizationStatus: notificationAuthorizationStatus,
            locationAuthorizationStatus: locationAuthorizationStatusProvider(),
            isReviewerDemo: isReviewerDemo,
            isAutomatedTestRun: automatedTestProvider()
        )
        if decision == .eligible {
            pendingProactivePromptSavedCount = max(pendingProactivePromptSavedCount ?? 0, savedPlacesCount)
            onProactivePromptQueued()
        }
        return decision
    }

    @discardableResult
    func presentPendingProactivePromptIfReady(
        savedPlacesCount: Int,
        isReviewerDemo: Bool = false,
        canPresentNow: () -> Bool
    ) async -> SaveNearbyWakeupProactivePromptDecision {
        guard pendingProactivePromptSavedCount != nil else {
            return .noPendingPrompt
        }
        guard !isProactivePromptPresented, !isEvaluatingProactivePrompt, canPresentNow() else {
            return .deferredUntilChromeClears
        }

        let startGeneration = optInGeneration
        isEvaluatingProactivePrompt = true
        defer { isEvaluatingProactivePrompt = false }

        await refreshNotificationAuthorizationStatus()

        guard startGeneration == optInGeneration,
              pendingProactivePromptSavedCount != nil,
              !isProactivePromptPresented else {
            return hasRespondedToProactivePrompt ? .ineligibleAlreadyResponded : .noPendingPrompt
        }
        guard canPresentNow() else {
            return .deferredUntilChromeClears
        }

        let decision = SaveNearbyWakeupPolicy.evaluateProactivePrompt(
            savedPlacesCount: savedPlacesCount,
            isEnabled: isEnabled,
            hasResponded: hasRespondedToProactivePrompt,
            notificationAuthorizationStatus: notificationAuthorizationStatus,
            locationAuthorizationStatus: locationAuthorizationStatusProvider(),
            isReviewerDemo: isReviewerDemo,
            isAutomatedTestRun: automatedTestProvider()
        )
        pendingProactivePromptSavedCount = nil
        if decision == .eligible {
            isProactivePromptPresented = true
        }
        return decision
    }

    func dismissProactivePrompt() {
        isProactivePromptPresented = false
        pendingProactivePromptSavedCount = nil
        userDefaults.set(true, forKey: Self.proactivePromptRespondedDefaultsKey)
    }

    @discardableResult
    func acceptProactivePrompt(
        places: [Place],
        ownerID: String? = nil,
        currentLocation: CLLocation? = nil
    ) async -> Bool {
        isProactivePromptPresented = false
        pendingProactivePromptSavedCount = nil
        userDefaults.set(true, forKey: Self.proactivePromptRespondedDefaultsKey)
        return await setEnabled(
            true,
            places: places,
            ownerID: ownerID,
            currentLocation: currentLocation
        )
    }

    // MARK: - Sync & Fence Rotation

    func syncMonitoredPlaces(
        _ places: [Place],
        ownerID: String? = nil,
        anchorLocation: CLLocation? = nil
    ) {
        // Mute any place that transitioned to `.visited`.
        let now = nowProvider()
        for place in places where place.status == .visited {
            if cachedPlacesByID[place.id]?.status != .visited {
                var aliases = place.mergedPlaceIDs ?? []
                if let venueMuteID = SaveFriendReminderPoint.muteID(for: place) {
                    aliases.append(venueMuteID)
                }
                stateMachine.mutePlace(place.id, aliases: aliases, at: now)
            }
        }

        if let ownerID {
            if let previous = activeOwnerID ?? snapshotStore.loadOwnerID(), previous != ownerID {
                handleAccountChange(currentUserId: ownerID)
            }
            activeOwnerID = ownerID
        }
        updatePlaceCache(places)
        if isEnabled {
            snapshotStore.save(places: places, ownerID: ownerID)
        }
        if monitorsEither {
            if let anchorLocation,
               SaveNearbyWakeupPolicy.hasValidCoordinate(
                   latitude: anchorLocation.coordinate.latitude,
                   longitude: anchorLocation.coordinate.longitude
               ) {
                lastAnchorCoordinate = anchorLocation.coordinate
            }
            refreshMonitoredRegionsIfPossible()
        } else {
            stopAllMonitoring()
        }
    }

    func handleAccountChange(currentUserId: String?) {
        optInGeneration &+= 1
        let previousOwner = activeOwnerID ?? snapshotStore.loadOwnerID()
        let friendOwnerMismatch = friendConsent != nil && currentUserId.map(consentID) != friendConsent
        let didSwitchOrSignOut = currentUserId == nil
            || (previousOwner != nil && previousOwner != currentUserId)
            || friendOwnerMismatch
        activeOwnerID = currentUserId
        friendRevision &+= 1
        if didSwitchOrSignOut {
            clearFriendReminders()
        }
        guard didSwitchOrSignOut else { return }
        changingFriendAudience = nil
        pendingOpenedPlaceID = nil
        blockedByDeniedNotifications = false
        pendingProactivePromptSavedCount = nil
        isProactivePromptPresented = false
        cachedPlacesByID = [:]
        cachedGeoPoints = []
        lastAnchorCoordinate = nil
        snapshotStore.clear()
        stateMachine.reset()
        stopAllMonitoring()
    }

    func handleLocationAuthorizationChanged(_ status: CLAuthorizationStatus) {
        switch status {
        case .denied, .restricted:
            friendRevision &+= 1
            friendPoints = []
            friendRefreshFailed = false
            friendLoadState = .revoked
            rebuildFriendGeoPoints()
            stopAllMonitoring()
        case .authorizedAlways, .authorizedWhenInUse:
            if monitorsFriends {
                Task { await refreshFriendReminders() }
            } else {
                refreshMonitoredRegionsIfPossible()
            }
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    @discardableResult
    func refreshMonitoredRegionsIfPossible(anchorOverride: CLLocationCoordinate2D? = nil) -> SaveNearbyWakeupFencePlan {
        guard monitorsEither, monitor.isCircularRegionMonitoringAvailable else {
            stopAllMonitoring()
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }

        if let anchorOverride,
           SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: anchorOverride.latitude, longitude: anchorOverride.longitude) {
            lastAnchorCoordinate = anchorOverride
        }

        var points = isEnabled ? cachedGeoPoints : []
        if monitorsFriends { points.append(contentsOf: friendGeoPoints) }
        let resolvedAnchor = anchorOverride
            ?? monitor.lastKnownLocation?.coordinate
            ?? LocationService.shared.currentLocation?.coordinate
            ?? lastAnchorCoordinate
            ?? points.first.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }

        guard let anchor = resolvedAnchor,
              SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: anchor.latitude, longitude: anchor.longitude) else {
            if preservesUnloadedFriendFences {
                monitor.startMonitoringSignificantLocationChanges()
            } else {
                stopOwnedRegions()
                if needsFriendRecoveryRefresh {
                    monitor.startMonitoringSignificantLocationChanges()
                } else {
                    monitor.stopMonitoringSignificantLocationChanges()
                }
            }
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }

        let plan = SaveNearbyWakeupFencePlanner.planFences(
            points: points,
            anchor: anchor,
            friendTokens: monitorsFriends ? Set(friendMuteIDsByToken.keys) : [],
            radiusMeters: fenceRadiusMeters
        )

        applyFencePlan(plan)
        return plan
    }

    private func applyFencePlan(_ plan: SaveNearbyWakeupFencePlan) {
        let desiredRegions = plan.makeCircularRegions()
        let desiredByID = Dictionary(uniqueKeysWithValues: desiredRegions.map { ($0.identifier, $0) })

        let existingOwned = monitor.monitoredRegions
            .filter { SaveNearbyWakeupPolicy.isOwnedRegionIdentifier($0.identifier) }
            .sorted { $0.identifier < $1.identifier }
        let preserveFriendRegions = preservesUnloadedFriendFences
        let maxPreservedFriends = max(0, SaveNearbyWakeupPolicy.maxPlaceRegions - plan.placeFences.count)
        var keptIDs = Set<String>()
        var preservedFriendCount = 0

        for existing in existingOwned {
            if preserveFriendRegions, SaveNearbyWakeupPolicy.friendID(existing.identifier) != nil {
                if preservedFriendCount < maxPreservedFriends {
                    keptIDs.insert(existing.identifier)
                    preservedFriendCount += 1
                } else {
                    monitor.stopMonitoring(for: existing)
                }
                continue
            }
            if preserveFriendRegions,
               existing.identifier == SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier,
               desiredByID[existing.identifier] == nil {
                if preservedFriendCount > 0 {
                    keptIDs.insert(existing.identifier)
                } else {
                    monitor.stopMonitoring(for: existing)
                }
                continue
            }
            guard let desired = desiredByID[existing.identifier] else {
                monitor.stopMonitoring(for: existing)
                continue
            }
            if let existingCircular = existing as? CLCircularRegion,
               abs(existingCircular.center.latitude - desired.center.latitude) < 1e-6,
               abs(existingCircular.center.longitude - desired.center.longitude) < 1e-6,
               abs(existingCircular.radius - desired.radius) < 1.0,
               existingCircular.notifyOnEntry == desired.notifyOnEntry,
               existingCircular.notifyOnExit == desired.notifyOnExit {
                keptIDs.insert(existing.identifier)
            } else {
                monitor.stopMonitoring(for: existing)
            }
        }

        for desired in desiredRegions where !keptIDs.contains(desired.identifier) {
            monitor.startMonitoring(for: desired)
        }

        monitoredPlaceCount = plan.placeFences.count + preservedFriendCount

        if plan.totalRegionCount > 0 || preservedFriendCount > 0 || needsFriendRecoveryRefresh {
            monitor.startMonitoringSignificantLocationChanges()
        } else {
            monitor.stopMonitoringSignificantLocationChanges()
        }
    }

    private func stopOwnedRegions() {
        for region in monitor.monitoredRegions where SaveNearbyWakeupPolicy.isOwnedRegionIdentifier(region.identifier) {
            monitor.stopMonitoring(for: region)
        }
        monitoredPlaceCount = 0
    }

    private func stopAllMonitoring() {
        stopOwnedRegions()
        monitor.stopMonitoringSignificantLocationChanges()
    }

    // MARK: - Region & Notification Events

    @discardableResult
    func processRegionEntry(
        regionIdentifier: String,
        locationSpeed: CLLocationSpeed? = nil
    ) async -> SaveNearbyWakeupDecision {
        if let token = SaveNearbyWakeupPolicy.friendID(regionIdentifier) {
            return await processFriendEntry(token, speed: locationSpeed)
        }
        guard isEnabled else { return .suppressedDisabled }
        let generation = optInGeneration
        let notifStatus = await notificationScheduler.authorizationStatus()
        guard generation == optInGeneration, isEnabled else {
            return .suppressedDisabled
        }
        notificationAuthorizationStatus = notifStatus
        guard notifStatus != .denied else {
            blockedByDeniedNotifications = true
            return .suppressedNotificationsDenied
        }
        blockedByDeniedNotifications = false
        guard let placeID = SaveNearbyWakeupPolicy.placeID(fromRegionIdentifier: regionIdentifier) else {
            return .suppressedInvalidCoordinate
        }
        guard let place = resolvePlace(byID: placeID) else {
            return .suppressedInvalidCoordinate
        }

        let decision = stateMachine.evaluateEntry(
            place: place,
            isEnabled: isEnabled,
            at: nowProvider(),
            calendar: calendarProvider(),
            language: languageProvider(),
            locationSpeed: locationSpeed
        )

        if case .notify(let content) = decision {
            try? await notificationScheduler.schedule(content)
        }
        return decision
    }

    func handleNotificationTap(userInfo: [AnyHashable: Any]) {
        guard let payload = SaveNearbyWakeupPayload(userInfo: userInfo) else { return }
        if payload.isFriend {
            guard changingFriendAudience == nil, friendConsent != nil else { return }
            pendingFriendToken = payload.placeID
            return
        }
        pendingOpenedPlaceID = payload.placeID
        NotificationCenter.default.post(
            name: SaveNearbyWakeupNotification.didTapPlace,
            object: nil,
            userInfo: payload.userInfo
        )
    }

    func consumePendingOpenedPlaceID() -> UUID? {
        guard let id = pendingOpenedPlaceID else { return nil }
        pendingOpenedPlaceID = nil
        return id
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let speed = manager.location?.speed
        let identifier = region.identifier
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.processRegionEntry(regionIdentifier: identifier, locationSpeed: speed)
        }
    }

    @discardableResult
    func handleOuterRecenterExit(
        anchorOverride: CLLocationCoordinate2D?,
        locationSpeed: CLLocationSpeed? = nil
    ) async -> SaveNearbyWakeupFencePlan {
        guard monitorsEither else {
            return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
        }
        let previouslyMonitoredIDs = Set(
            monitor.monitoredRegions.map(\.identifier)
        )
        if needsFriendRecoveryRefresh {
            await refreshFriendReminders()
            guard monitorsEither else {
                return SaveNearbyWakeupFencePlan(placeFences: [], outerRecenterFence: nil)
            }
        }
        let plan = refreshMonitoredRegionsIfPossible(anchorOverride: anchorOverride)
        guard let anchor = anchorOverride,
              SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: anchor.latitude, longitude: anchor.longitude) else {
            return plan
        }
        for fence in plan.placeFences where !previouslyMonitoredIDs.contains(fence.regionIdentifier) && fence.distanceMeters <= fence.radiusMeters {
            guard monitorsEither else { break }
            let decision = await processRegionEntry(
                regionIdentifier: fence.regionIdentifier,
                locationSpeed: locationSpeed
            )
            if case .notify = decision {
                break
            }
        }
        return plan
    }

    @discardableResult
    func handleLocationUpdate(_ location: CLLocation) async -> SaveNearbyWakeupFencePlan {
        await handleOuterRecenterExit(
            anchorOverride: location.coordinate,
            locationSpeed: location.speed
        )
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier,
              monitorsEither else { return }
        let latestCoordinate = manager.location?.coordinate ?? LocationService.shared.currentLocation?.coordinate
        let speed = manager.location?.speed
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.handleOuterRecenterExit(anchorOverride: latestCoordinate, locationSpeed: speed)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard monitorsEither, let latest = locations.last else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.handleLocationUpdate(latest)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        handleLocationAuthorizationChanged(manager.authorizationStatus)
    }

    // MARK: - Helpers

    private func updatePlaceCache(_ places: [Place]) {
        cachedGeoPoints = SaveNearbyWakeupFencePlanner.makeGeoPoints(from: places)
        var lookup: [UUID: Place] = [:]
        lookup.reserveCapacity(places.count)
        for place in places {
            for id in place.savedIDs {
                lookup[id] = place
            }
        }
        cachedPlacesByID = lookup
        rebuildFriendGeoPoints()
    }

    private func resolvePlace(byID id: UUID) -> Place? {
        if let cached = cachedPlacesByID[id] {
            return cached
        }
        let restored = snapshotStore.loadPlaces()
        if !restored.isEmpty {
            updatePlaceCache(restored)
            return cachedPlacesByID[id]
        }
        return nil
    }

    nonisolated static func resolveCurrentLanguage(userDefaults: UserDefaults = .standard) -> AppLanguage {
        if let raw = userDefaults.string(forKey: "save.appLanguage"),
           let pref = AppLanguagePreference(rawValue: raw) {
            switch pref {
            case .english: return .english
            case .traditionalChinese: return .traditionalChinese
            case .simplifiedChinese: return .simplifiedChinese
            case .japanese: return .japanese
            case .korean: return .korean
            case .system: break
            }
        }
        for preferred in Locale.preferredLanguages {
            let lower = preferred.lowercased()
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                return .traditionalChinese
            }
            if lower.hasPrefix("zh") {
                return .simplifiedChinese
            }
            if lower.hasPrefix("ja") {
                return .japanese
            }
            if lower.hasPrefix("ko") {
                return .korean
            }
            if lower.hasPrefix("en") {
                return .english
            }
        }
        return .traditionalChinese
    }
}
