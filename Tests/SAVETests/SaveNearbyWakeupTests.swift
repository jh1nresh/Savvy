import CoreLocation
import Foundation
import UserNotifications
import XCTest
@testable import SAVE

@MainActor
final class SaveNearbyWakeupTests: XCTestCase {

    // MARK: - Fixtures

    private static let taipeiAnchor = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)

    private static var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    /// Fixed Wednesday 2026-07-15 14:00:00 UTC (`weekday == 4` -> Google `day == 3`).
    private static func fixedDate(
        year: Int = 2026,
        month: Int = 7,
        day: Int = 15,
        hour: Int = 14,
        minute: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return utcCalendar.date(from: components)!
    }

    private func makePlace(
        id: UUID = UUID(),
        name: String = "XX咖啡",
        latitude: Double = 25.0335,
        longitude: Double = 121.5658,
        status: PlaceStatus = .wantToGo,
        sourcePlatform: SourcePlatform = .instagram,
        coordinateSystem: PlaceCoordinateSystem? = nil,
        createdAt: Date = SaveNearbyWakeupTests.fixedDate(year: 2026, month: 4, day: 15, hour: 14, minute: 0),
        openingPeriods: [SavePlaceOpeningPeriod]? = nil,
        bookingUrl: String? = nil,
        bookingProvider: String? = nil,
        mergedPlaceIDs: [UUID]? = nil
    ) -> Place {
        Place(
            id: id,
            name: name,
            address: "Taipei, Taiwan",
            latitude: latitude,
            longitude: longitude,
            category: .cafe,
            status: status,
            sourcePlatform: sourcePlatform,
            coordinateSystem: coordinateSystem,
            createdAt: createdAt,
            mergedPlaceIDs: mergedPlaceIDs,
            openingPeriods: openingPeriods,
            bookingUrl: bookingUrl,
            bookingProvider: bookingProvider
        )
    }

    private func makeGridPlaces(count: Int, around anchor: CLLocationCoordinate2D = taipeiAnchor) -> [Place] {
        (0..<count).map { index in
            // Deterministic spiral expanding outward from anchor.
            let ring = Double(index + 1)
            let angle = Double(index) * 2.399963229728653 // Golden angle
            let latOffset = (0.0004 * ring) * cos(angle)
            let lonOffset = (0.0004 * ring) * sin(angle)
            return makePlace(
                name: "Spot \(index)",
                latitude: anchor.latitude + latOffset,
                longitude: anchor.longitude + lonOffset
            )
        }
    }

    // MARK: - 1. Hard 20-Region Ceiling & Radius Invariants

    func testOptInWithoutSavesRechecksRecommendationsAndUsesOpaqueNotification() async throws {
        let suite = "friends.alerts.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25, longitude: 121))
        let scheduler = FakeWakeupNotificationScheduler()
        let store = InMemorySaveNearbyWakeupStateStore()
        let cafe = SaveFriendReminderPoint(latitude: 25.001, longitude: 121, google_place_id: "cafe-private")
        let other = SaveFriendReminderPoint(latitude: 25.002, longitude: 121, google_place_id: "book-private")
        @MainActor final class Source {
            var result: Result<[SaveFriendReminderPoint], Error> = .success([])
        }
        let source = Source()
        source.result = .success([cafe, cafe, other])
        var reads = 0
        var requests = 0
        let engine = SaveNearbyWakeupManager(userDefaults: defaults, stateStore: store, monitor: monitor,
            notificationScheduler: scheduler, friendOwner: { "alice" }, friendSource: { owner in
                reads += 1
                XCTAssertEqual(owner, "alice")
                return try source.result.get()
            }, requestFriendLocation: { requests += 1 }, languageProvider: { .traditionalChinese },
            locationAuthorizationStatusProvider: { .authorizedAlways })
        engine.syncMonitoredPlaces([], ownerID: "alice")
        let id = try XCTUnwrap(cafe.geoPoint(owner: "alice")?.placeID)
        let region = SaveNearbyWakeupPolicy.friendPrefix + id.uuidString
        XCTAssertFalse(engine.friendRemindersEnabled(for: "alice"))
        await engine.refreshFriendReminders()
        _ = await engine.processRegionEntry(regionIdentifier: region)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(requests, 0)
        await engine.setFriendReminders(true, owner: "alice")
        XCTAssertTrue(engine.friendRemindersEnabled(for: "alice"))
        XCTAssertFalse(engine.friendRemindersEnabled(for: "bob"))
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(engine.isEnabled)
        XCTAssertEqual(engine.monitoredPlaceCount, 2)
        XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == region })
        XCTAssertNil(defaults.data(forKey: "savvy.nearbyWakeup.placesSnapshot.v1"))
        XCTAssertFalse(String(describing: defaults.persistentDomain(forName: suite)).contains("private"))
        source.result = .success([other]) // withdrawn or unfollowed
        _ = await engine.processRegionEntry(regionIdentifier: region)
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(scheduler.scheduledContents.isEmpty)
        XCTAssertFalse(monitor.monitoredRegions.contains { $0.identifier == region })
        source.result = .success([cafe, other])
        await engine.refreshFriendReminders()
        source.result = .failure(URLError(.notConnectedToInternet))
        _ = await engine.processRegionEntry(regionIdentifier: region)
        XCTAssertTrue(engine.friendRefreshFailed)
        XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == region })
        XCTAssertTrue(monitor.isMonitoringSignificantChanges)
        XCTAssertTrue(scheduler.scheduledContents.isEmpty)
        XCTAssertTrue(store.load().recentFireTimestamps.isEmpty)
        source.result = .success([cafe, other])
        let fast = await engine.processRegionEntry(regionIdentifier: region, locationSpeed: 12)
        XCTAssertEqual(fast, .suppressedFastTransit(speedMetersPerSecond: 12))
        _ = await engine.processRegionEntry(regionIdentifier: region, locationSpeed: 1)
        XCTAssertFalse(engine.friendRefreshFailed)
        let alert = try XCTUnwrap(scheduler.scheduledContents.first)
        XCTAssertEqual(alert.title, "附近有朋友推薦的地點")
        XCTAssertEqual(alert.payload.userInfo, ["action": "nearby_friend", "placeId": id.uuidString])
        XCTAssertEqual(SaveNearbyWakeupPayload(userInfo: alert.payload.userInfo), alert.payload)
        engine.handleNotificationTap(userInfo: alert.payload.userInfo)
        XCTAssertNil(engine.pendingOpenedPlaceID)
        XCTAssertNil(engine.consumeFriendReminder(owner: "bob"))
        XCTAssertEqual(engine.consumeFriendReminder(owner: "alice"), id)
        XCTAssertNil(engine.consumeFriendReminder(owner: "alice"))
        let duplicate = await engine.processRegionEntry(regionIdentifier: region)
        guard case .suppressedPerPlaceMute = duplicate else { return XCTFail("Repeated alert") }
        XCTAssertEqual(scheduler.scheduledContents.count, 1)
        await engine.setFriendReminders(false, owner: "alice")
        engine.handleNotificationTap(userInfo: alert.payload.userInfo)
        XCTAssertNil(engine.pendingFriendToken)
        XCTAssertFalse(engine.friendRemindersEnabled(for: "alice"))
        XCTAssertTrue(monitor.monitoredRegions.isEmpty)
    }

    func testFriendFencesOnlyForCoordinatesThatOpenOnTheMap() throws {
        for system in [PlaceCoordinateSystem.wgs84, .gcj02, .bd09] {
            for provider in [nil, PlaceMatchProvider.googlePlaces, .appleMaps, .amap, .baidu] {
                var place = makePlace(latitude: 39.95, longitude: 116.4)
                place.coordinateSystem = system
                place.locationProvider = provider
                let point = SaveFriendReminderPoint(latitude: place.latitude, longitude: place.longitude,
                    coordinate_system: system, location_provider: provider, google_place_id: "test")
                let region = point.geoPoint(owner: "viewer")
                let expected = system == .wgs84 || (system == .gcj02 && provider == .amap) || (system == .bd09 && provider == .baidu)
                XCTAssertEqual(place.isMapKitMappable, expected)
                XCTAssertEqual(region != nil, expected)
                if let region {
                    XCTAssertEqual(region.latitude, place.wgs84Coordinate.latitude, accuracy: 0.000001)
                    XCTAssertEqual(region.longitude, place.wgs84Coordinate.longitude, accuracy: 0.000001)
                }
            }
        }
    }

    func testDelayedCrossingCannotOverrideUnfollowOrNewConsent() async throws {
        enum Change { case unfollow, failedUnfollow, reenable }
        @MainActor final class Source {
            weak var engine: SaveNearbyWakeupManager?
            var reads = 0
            var following = true
        }
        for change in [Change.unfollow, .failedUnfollow, .reenable] {
            let suite = "friends.race.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let point = SaveFriendReminderPoint(latitude: 25.001, longitude: 121, google_place_id: "shop")
            let id = try XCTUnwrap(point.geoPoint(owner: "alice")?.placeID)
            let region = SaveNearbyWakeupPolicy.friendPrefix + id.uuidString
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25, longitude: 121))
            let scheduler = FakeWakeupNotificationScheduler()
            let source = Source()
            let engine = SaveNearbyWakeupManager(userDefaults: defaults, stateStore: InMemorySaveNearbyWakeupStateStore(),
                monitor: monitor, notificationScheduler: scheduler, friendOwner: { "alice" }, friendSource: { owner in
                    source.reads += 1
                    let snapshot = source.following ? [point] : []
                    if source.reads == 2, let engine = source.engine {
                        switch change {
                        case .reenable:
                            await engine.setFriendReminders(false, owner: owner)
                            await engine.setFriendReminders(true, owner: owner)
                        case .unfollow, .failedUnfollow:
                            do {
                                try await engine.updateFriendAudience(owner: owner) {
                                    XCTAssertTrue(monitor.monitoredRegions.isEmpty)
                                    _ = await engine.processRegionEntry(regionIdentifier: region)
                                    XCTAssertEqual(source.reads, 2)
                                    if change == .failedUnfollow { throw URLError(.timedOut) }
                                    source.following = false
                                }
                            } catch { XCTAssertEqual(change, .failedUnfollow) }
                        }
                    }
                    return snapshot
                }, requestFriendLocation: {}, locationAuthorizationStatusProvider: { .authorizedAlways })
            source.engine = engine
            await engine.setFriendReminders(true, owner: "alice")
            _ = await engine.processRegionEntry(regionIdentifier: region)
            XCTAssertTrue(scheduler.scheduledContents.isEmpty, "\(change)")
            XCTAssertEqual(source.reads, 3, "\(change)")
            XCTAssertTrue(engine.friendRemindersEnabled(for: "alice"))
            XCTAssertEqual(monitor.monitoredRegions.contains { $0.identifier == region }, change != .unfollow, "\(change)")
        }
    }

    func testPersonalAndFriendAlertsShareOneFencePlanAndBudgetButHaveSeparateConsent() async throws {
        let suite = "friends.budget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)
        let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25, longitude: 121))
        let scheduler = FakeWakeupNotificationScheduler()
        var saved = makePlace(latitude: 25.0001, longitude: 121)
        saved.googlePlaceId = "shop1"
        var visited = makePlace(latitude: 25.0002, longitude: 121, status: .visited)
        visited.googlePlaceId = "shop2"
        let points = (1...35).map { index in
            SaveFriendReminderPoint(latitude: 25 + Double(index) / 10_000, longitude: 121, google_place_id: "shop\(index)")
        }
        let engine = SaveNearbyWakeupManager(userDefaults: defaults, stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor, notificationScheduler: scheduler, friendOwner: { "alice" },
            friendSource: { _ in points }, requestFriendLocation: {},
            locationAuthorizationStatusProvider: { .authorizedAlways })
        engine.syncMonitoredPlaces([saved, visited], ownerID: "alice")
        await engine.setFriendReminders(true, owner: "alice")
        let personal = SaveNearbyWakeupPolicy.placeRegionIdentifier(for: saved.id)
        let regions = monitor.monitoredRegions.map(\.identifier)
        XCTAssertEqual(regions.count, 20)
        XCTAssertTrue(regions.contains(personal))
        let friends = regions.compactMap(SaveNearbyWakeupPolicy.friendID)
        XCTAssertEqual(friends.count, 18)
        XCTAssertFalse(friends.contains(try XCTUnwrap(points[0].geoPoint(owner: "alice")?.placeID)))
        XCTAssertFalse(friends.contains(try XCTUnwrap(points[1].geoPoint(owner: "alice")?.placeID)))
        let friend = SaveNearbyWakeupPolicy.friendPrefix + (try XCTUnwrap(friends.first)).uuidString
        _ = await engine.processRegionEntry(regionIdentifier: personal)
        let limited = await engine.processRegionEntry(regionIdentifier: friend)
        guard case .suppressedCooldown4h = limited else { return XCTFail("A second budget would over-notify") }
        await engine.setFriendReminders(false, owner: "alice")
        XCTAssertTrue(engine.isEnabled)
        XCTAssertEqual(engine.monitoredPlaceCount, 1)
        XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == personal })
        await engine.setFriendReminders(true, owner: "alice")
        _ = await engine.setEnabled(false, places: [saved, visited], ownerID: "alice")
        XCTAssertTrue(engine.friendRemindersEnabled(for: "alice"))
        XCTAssertFalse(monitor.monitoredRegions.contains { $0.identifier == personal })
        XCTAssertEqual(engine.monitoredPlaceCount, 19)
        engine.handleAccountChange(currentUserId: "bob")
        XCTAssertFalse(engine.friendRemindersEnabled(for: "alice"))
        XCTAssertTrue(monitor.monitoredRegions.isEmpty)
    }

    func testDeniedPermissionsAndStaleFriendRefreshCannotRegisterOrNotify() async throws {
        let suite = "friends.revoked.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25, longitude: 121))
        let scheduler = FakeWakeupNotificationScheduler()
        var auth = CLAuthorizationStatus.authorizedWhenInUse
        var requests = 0
        var duringFetch: (() -> Void)?
        let point = SaveFriendReminderPoint(latitude: 25.03, longitude: 121.55, google_place_id: "abc")
        let engine = SaveNearbyWakeupManager(userDefaults: defaults, stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor, notificationScheduler: scheduler, friendOwner: { "alice" }, friendSource: { _ in
                duringFetch?()
                return [point]
            }, requestFriendLocation: { requests += 1 }, locationAuthorizationStatusProvider: { auth })
        scheduler.authStatus = .denied
        await engine.setFriendReminders(true, owner: "alice")
        XCTAssertEqual(requests, 0)
        XCTAssertFalse(engine.friendRemindersEnabled(for: "alice"))
        scheduler.authStatus = .authorized
        await engine.setFriendReminders(true, owner: "alice")
        XCTAssertTrue(monitor.monitoredRegions.isEmpty)
        XCTAssertEqual(requests, 1)
        auth = .authorizedAlways
        await engine.refreshFriendReminders()
        let id = try XCTUnwrap(point.geoPoint(owner: "alice")?.placeID)
        XCTAssertNotEqual(id, point.geoPoint(owner: "bob")?.placeID)
        let moved = SaveFriendReminderPoint(latitude: 25.1, longitude: 121.55, google_place_id: "abc")
        XCTAssertNotEqual(id, moved.geoPoint(owner: "alice")?.placeID)
        duringFetch = { [weak engine] in engine?.handleAccountChange(currentUserId: nil) }
        _ = await engine.processRegionEntry(regionIdentifier: SaveNearbyWakeupPolicy.friendPrefix + id.uuidString)
        XCTAssertTrue(scheduler.scheduledContents.isEmpty)
        XCTAssertTrue(monitor.monitoredRegions.isEmpty)
        XCTAssertFalse(engine.friendRemindersEnabled(for: "alice"))
    }

    func testTransientFriendFetchFailurePreservesRecoveryPathAndRevokedAccessClearsFences() async throws {
        // Parameterized over transient network/server errors and both initial states (populated vs empty).
        let transientErrors: [(label: String, error: Error)] = [
            ("offline", URLError(.notConnectedToInternet)),
            ("timedOut", URLError(.timedOut)),
            ("connectionLost", URLError(.networkConnectionLost)),
            ("wrappedNetwork", SupabaseError.networkError(URLError(.cannotConnectToHost))),
            ("server503", SupabaseError.apiError(503, "Service Unavailable")),
        ]

        for entry in transientErrors {
            let suite = "friends.recovery.\(entry.label).\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            let cafe = SaveFriendReminderPoint(latitude: 25.001, longitude: 121.0, google_place_id: "recovery-cafe")
            let other = SaveFriendReminderPoint(latitude: 25.002, longitude: 121.0, google_place_id: "recovery-book")
            let cafeID = try XCTUnwrap(cafe.geoPoint(owner: "alice")?.placeID)
            let otherID = try XCTUnwrap(other.geoPoint(owner: "alice")?.placeID)
            let cafeRegion = SaveNearbyWakeupPolicy.friendPrefix + cafeID.uuidString
            let otherRegion = SaveNearbyWakeupPolicy.friendPrefix + otherID.uuidString

            @MainActor final class Source {
                var result: Result<[SaveFriendReminderPoint], Error> = .failure(URLError(.timedOut))
            }
            let source = Source()
            source.result = .failure(entry.error)
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0, longitude: 121.0))
            let scheduler = FakeWakeupNotificationScheduler()
            let store = InMemorySaveNearbyWakeupStateStore()
            let engine = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )

            // 1. Initial opt-in fails transiently with personal reminders off: keep SLC active so a later location update recovers.
            await engine.setFriendReminders(true, owner: "alice")
            XCTAssertFalse(engine.isEnabled, entry.label)
            XCTAssertTrue(engine.friendRefreshFailed, entry.label)
            XCTAssertTrue(monitor.monitoredRegions.isEmpty, entry.label)
            XCTAssertTrue(monitor.isMonitoringSignificantChanges, entry.label)

            // Connectivity returns -> significant location update near `cafe` retries and notifies without explicit refresh.
            source.result = .success([cafe, other])
            _ = await engine.handleLocationUpdate(CLLocation(latitude: 25.001, longitude: 121.0))
            XCTAssertFalse(engine.friendRefreshFailed, entry.label)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion }, entry.label)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == otherRegion }, entry.label)
            XCTAssertEqual(scheduler.scheduledContents.count, 1, entry.label)

            // 2. Subsequent transient crossing failure retains last-known fences & SLC, blocks offline alert, and honors withdrawal upon recovery.
            source.result = .failure(entry.error)
            let offlineDecision = await engine.processRegionEntry(regionIdentifier: otherRegion)
            XCTAssertEqual(offlineDecision, .suppressedDisabled, entry.label)
            XCTAssertTrue(engine.friendRefreshFailed, entry.label)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == otherRegion }, entry.label)
            XCTAssertTrue(monitor.isMonitoringSignificantChanges, entry.label)
            XCTAssertEqual(scheduler.scheduledContents.count, 1, entry.label)

            source.result = .success([cafe]) // `other` was withdrawn while offline
            let withdrawnDecision = await engine.processRegionEntry(regionIdentifier: otherRegion)
            XCTAssertEqual(withdrawnDecision, .suppressedDisabled, entry.label)
            XCTAssertFalse(engine.friendRefreshFailed, entry.label)
            XCTAssertFalse(monitor.monitoredRegions.contains { $0.identifier == otherRegion }, entry.label)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion }, entry.label)
            XCTAssertEqual(scheduler.scheduledContents.count, 1, entry.label)
        }

        // 3. Revoked server auth (401/403/notAuthenticated) clears fences and stops SLC immediately; cancelled foreground task preserves geometry.
        let suite = "friends.revoked.matrix.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cafe = SaveFriendReminderPoint(latitude: 25.001, longitude: 121.0, google_place_id: "recovery-cafe")
        let cafeID = try XCTUnwrap(cafe.geoPoint(owner: "alice")?.placeID)
        let cafeRegion = SaveNearbyWakeupPolicy.friendPrefix + cafeID.uuidString
        @MainActor final class RevokeSource {
            var result: Result<[SaveFriendReminderPoint], Error> = .success([])
        }
        let revokeSource = RevokeSource()
        revokeSource.result = .success([cafe])
        let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0, longitude: 121.0))
        let scheduler = FakeWakeupNotificationScheduler()
        let engine = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor,
            notificationScheduler: scheduler,
            friendOwner: { "alice" },
            friendSource: { _ in try revokeSource.result.get() },
            requestFriendLocation: {},
            locationAuthorizationStatusProvider: { .authorizedAlways }
        )
        await engine.setFriendReminders(true, owner: "alice")
        XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })

        // Cancelled task must not falsely wipe fences or flag failure.
        let cancelledTask = Task {
            try? await Task.sleep(nanoseconds: 1)
            return await engine.refreshFriendReminders()
        }
        cancelledTask.cancel()
        _ = await cancelledTask.value
        XCTAssertFalse(engine.friendRefreshFailed)
        XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })

        let revokedErrors: [Error] = [
            SupabaseError.apiError(401, "Unauthorized"),
            SupabaseError.apiError(403, "Forbidden"),
            SupabaseError.notAuthenticated,
        ]
        for revokedError in revokedErrors {
            revokeSource.result = .success([cafe])
            await engine.refreshFriendReminders()
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })

            revokeSource.result = .failure(revokedError)
            let revokedDecision = await engine.processRegionEntry(regionIdentifier: cafeRegion)
            XCTAssertEqual(revokedDecision, .suppressedDisabled)
            XCTAssertTrue(engine.friendRefreshFailed)
            XCTAssertTrue(monitor.monitoredRegions.isEmpty)
            XCTAssertFalse(monitor.isMonitoringSignificantChanges)
        }
    }

    func testSevenDayVenueMuteSharedAcrossFriendAndPersonalReminders() async throws {
        // Verify canonical venue mute key parity & non-collision invariants across providers.
        var googleByField = makePlace(latitude: 25.001, longitude: 121.0)
        googleByField.googlePlaceId = "ChIJSharedCafe"
        var googleByProvider = makePlace(latitude: 25.001, longitude: 121.0)
        googleByProvider.locationProvider = .googlePlaces
        googleByProvider.providerPlaceId = "ChIJSharedCafe"
        var amapSameRawID = makePlace(latitude: 31.23, longitude: 121.47, coordinateSystem: .gcj02)
        amapSameRawID.locationProvider = .amap
        amapSameRawID.providerPlaceId = "ChIJSharedCafe"
        let noProviderPlace = makePlace(latitude: 25.003, longitude: 121.0)
        XCTAssertEqual(SaveFriendReminderPoint.muteID(for: googleByField), SaveFriendReminderPoint.muteID(for: googleByProvider))
        XCTAssertNotEqual(SaveFriendReminderPoint.muteID(for: googleByField), SaveFriendReminderPoint.muteID(for: amapSameRawID))
        XCTAssertNil(SaveFriendReminderPoint.muteID(for: noProviderPlace))

        struct ProviderCase {
            let label: String
            let friendPoint: SaveFriendReminderPoint
            let makeSavedPlace: () -> Place
        }

        let cases: [ProviderCase] = [
            ProviderCase(
                label: "google-with-coord-drift",
                friendPoint: SaveFriendReminderPoint(latitude: 25.00100, longitude: 121.00000, google_place_id: "ChIJSharedCafe"),
                makeSavedPlace: {
                    var place = self.makePlace(name: "Shared Cafe", latitude: 25.00105, longitude: 121.00005)
                    place.googlePlaceId = "ChIJSharedCafe"
                    return place
                }
            ),
            ProviderCase(
                label: "google-provider-field-parity",
                friendPoint: SaveFriendReminderPoint(latitude: 25.00100, longitude: 121.00000, google_place_id: "ChIJParity"),
                makeSavedPlace: {
                    var place = self.makePlace(name: "Parity Cafe", latitude: 25.00100, longitude: 121.00000)
                    place.locationProvider = .googlePlaces
                    place.providerPlaceId = "ChIJParity"
                    return place
                }
            ),
            ProviderCase(
                label: "amap-gcj02",
                friendPoint: SaveFriendReminderPoint(
                    latitude: 31.2300, longitude: 121.4700, coordinate_system: .gcj02,
                    location_provider: .amap, provider_place_id: "B001AMAP"
                ),
                makeSavedPlace: {
                    var place = self.makePlace(name: "Shanghai Tea", latitude: 31.2300, longitude: 121.4700, coordinateSystem: .gcj02)
                    place.locationProvider = .amap
                    place.providerPlaceId = "B001AMAP"
                    return place
                }
            ),
            ProviderCase(
                label: "baidu-bd09",
                friendPoint: SaveFriendReminderPoint(
                    latitude: 39.9500, longitude: 116.4000, coordinate_system: .bd09,
                    location_provider: .baidu, provider_place_id: "BD9981"
                ),
                makeSavedPlace: {
                    var place = self.makePlace(name: "Beijing Roast", latitude: 39.9500, longitude: 116.4000, coordinateSystem: .bd09)
                    place.locationProvider = .baidu
                    place.providerPlaceId = "BD9981"
                    return place
                }
            ),
            ProviderCase(
                label: "apple-maps-wgs84",
                friendPoint: SaveFriendReminderPoint(
                    latitude: 35.6812, longitude: 139.7671, coordinate_system: .wgs84,
                    location_provider: .appleMaps, provider_place_id: "MK12345"
                ),
                makeSavedPlace: {
                    var place = self.makePlace(name: "Tokyo Coffee", latitude: 35.6812, longitude: 139.7671, coordinateSystem: .wgs84)
                    place.locationProvider = .appleMaps
                    place.providerPlaceId = "MK12345"
                    return place
                }
            ),
        ]

        let muteOffsets: [TimeInterval] = [
            SaveNearbyWakeupPolicy.minIntervalBetweenNotifications - 1,
            SaveNearbyWakeupPolicy.minIntervalBetweenNotifications + 1,
            SaveNearbyWakeupPolicy.perPlaceMuteDuration - 1,
        ]

        for providerCase in cases {
            let suite = "friends.sharedMute.\(providerCase.label).\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)

            let baseTime = Self.fixedDate(year: 2026, month: 7, day: 15, hour: 10, minute: 0)
            var currentNow = baseTime
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: providerCase.friendPoint.latitude, longitude: providerCase.friendPoint.longitude))
            let scheduler = FakeWakeupNotificationScheduler()
            let store = InMemorySaveNearbyWakeupStateStore()
            let engine = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in [providerCase.friendPoint] },
                requestFriendLocation: {},
                nowProvider: { currentNow },
                calendarProvider: { Self.utcCalendar },
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )

            var otherSaved = makePlace(name: "Other Spot", latitude: 25.002, longitude: 121.0)
            otherSaved.googlePlaceId = "ChIJOtherSpot-\(providerCase.label)"
            engine.syncMonitoredPlaces([otherSaved], ownerID: "alice")
            await engine.setFriendReminders(true, owner: "alice")

            // Direction 1: Friend fires -> user saves venue -> personal entry muted across 4h-1s, 4h+1s, 7d-1s; notifies at exact 7d expiry.
            let friendID = try XCTUnwrap(providerCase.friendPoint.geoPoint(owner: "alice")?.placeID)
            let friendRegion = SaveNearbyWakeupPolicy.friendPrefix + friendID.uuidString
            let friendDecision = await engine.processRegionEntry(regionIdentifier: friendRegion)
            guard case .notify = friendDecision else {
                return XCTFail("[\(providerCase.label)] Expected initial friend notify, got \(friendDecision)")
            }

            let savedVenue = providerCase.makeSavedPlace()
            engine.syncMonitoredPlaces([otherSaved, savedVenue], ownerID: "alice")
            XCTAssertFalse(monitor.monitoredRegions.contains { $0.identifier == friendRegion }, providerCase.label)
            let personalRegion = SaveNearbyWakeupPolicy.placeRegionIdentifier(for: savedVenue.id)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == personalRegion }, providerCase.label)

            for offset in muteOffsets {
                currentNow = baseTime.addingTimeInterval(offset)
                let suppressed = await engine.processRegionEntry(regionIdentifier: personalRegion)
                guard case .suppressedPerPlaceMute = suppressed else {
                    return XCTFail("[\(providerCase.label)] Expected shared 7-day mute at +\(offset)s, got \(suppressed)")
                }
            }

            // Different venue is NOT affected by the shared mute (past 4h cooldown).
            currentNow = baseTime.addingTimeInterval(5 * 3_600)
            let otherDecision = await engine.processRegionEntry(regionIdentifier: SaveNearbyWakeupPolicy.placeRegionIdentifier(for: otherSaved.id))
            guard case .notify = otherDecision else {
                return XCTFail("[\(providerCase.label)] Unrelated venue should not be muted, got \(otherDecision)")
            }

            // Exact 7-day boundary: mute expires (`expiry > now` is false when `expiry == now`).
            currentNow = baseTime.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration)
            let personalAfterExpiry = await engine.processRegionEntry(regionIdentifier: personalRegion)
            guard case .notify = personalAfterExpiry else {
                return XCTFail("[\(providerCase.label)] Expected personal notify at exact 7d expiry, got \(personalAfterExpiry)")
            }

            // Direction 2: Personal just fired -> disable personal reminders -> friend entry muted through 7d-1s, notifies at 7d.
            let secondFireTime = currentNow
            _ = await engine.setEnabled(false, places: [otherSaved, savedVenue], ownerID: "alice")
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == friendRegion }, providerCase.label)

            for offset in muteOffsets {
                currentNow = secondFireTime.addingTimeInterval(offset)
                let suppressed = await engine.processRegionEntry(regionIdentifier: friendRegion)
                guard case .suppressedPerPlaceMute = suppressed else {
                    return XCTFail("[\(providerCase.label)] Expected shared 7-day mute on friend alert at +\(offset)s, got \(suppressed)")
                }
            }

            currentNow = secondFireTime.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration)
            let friendAfterExpiry = await engine.processRegionEntry(regionIdentifier: friendRegion)
            guard case .notify = friendAfterExpiry else {
                return XCTFail("[\(providerCase.label)] Expected friend notify at exact 7d expiry, got \(friendAfterExpiry)")
            }

            // Direction 3: Marking saved venue `.visited` then removing it from personal library still mutes friend entry for 7 days.
            let visitedTime = currentNow.addingTimeInterval(SaveNearbyWakeupPolicy.perPlaceMuteDuration + 3_600)
            currentNow = visitedTime
            var visitedVenue = providerCase.makeSavedPlace()
            visitedVenue.status = .visited
            engine.syncMonitoredPlaces([visitedVenue], ownerID: "alice")
            engine.syncMonitoredPlaces([], ownerID: "alice")
            currentNow = visitedTime.addingTimeInterval(5 * 3_600)
            let friendAfterVisitedDelete = await engine.processRegionEntry(regionIdentifier: friendRegion)
            guard case .suppressedPerPlaceMute = friendAfterVisitedDelete else {
                return XCTFail("[\(providerCase.label)] Expected visited venue mute to persist for friend alert, got \(friendAfterVisitedDelete)")
            }

            // Cold restart with friend-only consent persisted for alice -> switching directly to bob clears mutes.
            let restarted = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "bob" },
                friendSource: { _ in [providerCase.friendPoint] },
                requestFriendLocation: {},
                nowProvider: { currentNow },
                calendarProvider: { Self.utcCalendar },
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            restarted.handleAccountChange(currentUserId: "bob")
            XCTAssertTrue(store.load().mutedPlacesUntil.isEmpty, providerCase.label)
        }
    }

    func testColdRelaunchSLCAndOuterRecenterPreserveFriendRecoveryAndOSFences() async throws {
        let cafe = SaveFriendReminderPoint(latitude: 25.001, longitude: 121.0, google_place_id: "cold-cafe")
        let other = SaveFriendReminderPoint(latitude: 25.002, longitude: 121.0, google_place_id: "cold-book")
        let cafeID = try XCTUnwrap(cafe.geoPoint(owner: "alice")?.placeID)
        let otherID = try XCTUnwrap(other.geoPoint(owner: "alice")?.placeID)
        let cafeRegion = SaveNearbyWakeupPolicy.friendPrefix + cafeID.uuidString
        let otherRegion = SaveNearbyWakeupPolicy.friendPrefix + otherID.uuidString

        // Case A: Cold relaunch with OS-registered friend.* + outer-recenter fences and personal reminders OFF.
        do {
            let suite = "friends.cold.populated.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            @MainActor final class Source {
                var result: Result<[SaveFriendReminderPoint], Error> = .success([])
            }
            let source = Source()
            source.result = .success([cafe, other])
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0, longitude: 121.0))
            let scheduler = FakeWakeupNotificationScheduler()
            let store = InMemorySaveNearbyWakeupStateStore()

            let session1 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            await session1.setFriendReminders(true, owner: "alice")
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == otherRegion })
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier })
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)

            // Cold relaunch into a fresh SaveNearbyWakeupManager while still offline.
            source.result = .failure(URLError(.notConnectedToInternet))
            let session2 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            XCTAssertFalse(session2.isEnabled)
            XCTAssertTrue(session2.friendRemindersEnabled(for: "alice"))

            // Both SLC location update, outer recenter exit, and empty personal sync while offline must keep OS friend fences & SLC alive.
            _ = await session2.handleLocationUpdate(CLLocation(latitude: 25.005, longitude: 121.0))
            XCTAssertTrue(session2.friendRefreshFailed)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == otherRegion })
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier })
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)
            XCTAssertTrue(scheduler.scheduledContents.isEmpty)

            _ = await session2.handleOuterRecenterExit(anchorOverride: CLLocationCoordinate2D(latitude: 25.006, longitude: 121.0))
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)

            session2.syncMonitoredPlaces([], ownerID: "alice")
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)

            // Connectivity returns -> SLC location update recovers automatically and subsequent entry notifies.
            source.result = .success([cafe, other])
            _ = await session2.handleLocationUpdate(CLLocation(latitude: 25.005, longitude: 121.0))
            XCTAssertFalse(session2.friendRefreshFailed)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            let decision = await session2.processRegionEntry(regionIdentifier: cafeRegion)
            guard case .notify = decision else {
                return XCTFail("Expected recovered cold-relaunch friend entry to notify, got \(decision)")
            }
        }

        // Case B: Cold relaunch after empty-friendPoints offline opt-in (only SLC active) -> online SLC wakeup recovers & notifies.
        do {
            let suite = "friends.cold.empty.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            @MainActor final class Source {
                var result: Result<[SaveFriendReminderPoint], Error> = .failure(URLError(.timedOut))
            }
            let source = Source()
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0, longitude: 121.0))
            let scheduler = FakeWakeupNotificationScheduler()
            let store = InMemorySaveNearbyWakeupStateStore()

            let session1 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            await session1.setFriendReminders(true, owner: "alice")
            XCTAssertTrue(monitor.monitoredRegions.isEmpty)
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)

            // Cold relaunch while still offline: SLC must remain active.
            let session2 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            _ = await session2.handleLocationUpdate(CLLocation(latitude: 25.005, longitude: 121.0))
            XCTAssertTrue(session2.friendRefreshFailed)
            XCTAssertTrue(monitor.isMonitoringSignificantChanges)
            XCTAssertTrue(scheduler.scheduledContents.isEmpty)

            // Connectivity returns -> SLC wakeup near `cafe` loads friend points, installs fence, and notifies.
            source.result = .success([cafe])
            _ = await session2.handleLocationUpdate(CLLocation(latitude: 25.001, longitude: 121.0))
            XCTAssertFalse(session2.friendRefreshFailed)
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })
            XCTAssertEqual(scheduler.scheduledContents.count, 1)
        }

        // Case C: Cold relaunch with OS friend fences + revoked 401 clears fences and stops SLC immediately.
        do {
            let suite = "friends.cold.revoked.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            @MainActor final class Source {
                var result: Result<[SaveFriendReminderPoint], Error> = .success([])
            }
            let source = Source()
            source.result = .success([cafe])
            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0, longitude: 121.0))
            let scheduler = FakeWakeupNotificationScheduler()
            let store = InMemorySaveNearbyWakeupStateStore()

            let session1 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            await session1.setFriendReminders(true, owner: "alice")
            XCTAssertTrue(monitor.monitoredRegions.contains { $0.identifier == cafeRegion })

            source.result = .failure(SupabaseError.apiError(401, "Unauthorized"))
            let session2 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: store,
                monitor: monitor,
                notificationScheduler: scheduler,
                friendOwner: { "alice" },
                friendSource: { _ in try source.result.get() },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            _ = await session2.handleLocationUpdate(CLLocation(latitude: 25.005, longitude: 121.0))
            XCTAssertTrue(session2.friendRefreshFailed)
            XCTAssertTrue(monitor.monitoredRegions.isEmpty)
            XCTAssertFalse(monitor.isMonitoringSignificantChanges)
        }

        // Case D: Cold relaunch with personal reminders ON (19 places) + existing OS friend fences never exceeds 20-region ceiling.
        do {
            let suite = "friends.cold.ceiling.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)

            let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0330, longitude: 121.5654))
            for idx in 0..<5 {
                let region = CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: 25.033 + Double(idx) * 0.001, longitude: 121.565),
                    radius: 200,
                    identifier: SaveNearbyWakeupPolicy.friendPrefix + UUID().uuidString
                )
                monitor.startMonitoring(for: region)
            }
            let session1 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: InMemorySaveNearbyWakeupStateStore(),
                monitor: monitor,
                notificationScheduler: FakeWakeupNotificationScheduler(),
                friendOwner: { "alice" },
                friendSource: { _ in [] },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            await session1.setFriendReminders(true, owner: "alice")

            // Re-seed 5 OS friend fences to simulate cold launch before friends loaded.
            for idx in 0..<5 {
                let region = CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: 25.033 + Double(idx) * 0.001, longitude: 121.565),
                    radius: 200,
                    identifier: SaveNearbyWakeupPolicy.friendPrefix + UUID().uuidString
                )
                monitor.startMonitoring(for: region)
            }
            let session2 = SaveNearbyWakeupManager(
                userDefaults: defaults,
                stateStore: InMemorySaveNearbyWakeupStateStore(),
                monitor: monitor,
                notificationScheduler: FakeWakeupNotificationScheduler(),
                friendOwner: { "alice" },
                friendSource: { _ in throw URLError(.notConnectedToInternet) },
                requestFriendLocation: {},
                locationAuthorizationStatusProvider: { .authorizedAlways }
            )
            session2.syncMonitoredPlaces(makeGridPlaces(count: 25), ownerID: "alice")
            XCTAssertLessThanOrEqual(monitor.monitoredRegions.count, SaveNearbyWakeupPolicy.maxMonitoredRegions)
        }
    }

    func testTwentyRegionCeilingNeverExceededAcrossLibrarySizes() {
        let testSizes = [0, 1, 2, 18, 19, 20, 21, 50, 100, 500]
        for size in testSizes {
            let places = makeGridPlaces(count: size)
            let plan = SaveNearbyWakeupFencePlanner.planFences(
                places: places,
                anchor: Self.taipeiAnchor
            )
            XCTAssertLessThanOrEqual(
                plan.totalRegionCount,
                SaveNearbyWakeupPolicy.maxMonitoredRegions,
                "Hard 20-region CoreLocation ceiling violated for size=\(size)"
            )
            XCTAssertLessThanOrEqual(plan.placeFences.count, 19, "Place fences exceeded 19 for size=\(size)")

            if size == 0 {
                XCTAssertEqual(plan.placeFences.count, 0)
                XCTAssertNil(plan.outerRecenterFence)
                XCTAssertEqual(plan.totalRegionCount, 0)
            } else {
                XCTAssertEqual(plan.placeFences.count, min(size, 19))
                XCTAssertNotNil(plan.outerRecenterFence)
                XCTAssertEqual(plan.totalRegionCount, min(size, 19) + 1)
            }

            let regions = plan.makeCircularRegions()
            XCTAssertEqual(regions.count, plan.totalRegionCount)
            XCTAssertLessThanOrEqual(regions.count, 20)

            for fence in plan.placeFences {
                let region = fence.makeCircularRegion()
                XCTAssertEqual(region.radius, 200, accuracy: 0.01)
                XCTAssertTrue(region.notifyOnEntry)
                XCTAssertFalse(region.notifyOnExit)
            }
            if let outer = plan.outerRecenterFence {
                let outerRegion = outer.makeCircularRegion()
                XCTAssertEqual(outerRegion.identifier, SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier)
                XCTAssertFalse(outerRegion.notifyOnEntry)
                XCTAssertTrue(outerRegion.notifyOnExit)
                XCTAssertGreaterThanOrEqual(outerRegion.radius, SaveNearbyWakeupPolicy.minOuterRecenterRadiusMeters)
                XCTAssertLessThanOrEqual(outerRegion.radius, SaveNearbyWakeupPolicy.maxOuterRecenterRadiusMeters)
            }
        }
    }

    func testRadiusClampedStrictlyWithinStreetLevel150To250Meters() {
        XCTAssertEqual(SaveNearbyWakeupPolicy.defaultFenceRadiusMeters, 200)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(50), 150)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(150), 150)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(200), 200)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(250), 250)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(500), 250)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(Double.nan), 200)
        XCTAssertEqual(SaveNearbyWakeupPolicy.clampedFenceRadius(Double.infinity), 200)

        let places = makeGridPlaces(count: 3)
        let planTooLarge = SaveNearbyWakeupFencePlanner.planFences(
            places: places,
            anchor: Self.taipeiAnchor,
            radiusMeters: 500
        )
        XCTAssertTrue(planTooLarge.placeFences.allSatisfy { $0.radiusMeters == 250 })

        let planTooSmall = SaveNearbyWakeupFencePlanner.planFences(
            places: places,
            anchor: Self.taipeiAnchor,
            radiusMeters: 80
        )
        XCTAssertTrue(planTooSmall.placeFences.allSatisfy { $0.radiusMeters == 150 })
    }

    func testMaxPlaceRegionsOverrideCannotBreach20RegionCeiling() {
        let places = makeGridPlaces(count: 50)
        let plan = SaveNearbyWakeupFencePlanner.planFences(
            places: places,
            anchor: Self.taipeiAnchor,
            maxPlaceRegions: 100
        )
        XCTAssertEqual(plan.placeFences.count, 19)
        XCTAssertEqual(plan.totalRegionCount, 20)
    }

    func testVisitedAndInvalidCoordinatesAreStrictlyExcludedFromFences() {
        let validA = makePlace(name: "Valid A", latitude: 25.0331, longitude: 121.5655, status: .wantToGo)
        let validB = makePlace(name: "Valid B", latitude: 25.0340, longitude: 121.5660, status: .wantToGo)
        let visitedClose = makePlace(name: "Visited", latitude: 25.03301, longitude: 121.56541, status: .visited)
        let nullIsland = makePlace(name: "Zero", latitude: 0, longitude: 0, status: .wantToGo)
        let nanPlace = makePlace(name: "NaN", latitude: .nan, longitude: 121.5654, status: .wantToGo)
        let outOfRange = makePlace(name: "Invalid", latitude: 95.0, longitude: 200.0, status: .wantToGo)
        let duplicateValidA = validA

        let plan = SaveNearbyWakeupFencePlanner.planFences(
            places: [visitedClose, nullIsland, nanPlace, outOfRange, validB, validA, duplicateValidA],
            anchor: Self.taipeiAnchor
        )

        XCTAssertEqual(plan.placeFences.map(\.placeID), [validA.id, validB.id])
        XCTAssertEqual(plan.totalRegionCount, 3)

        let invalidAnchorPlan = SaveNearbyWakeupFencePlanner.planFences(
            places: [validA],
            anchor: CLLocationCoordinate2D(latitude: 0, longitude: 0)
        )
        XCTAssertEqual(invalidAnchorPlan.totalRegionCount, 0)
    }

    func testPlannerMatchesExactGeodesicTop19AcrossGlobalCoordinatesAndDateline() {
        // Seeded LCG for deterministic property check across global coordinates including dateline +/-180.
        var seed: UInt64 = 0x5A77_CAFE_1234_5678
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 11) & 0x1F_FFFF_FFFF_FFFF) / Double(0x20_0000_0000_0000)
        }

        let anchors: [CLLocationCoordinate2D] = [
            CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654),   // Taipei
            CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),   // Tokyo
            CLLocationCoordinate2D(latitude: -17.7134, longitude: 179.95),    // Near antimeridian +180
            CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522),     // Paris
        ]

        func exactHaversineMeters(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
            let d2r = Double.pi / 180.0
            let lat1 = a.latitude * d2r
            let lat2 = b.latitude * d2r
            let halfDLat = sin((lat2 - lat1) * 0.5)
            let halfDLon = sin((b.longitude - a.longitude) * d2r * 0.5)
            let h = halfDLat * halfDLat + cos(lat1) * cos(lat2) * halfDLon * halfDLon
            return 2.0 * 6_371_000.0 * asin(min(1.0, sqrt(max(0.0, h))))
        }

        for anchor in anchors {
            var places: [Place] = []
            for idx in 0..<250 {
                let lat = -70.0 + nextUnit() * 140.0
                let lon = -180.0 + nextUnit() * 360.0
                let status: PlaceStatus = (idx % 5 == 0) ? .visited : .wantToGo
                places.append(makePlace(name: "G-\(idx)", latitude: lat, longitude: lon, status: status))
            }
            // Add several places right across the antimeridian from +179.95 -> -179.95.
            places.append(makePlace(name: "WestDateline", latitude: -17.7134, longitude: -179.95))
            places.append(makePlace(name: "EastDateline", latitude: -17.7135, longitude: 179.94))

            let plan = SaveNearbyWakeupFencePlanner.planFences(places: places, anchor: anchor)

            let expectedIDs = places
                .filter { $0.status != .visited && SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
                .sorted { lhs, rhs in
                    let dl = exactHaversineMeters(from: anchor, to: CLLocationCoordinate2D(latitude: lhs.latitude, longitude: lhs.longitude))
                    let dr = exactHaversineMeters(from: anchor, to: CLLocationCoordinate2D(latitude: rhs.latitude, longitude: rhs.longitude))
                    if dl != dr { return dl < dr }
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                .prefix(19)
                .map(\.id)

            XCTAssertEqual(plan.placeFences.map(\.placeID), Array(expectedIDs))
            XCTAssertLessThanOrEqual(plan.totalRegionCount, 20)

            // Verify every selected fence distance agrees with WGS-84 CLLocation within 0.6% ellipsoid flattening tolerance.
            let anchorLoc = CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)
            for fence in plan.placeFences {
                let wgs84 = anchorLoc.distance(from: CLLocation(latitude: fence.latitude, longitude: fence.longitude))
                XCTAssertEqual(fence.distanceMeters, wgs84, accuracy: max(1.0, wgs84 * 0.006))
            }
        }
    }

    // MARK: - 2. Visited, Closed, Speed, and Disabled Suppression

    func testVisitedAndClosedPlacesNeverTriggerNotifications() {
        let store = InMemorySaveNearbyWakeupStateStore()
        let machine = SaveNearbyWakeupStateMachine(store: store)
        let now = Self.fixedDate(hour: 14, minute: 0) // Wednesday 14:00 (day == 3)

        // Visited place
        let visited = makePlace(name: "Already Visited", status: .visited)
        XCTAssertEqual(
            machine.evaluateEntry(place: visited, at: now, calendar: Self.utcCalendar),
            .suppressedVisited
        )

        // Closed place (Wednesday 18:00 - 22:00, evaluated at 14:00)
        let dinnerOnly = makePlace(
            name: "Dinner Izakaya",
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 18 * 60, closeMinutes: 22 * 60)]
        )
        XCTAssertEqual(
            machine.evaluateEntry(place: dinnerOnly, at: now, calendar: Self.utcCalendar),
            .suppressedClosed
        )
        // Closed suppression must not consume daily budget or mute the place for later when it opens!
        XCTAssertTrue(store.load().recentFireTimestamps.isEmpty)
        XCTAssertTrue(store.load().mutedPlacesUntil.isEmpty)

        // Same place later at 19:00 -> now OPEN -> notifies with closing time!
        let evening = Self.fixedDate(hour: 19, minute: 0)
        let eveningDecision = machine.evaluateEntry(
            place: dinnerOnly,
            at: evening,
            calendar: Self.utcCalendar,
            language: .traditionalChinese
        )
        guard case .notify(let content) = eveningDecision else {
            return XCTFail("Expected open shop at 19:00 to notify, got \(eveningDecision)")
        }
        XCTAssertTrue(content.body.contains("營業至 22:00"), "Expected closing label in body: \(content.body)")
    }

    func testMidnightCrossingOpeningHoursAreRespected() {
        let store = InMemorySaveNearbyWakeupStateStore()
        let machine = SaveNearbyWakeupStateMachine(store: store)
        // Late-night bar open Wed 20:00 -> Thu 02:00 (day 3, 1200 ..< 1560).
        let bar = makePlace(
            name: "Late Bar",
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 20 * 60, closeMinutes: 26 * 60)]
        )

        // Thursday 03:00 (closed)
        let closedAt3am = Self.fixedDate(day: 16, hour: 3, minute: 0)
        XCTAssertEqual(
            machine.evaluateEntry(place: bar, at: closedAt3am, calendar: Self.utcCalendar),
            .suppressedClosed
        )

        // Thursday 01:00 (open)
        let openAt1am = Self.fixedDate(day: 16, hour: 1, minute: 0)
        guard case .notify(let content) = machine.evaluateEntry(
            place: bar,
            at: openAt1am,
            calendar: Self.utcCalendar,
            language: .english
        ) else {
            return XCTFail("Expected midnight-crossing bar to be open at 01:00")
        }
        XCTAssertTrue(content.body.contains("Closes 02:00"), "Body: \(content.body)")
    }

    func testFastTransitSpeedAndDisabledToggleSuppressNotifications() {
        let store = InMemorySaveNearbyWakeupStateStore()
        let machine = SaveNearbyWakeupStateMachine(store: store)
        let place = makePlace(name: "Walkable Cafe")
        let now = Self.fixedDate(hour: 14, minute: 0)

        // Disabled
        XCTAssertEqual(
            machine.evaluateEntry(place: place, isEnabled: false, at: now, calendar: Self.utcCalendar),
            .suppressedDisabled
        )

        // Driving / MRT at 8.5 m/s (> 6 m/s)
        XCTAssertEqual(
            machine.evaluateEntry(place: place, at: now, calendar: Self.utcCalendar, locationSpeed: 8.5),
            .suppressedFastTransit(speedMetersPerSecond: 8.5)
        )

        // Invalid CoreLocation speed (-1) means speed unavailable -> must NOT suppress.
        guard case .notify = machine.evaluateEntry(
            place: place,
            at: now,
            calendar: Self.utcCalendar,
            locationSpeed: -1.0
        ) else {
            return XCTFail("Unavailable speed (-1) should allow notification")
        }
    }

    // MARK: - 3. Cooldown, Daily Cap, 7-Day Mute, Rollover & Idempotency Invariants

    func testAntiSpamCooldown4hDailyCap2RollingWindowAnd7DayMuteInvariants() {
        let store = InMemorySaveNearbyWakeupStateStore()
        let machine = SaveNearbyWakeupStateMachine(store: store)
        let t0 = Self.fixedDate(hour: 10, minute: 0)

        let placeA = makePlace(name: "Place A")
        let placeB = makePlace(name: "Place B")
        let placeC = makePlace(name: "Place C")
        let placeD = makePlace(name: "Place D")

        // 1. Place A fires at t0.
        guard case .notify = machine.evaluateEntry(place: placeA, at: t0, calendar: Self.utcCalendar) else {
            return XCTFail("Expected Place A to fire at t0")
        }

        // 2. Rapid duplicate entry on Place A (0s, 1s, 30s) -> idempotently suppressed by per-place mute.
        for offset in [0.0, 1.0, 30.0] {
            let decision = machine.evaluateEntry(
                place: placeA,
                at: t0.addingTimeInterval(offset),
                calendar: Self.utcCalendar
            )
            if case .suppressedPerPlaceMute = decision {
                // Expected
            } else {
                XCTFail("Expected rapid duplicate entry at +\(offset)s to be muted, got \(decision)")
            }
        }

        // 3. Place B at t0 + 3h59m59s -> suppressed by 4h global cooldown.
        let before4h = t0.addingTimeInterval(4 * 3_600 - 1)
        if case .suppressedCooldown4h = machine.evaluateEntry(place: placeB, at: before4h, calendar: Self.utcCalendar) {
            // Expected
        } else {
            XCTFail("Expected 4h cooldown suppression before 4h")
        }

        // 4. Place B at t0 + 4h -> allowed (2nd fire in rolling 24h).
        let at4h = t0.addingTimeInterval(4 * 3_600)
        guard case .notify = machine.evaluateEntry(place: placeB, at: at4h, calendar: Self.utcCalendar) else {
            return XCTFail("Expected Place B to fire at t0 + 4h")
        }

        // 5. Place C at t0 + 10h (> 4h after B, but already 2 fires in rolling 24h) -> daily cap!
        let at10h = t0.addingTimeInterval(10 * 3_600)
        XCTAssertEqual(
            machine.evaluateEntry(place: placeC, at: at10h, calendar: Self.utcCalendar),
            .suppressedDailyCap(count: 2)
        )

        // 6. Clock rollover: at t0 + 24h + 1s, t0 rolled off -> only 1 fire remains (at4h, 20h ago) -> Place C fires!
        let afterRollover = t0.addingTimeInterval(24 * 3_600 + 1)
        guard case .notify = machine.evaluateEntry(place: placeC, at: afterRollover, calendar: Self.utcCalendar) else {
            return XCTFail("Expected Place C to fire once t0 rolled out of the 24h window")
        }

        // 7. 7-day per-place mute on Place A: still muted at 6d 23h 59m, eligible at 7d + 1s.
        let before7d = t0.addingTimeInterval(7 * 24 * 3_600 - 60)
        if case .suppressedPerPlaceMute = machine.evaluateEntry(place: placeA, at: before7d, calendar: Self.utcCalendar) {
            // Expected
        } else {
            XCTFail("Expected Place A to stay muted until 7 full days pass")
        }

        let after7d = t0.addingTimeInterval(7 * 24 * 3_600 + 1)
        guard case .notify = machine.evaluateEntry(place: placeA, at: after7d, calendar: Self.utcCalendar) else {
            return XCTFail("Expected Place A to become eligible again after 7 days")
        }

        // 8. Slight backwards NTP clock jump (-60s) must not bypass 4h cooldown on Place D.
        let rolledBackClock = after7d.addingTimeInterval(-60)
        if case .suppressedCooldown4h = machine.evaluateEntry(place: placeD, at: rolledBackClock, calendar: Self.utcCalendar) {
            // Expected
        } else {
            XCTFail("Backwards clock skew should not bypass 4h cooldown")
        }
    }

    func testMergedPlaceAliasesAndManualMutePreventDoubleNotify() {
        let store = InMemorySaveNearbyWakeupStateStore()
        let machine = SaveNearbyWakeupStateMachine(store: store)
        let t0 = Self.fixedDate(hour: 10, minute: 0)
        let aliasID = UUID()

        let mergedPrimary = makePlace(name: "Primary", mergedPlaceIDs: [aliasID])
        let aliasCopy = makePlace(id: aliasID, name: "Alias Copy")

        guard case .notify = machine.evaluateEntry(place: mergedPrimary, at: t0, calendar: Self.utcCalendar) else {
            return XCTFail("Expected primary place to fire")
        }

        // Even 5 hours later (> 4h cooldown), entering the merged alias ID must remain muted for 7 days.
        let at5h = t0.addingTimeInterval(5 * 3_600)
        if case .suppressedPerPlaceMute = machine.evaluateEntry(place: aliasCopy, at: at5h, calendar: Self.utcCalendar) {
            // Expected
        } else {
            XCTFail("Merged alias ID should inherit 7-day mute")
        }
    }

    // MARK: - 4. Verifiable Copy & Deep-Link Payload Invariants

    func testVerifiableTraditionalChineseAndEnglishCopyFromRealProvenance() {
        let now = Self.fixedDate(year: 2026, month: 7, day: 15, hour: 14, minute: 0) // Wed 14:00
        let threeMonthsAgo = Self.fixedDate(year: 2026, month: 4, day: 15, hour: 14, minute: 0)
        let place = makePlace(
            name: "XX咖啡",
            sourcePlatform: .instagram,
            createdAt: threeMonthsAgo,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60 + 30)],
            bookingUrl: "https://inline.app/booking/xx-cafe",
            bookingProvider: "inline"
        )

        let zhContent = SaveNearbyWakeupCopyBuilder.build(
            for: place,
            at: now,
            calendar: Self.utcCalendar,
            language: .traditionalChinese
        )
        XCTAssertTrue(
            zhContent.body.contains("你 3 個月前從 Instagram 存的【XX咖啡】就在附近"),
            "Unexpected zh-Hant copy: \(zhContent.body)"
        )
        XCTAssertTrue(zhContent.body.contains("營業至 21:30"), "Missing closing time: \(zhContent.body)")
        XCTAssertTrue(zhContent.body.contains("可透過 inline 訂位"), "Missing booking provider: \(zhContent.body)")

        let enContent = SaveNearbyWakeupCopyBuilder.build(
            for: place,
            at: now,
            calendar: Self.utcCalendar,
            language: .english
        )
        XCTAssertTrue(enContent.body.contains("Saved 3 months ago from Instagram: XX咖啡 is nearby"))
        XCTAssertTrue(enContent.body.contains("Closes 21:30"))
        XCTAssertTrue(enContent.body.contains("Book via inline"))

        // Payload round-trip
        let parsed = SaveNearbyWakeupPayload(userInfo: zhContent.payload.userInfo)
        XCTAssertEqual(parsed, zhContent.payload)
        XCTAssertEqual(parsed?.placeID, place.id)
        XCTAssertEqual(parsed?.bookingURL?.absoluteString, "https://inline.app/booking/xx-cafe")
        XCTAssertEqual(parsed?.bookingProvider, "inline")
        XCTAssertEqual(zhContent.payload.userInfo["action"], "nearby_wakeup")
    }

    func testCopyNeverFabricatesUnverifiedQueueClaimsOrLeaksRawURLs() {
        let forbiddenPhrases = [
            "不用排隊", "免排隊", "不用等", "免等",
            "no line", "no wait", "zero wait", "skip the line", "no queue",
        ]
        let now = Self.fixedDate(hour: 14, minute: 0)
        let openPeriod = [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60)]
        let bookingVariants: [(String?, String?)] = [
            (nil, nil),
            ("https://inline.app/booking/demo", "inline"),
            ("https://opentable.com/r/demo", "opentable"),
            ("javascript:alert(1)", "bad"),
        ]

        for platform in SourcePlatform.allCases {
            for language in AppLanguage.allCases {
                for (bookingURL, bookingProvider) in bookingVariants {
                    let place = makePlace(
                        name: "Test Bistro",
                        sourcePlatform: platform,
                        openingPeriods: openPeriod,
                        bookingUrl: bookingURL,
                        bookingProvider: bookingProvider
                    )
                    let content = SaveNearbyWakeupCopyBuilder.build(
                        for: place,
                        at: now,
                        calendar: Self.utcCalendar,
                        language: language
                    )
                    let combined = "\(content.title) \(content.body)".lowercased()
                    for phrase in forbiddenPhrases {
                        XCTAssertFalse(
                            combined.contains(phrase),
                            "Forbidden unverified queue phrase '\(phrase)' found in: \(combined)"
                        )
                    }
                    XCTAssertFalse(combined.contains("https://"), "Raw URL must never appear in notification text")
                    XCTAssertFalse(combined.contains("javascript:"), "Invalid URL scheme leaked into text")
                    if bookingURL == "javascript:alert(1)" {
                        XCTAssertNil(content.payload.bookingURL, "Non-HTTP booking URL must be stripped")
                    }
                }
            }
        }
    }

    func testPayloadRejectsMalformedOrForeignNotifications() {
        XCTAssertNil(SaveNearbyWakeupPayload(userInfo: [:]))
        XCTAssertNil(SaveNearbyWakeupPayload(userInfo: ["action": "other", "placeId": UUID().uuidString]))
        XCTAssertNil(SaveNearbyWakeupPayload(userInfo: ["action": "nearby_wakeup", "placeId": "not-a-uuid"]))
    }

    // MARK: - 5. 2-Step Contextual Opt-In Policy

    func testTwoStepContextualAlwaysAuthorizationPolicy() {
        XCTAssertFalse(SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: 0))
        XCTAssertFalse(SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: 1))
        XCTAssertTrue(SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: 2))
        XCTAssertTrue(SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: 50))

        // Fewer than 2 places -> always ineligible, never prompts.
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .notDetermined, savedPlacesCount: 0), .ineligible)
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .notDetermined, savedPlacesCount: 1), .ineligible)
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .authorizedWhenInUse, savedPlacesCount: 1), .ineligible)

        // Step 1: notDetermined -> WhenInUse first (never jump straight to Always).
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .notDetermined, savedPlacesCount: 2), .requestedWhenInUse)
        // Step 2: authorizedWhenInUse -> upgrade to Always.
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .authorizedWhenInUse, savedPlacesCount: 2), .requestedAlways)
        // Already Always.
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .authorizedAlways, savedPlacesCount: 2), .alreadyAuthorizedAlways)
        // Denied / restricted.
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .denied, savedPlacesCount: 2), .denied)
        XCTAssertEqual(SaveAlwaysAuthorizationStep.resolve(status: .restricted, savedPlacesCount: 2), .denied)
    }

    // MARK: - 6. Coordinator End-to-End (Monitor Rotation, Delivery, Deep-Link, Sign-Out)

    func testCoordinatorMonitors20RegionsRotatesOnAnchorChangeAndDeliversOpenOnly() async {
        let suiteName = "savvy.wakeup.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stateStore = InMemorySaveNearbyWakeupStateStore()
        let fakeMonitor = FakeGeofenceMonitor(
            lastKnownLocation: CLLocation(latitude: Self.taipeiAnchor.latitude, longitude: Self.taipeiAnchor.longitude)
        )
        let fakeScheduler = FakeWakeupNotificationScheduler()
        let now = Self.fixedDate(hour: 14, minute: 0) // Wed 14:00

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: fakeScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .traditionalChinese }
        )

        // Default off: zero regions monitored.
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)

        let openNear = makePlace(
            name: "Open Near Cafe",
            latitude: 25.0331,
            longitude: 121.5655,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60)]
        )
        let closedNear = makePlace(
            name: "Closed Near Bar",
            latitude: 25.0332,
            longitude: 121.5656,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 18 * 60, closeMinutes: 23 * 60)]
        )
        let tokyoAnchor = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        let tokyoPlaces = makeGridPlaces(count: 25, around: tokyoAnchor)
        let taipeiFiller = makeGridPlaces(count: 25, around: Self.taipeiAnchor)
        let allPlaces = [openNear, closedNear] + taipeiFiller + tokyoPlaces

        defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)
        // Re-create enabled manager (avoids touching real LocationService in unit test).
        let enabledManager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: fakeScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .traditionalChinese }
        )

        enabledManager.syncMonitoredPlaces(allPlaces, ownerID: "user-1")
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 20)
        XCTAssertEqual(enabledManager.monitoredPlaceCount, 19)
        XCTAssertTrue(fakeMonitor.isMonitoringSignificantChanges)
        XCTAssertTrue(fakeMonitor.monitoredRegions.contains {
            $0.identifier == SaveNearbyWakeupPolicy.placeRegionIdentifier(for: openNear.id)
        })
        XCTAssertTrue(fakeMonitor.monitoredRegions.contains {
            $0.identifier == SaveNearbyWakeupPolicy.outerRecenterRegionIdentifier
        })

        // Enter closed shop -> 0 notifications scheduled.
        let closedDecision = await enabledManager.processRegionEntry(
            regionIdentifier: SaveNearbyWakeupPolicy.placeRegionIdentifier(for: closedNear.id),
            locationSpeed: 1.2
        )
        XCTAssertEqual(closedDecision, .suppressedClosed)
        XCTAssertEqual(fakeScheduler.scheduledContents.count, 0)

        // Enter open shop -> 1 notification scheduled with deep-link payload.
        let openDecision = await enabledManager.processRegionEntry(
            regionIdentifier: SaveNearbyWakeupPolicy.placeRegionIdentifier(for: openNear.id),
            locationSpeed: 1.2
        )
        guard case .notify(let scheduled) = openDecision else {
            return XCTFail("Expected openNear to notify, got \(openDecision)")
        }
        XCTAssertEqual(fakeScheduler.scheduledContents.count, 1)
        XCTAssertEqual(scheduled.payload.placeID, openNear.id)

        // Simulate tapping notification -> pendingOpenedPlaceID populated and consumed cleanly.
        enabledManager.handleNotificationTap(userInfo: scheduled.payload.userInfo)
        XCTAssertEqual(enabledManager.pendingOpenedPlaceID, openNear.id)
        XCTAssertEqual(enabledManager.consumePendingOpenedPlaceID(), openNear.id)
        XCTAssertNil(enabledManager.pendingOpenedPlaceID)

        // Rotate anchor to Tokyo (simulating outer exit / significant location change).
        let rotatedPlan = enabledManager.refreshMonitoredRegionsIfPossible(anchorOverride: tokyoAnchor)
        XCTAssertEqual(rotatedPlan.totalRegionCount, 20)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 20)
        let tokyoIDSet = Set(tokyoPlaces.map(\.id))
        XCTAssertTrue(
            rotatedPlan.placeFences.allSatisfy { tokyoIDSet.contains($0.placeID) },
            "Rotating anchor to Tokyo should monitor Tokyo's 19 nearest places"
        )

        // Sign out / account switch -> stops all regions and clears state.
        enabledManager.handleAccountChange(currentUserId: nil)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)
        XCTAssertFalse(fakeMonitor.isMonitoringSignificantChanges)
        XCTAssertEqual(enabledManager.monitoredPlaceCount, 0)
    }

    func testPlannerNormalizesGCJ02AndBD09CoordinatesToWGS84BeforeCreatingGeofences() {
        // Shanghai coordinates where GCJ-02 and BD-09 differ from WGS-84 by hundreds of meters (>200m fence radius).
        let amapPlace = makePlace(
            name: "Shanghai Amap Cafe",
            latitude: 31.2304,
            longitude: 121.4737,
            coordinateSystem: .gcj02
        )
        let baiduPlace = makePlace(
            name: "Shanghai Baidu Bakery",
            latitude: 31.2304,
            longitude: 121.4737,
            coordinateSystem: .bd09
        )

        let amapWGS84 = amapPlace.wgs84Coordinate
        let baiduWGS84 = baiduPlace.wgs84Coordinate

        // Confirm test fixture actually has a >200m datum shift so the regression assertion is non-trivial.
        let amapShiftMeters = CLLocation(latitude: amapPlace.latitude, longitude: amapPlace.longitude)
            .distance(from: CLLocation(latitude: amapWGS84.latitude, longitude: amapWGS84.longitude))
        let baiduShiftMeters = CLLocation(latitude: baiduPlace.latitude, longitude: baiduPlace.longitude)
            .distance(from: CLLocation(latitude: baiduWGS84.latitude, longitude: baiduWGS84.longitude))
        XCTAssertGreaterThan(amapShiftMeters, SaveNearbyWakeupPolicy.defaultFenceRadiusMeters)
        XCTAssertGreaterThan(baiduShiftMeters, SaveNearbyWakeupPolicy.defaultFenceRadiusMeters)

        let plan = SaveNearbyWakeupFencePlanner.planFences(
            places: [amapPlace, baiduPlace],
            anchor: amapWGS84
        )
        let regionsByID = Dictionary(uniqueKeysWithValues: plan.makeCircularRegions().map { ($0.identifier, $0) })

        let amapRegion = regionsByID[SaveNearbyWakeupPolicy.placeRegionIdentifier(for: amapPlace.id)]
        XCTAssertNotNil(amapRegion)
        XCTAssertEqual(amapRegion?.center.latitude ?? 0, amapWGS84.latitude, accuracy: 1e-6)
        XCTAssertEqual(amapRegion?.center.longitude ?? 0, amapWGS84.longitude, accuracy: 1e-6)

        let baiduRegion = regionsByID[SaveNearbyWakeupPolicy.placeRegionIdentifier(for: baiduPlace.id)]
        XCTAssertNotNil(baiduRegion)
        XCTAssertEqual(baiduRegion?.center.latitude ?? 0, baiduWGS84.latitude, accuracy: 1e-6)
        XCTAssertEqual(baiduRegion?.center.longitude ?? 0, baiduWGS84.longitude, accuracy: 1e-6)

        // Anchor at amapWGS84 should see amapPlace at ~0m (not shifted by the GCJ-02 offset).
        XCTAssertEqual(plan.placeFences.first?.placeID, amapPlace.id)
        XCTAssertLessThan(plan.placeFences.first?.distanceMeters ?? .infinity, 1.0)
    }

    func testDeniedNotificationPermissionDisablesRemindersPreservesBudgetsAndSurfacesRecoveryCopy() async {
        let suiteName = "savvy.wakeup.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stateStore = InMemorySaveNearbyWakeupStateStore()
        let fakeMonitor = FakeGeofenceMonitor(
            lastKnownLocation: CLLocation(latitude: Self.taipeiAnchor.latitude, longitude: Self.taipeiAnchor.longitude)
        )
        let fakeScheduler = FakeWakeupNotificationScheduler()
        fakeScheduler.authStatus = .denied
        let now = Self.fixedDate(hour: 14, minute: 0) // Wed 14:00

        let openPlace1 = makePlace(
            name: "Open Cafe 1",
            latitude: 25.0331,
            longitude: 121.5655,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60)]
        )
        let openPlace2 = makePlace(
            name: "Open Cafe 2",
            latitude: 25.0335,
            longitude: 121.5659,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60)]
        )

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: fakeScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .english }
        )

        // Opting in when notification permission is denied must keep reminders disabled and monitor 0 regions.
        let enabledResult = await manager.setEnabled(true, places: [openPlace1, openPlace2], ownerID: "user-1")
        XCTAssertFalse(enabledResult)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertTrue(manager.blockedByDeniedNotifications)
        XCTAssertFalse(defaults.bool(forKey: SaveNearbyWakeupManager.enabledDefaultsKey))
        XCTAssertEqual(manager.notificationAuthorizationStatus, .denied)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)
        XCTAssertFalse(fakeMonitor.isMonitoringSignificantChanges)

        // Denied notification copy surfaces iOS Settings guidance even when Always location is granted.
        let deniedEN = SaveNearbyWakeupCopy.toggleDetail(
            enabled: false,
            isEligible: true,
            authorizationStatus: .authorizedAlways,
            notificationAuthorizationStatus: .denied,
            language: .english
        )
        XCTAssertTrue(deniedEN.contains("Notifications are off in iOS Settings"))
        let deniedZH = SaveNearbyWakeupCopy.toggleDetail(
            enabled: true,
            isEligible: true,
            authorizationStatus: .authorizedAlways,
            notificationAuthorizationStatus: .denied,
            language: .traditionalChinese
        )
        XCTAssertTrue(deniedZH.contains("通知權限未開啟"))

        // If reminders were previously enabled and notifications are later revoked in iOS Settings,
        // region entry must suppress WITHOUT consuming cooldown/daily-cap/7-day-mute budgets.
        defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)
        let previouslyEnabled = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: fakeScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .english }
        )
        previouslyEnabled.syncMonitoredPlaces([openPlace1, openPlace2], ownerID: "user-1")

        let suppressed = await previouslyEnabled.processRegionEntry(
            regionIdentifier: SaveNearbyWakeupPolicy.placeRegionIdentifier(for: openPlace1.id),
            locationSpeed: 1.0
        )
        XCTAssertEqual(suppressed, .suppressedNotificationsDenied)
        XCTAssertEqual(fakeScheduler.scheduledContents.count, 0)
        XCTAssertTrue(stateStore.load().recentFireTimestamps.isEmpty)
        XCTAssertTrue(stateStore.load().mutedPlacesUntil.isEmpty)

        // Once the user re-enables notifications in iOS Settings, the very next entry succeeds.
        fakeScheduler.authStatus = .authorized
        let delivered = await previouslyEnabled.processRegionEntry(
            regionIdentifier: SaveNearbyWakeupPolicy.placeRegionIdentifier(for: openPlace1.id),
            locationSpeed: 1.0
        )
        guard case .notify(let content) = delivered else {
            return XCTFail("Expected delivery after notifications re-authorized, got \(delivered)")
        }
        XCTAssertEqual(content.payload.placeID, openPlace1.id)
        XCTAssertEqual(fakeScheduler.scheduledContents.count, 1)
    }

    func testInFlightOptInInvalidatedByAccountChangeOrDisableBeforeResuming() async {
        let suiteName = "savvy.wakeup.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stateStore = InMemorySaveNearbyWakeupStateStore()
        let fakeMonitor = FakeGeofenceMonitor(
            lastKnownLocation: CLLocation(latitude: Self.taipeiAnchor.latitude, longitude: Self.taipeiAnchor.longitude)
        )
        let suspendingScheduler = SuspendingWakeupNotificationScheduler()
        let now = Self.fixedDate(hour: 14, minute: 0)

        let userAPlaces = [
            makePlace(name: "User A Cafe 1", latitude: 25.0331, longitude: 121.5655),
            makePlace(name: "User A Cafe 2", latitude: 25.0335, longitude: 121.5659)
        ]

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: suspendingScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .english }
        )

        // Scenario 1: Account switches while notification permission prompt is awaiting completion.
        let switchTask = Task {
            await manager.setEnabled(true, places: userAPlaces, ownerID: "user-A")
        }
        await suspendingScheduler.waitUntilRequestStarted()
        manager.handleAccountChange(currentUserId: "user-B")
        suspendingScheduler.resumeAuthorization(granted: true)

        let switchResult = await switchTask.value
        XCTAssertFalse(switchResult, "Stale opt-in from user-A must abort after account switch")
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(defaults.bool(forKey: SaveNearbyWakeupManager.enabledDefaultsKey))
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)
        XCTAssertFalse(fakeMonitor.isMonitoringSignificantChanges)

        // Scenario 2: User signs out (nil) while notification prompt is suspended.
        let signOutTask = Task {
            await manager.setEnabled(true, places: userAPlaces, ownerID: "user-B")
        }
        await suspendingScheduler.waitUntilRequestStarted()
        manager.handleAccountChange(currentUserId: nil)
        suspendingScheduler.resumeAuthorization(granted: true)

        let signOutResult = await signOutTask.value
        XCTAssertFalse(signOutResult, "Stale opt-in must abort after sign-out")
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)

        // Scenario 3: User toggles OFF while an earlier toggle-ON prompt is suspended.
        let disableTask = Task {
            await manager.setEnabled(true, places: userAPlaces, ownerID: "user-B")
        }
        await suspendingScheduler.waitUntilRequestStarted()
        let offResult = await manager.setEnabled(false, places: userAPlaces, ownerID: "user-B")
        XCTAssertFalse(offResult)
        suspendingScheduler.resumeAuthorization(granted: true)

        let staleOnResult = await disableTask.value
        XCTAssertFalse(staleOnResult, "Stale toggle-ON must not re-enable after user toggled OFF")
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(fakeMonitor.monitoredRegions.count, 0)
    }

    func testDenseClusterOuterRecenterRotatesBeforePassingRunnerUpAndEvaluatesNewlyEnteredFence() async {
        // 19 places clustered 100m south (behind the user), and the 20th excluded place 250m north (ahead).
        let anchor = Self.taipeiAnchor
        let metersPerLatDegree = 111_320.0
        let behindPlaces = (0..<19).map { idx in
            makePlace(
                name: "Behind Spot \(idx)",
                latitude: anchor.latitude - (100.0 + Double(idx) * 2.0) / metersPerLatDegree,
                longitude: anchor.longitude
            )
        }
        let runnerUpAhead = makePlace(
            name: "Runner-Up Open Cafe",
            latitude: anchor.latitude + 250.0 / metersPerLatDegree,
            longitude: anchor.longitude,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 9 * 60, closeMinutes: 21 * 60)]
        )
        let allPlaces = behindPlaces + [runnerUpAhead]

        let initialPlan = SaveNearbyWakeupFencePlanner.planFences(places: allPlaces, anchor: anchor)
        XCTAssertEqual(initialPlan.placeFences.count, 19)
        XCTAssertFalse(initialPlan.placeFences.contains { $0.placeID == runnerUpAhead.id })
        let outerRadius = initialPlan.outerRecenterFence?.radiusMeters ?? .infinity
        XCTAssertEqual(
            outerRadius,
            SaveNearbyWakeupPolicy.minOuterRecenterRadiusMeters,
            accuracy: 0.5,
            "Ultra-dense runner-up at 250m must shrink outer re-center fence to the 100m floor rather than 500m"
        )

        // For a moderately dense runner-up at 600m, outer radius must be <= 400m (<= runnerUp - 200m entry boundary).
        let runnerUp600m = makePlace(
            name: "Runner-Up 600m",
            latitude: anchor.latitude + 600.0 / metersPerLatDegree,
            longitude: anchor.longitude
        )
        let mediumPlan = SaveNearbyWakeupFencePlanner.planFences(places: behindPlaces + [runnerUp600m], anchor: anchor)
        XCTAssertLessThanOrEqual(
            mediumPlan.outerRecenterFence?.radiusMeters ?? .infinity,
            305.0,
            "Outer fence must rotate before entering the 600m runner-up's 200m boundary"
        )

        // End-to-end: user walks 110m north (exiting the 100m outer fence, now 140m from runnerUpAhead -> inside its 200m fence).
        let suiteName = "savvy.wakeup.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)

        let stateStore = InMemorySaveNearbyWakeupStateStore()
        let fakeMonitor = FakeGeofenceMonitor(
            lastKnownLocation: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)
        )
        let fakeScheduler = FakeWakeupNotificationScheduler()
        let now = Self.fixedDate(hour: 14, minute: 0) // Wed 14:00

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: stateStore,
            monitor: fakeMonitor,
            notificationScheduler: fakeScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .english }
        )
        manager.syncMonitoredPlaces(allPlaces, ownerID: "user-1")
        XCTAssertFalse(fakeMonitor.monitoredRegions.contains {
            $0.identifier == SaveNearbyWakeupPolicy.placeRegionIdentifier(for: runnerUpAhead.id)
        })

        let exitCoordinate = CLLocationCoordinate2D(
            latitude: anchor.latitude + 110.0 / metersPerLatDegree,
            longitude: anchor.longitude
        )
        let rotatedPlan = await manager.handleOuterRecenterExit(anchorOverride: exitCoordinate, locationSpeed: 1.2)
        XCTAssertTrue(rotatedPlan.placeFences.contains { $0.placeID == runnerUpAhead.id })
        XCTAssertEqual(fakeScheduler.scheduledContents.count, 1)
        XCTAssertEqual(fakeScheduler.scheduledContents.first?.payload.placeID, runnerUpAhead.id)

        // Significant-location update path must also rotate and evaluate newly included fences containing the user.
        let sigSuite = "savvy.wakeup.tests.\(UUID().uuidString)"
        let sigDefaults = UserDefaults(suiteName: sigSuite)!
        defer { sigDefaults.removePersistentDomain(forName: sigSuite) }
        sigDefaults.set(true, forKey: SaveNearbyWakeupManager.enabledDefaultsKey)

        let sigMonitor = FakeGeofenceMonitor(
            lastKnownLocation: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)
        )
        let sigScheduler = FakeWakeupNotificationScheduler()
        let sigManager = SaveNearbyWakeupManager(
            userDefaults: sigDefaults,
            stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: sigMonitor,
            notificationScheduler: sigScheduler,
            nowProvider: { now },
            calendarProvider: { Self.utcCalendar },
            languageProvider: { .english }
        )
        sigManager.syncMonitoredPlaces(allPlaces, ownerID: "user-1")
        let sigLocation = CLLocation(
            coordinate: exitCoordinate,
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: 10,
            course: 0,
            speed: 1.2,
            timestamp: now
        )
        let sigPlan = await sigManager.handleLocationUpdate(sigLocation)
        XCTAssertTrue(sigPlan.placeFences.contains { $0.placeID == runnerUpAhead.id })
        XCTAssertEqual(sigScheduler.scheduledContents.count, 1)
        XCTAssertEqual(sigScheduler.scheduledContents.first?.payload.placeID, runnerUpAhead.id)
    }

    // MARK: - 7. /100x Hot-Path Latency Benchmark (N=500 & N=2,000)

    func testHotPathSelectionBenchmarkAt500And2000Places() {
        /// Naive baseline: allocates `CLLocation` per place and full-sorts all N candidates.
        func naivePlanPlaceIDs(places: [Place], anchor: CLLocationCoordinate2D) -> [UUID] {
            let anchorLocation = CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)
            return places
                .filter { $0.status != .visited && SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
                .map { place in
                    (place.id, anchorLocation.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude)))
                }
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                    return lhs.0.uuidString < rhs.0.uuidString
                }
                .prefix(19)
                .map(\.0)
        }

        func exactHaversineIDs(places: [Place], anchor: CLLocationCoordinate2D) -> [UUID] {
            let d2r = Double.pi / 180.0
            let lat1 = anchor.latitude * d2r
            let lon1 = anchor.longitude * d2r
            let cosLat1 = cos(lat1)
            return places
                .filter { $0.status != .visited && SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
                .map { place -> (UUID, Double) in
                    let lat2 = place.latitude * d2r
                    let halfDLat = sin((lat2 - lat1) * 0.5)
                    let halfDLon = sin((place.longitude * d2r - lon1) * 0.5)
                    let h = halfDLat * halfDLat + cosLat1 * cos(lat2) * halfDLon * halfDLon
                    return (place.id, h)
                }
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                    return lhs.0.uuidString < rhs.0.uuidString
                }
                .prefix(19)
                .map(\.0)
        }

        for count in [500, 2_000] {
            let places = makeGridPlaces(count: count, around: Self.taipeiAnchor)
            let iterations = 200

            // Warmup & exactness check against unpruned full-sort spherical geodesic reference.
            let referenceIDs = exactHaversineIDs(places: places, anchor: Self.taipeiAnchor)
            let optimizedIDs = SaveNearbyWakeupFencePlanner.planFences(places: places, anchor: Self.taipeiAnchor).placeFences.map(\.placeID)
            XCTAssertEqual(optimizedIDs, referenceIDs, "Optimized planner diverged from exact geodesic reference at N=\(count)")

            let naiveStart = CFAbsoluteTimeGetCurrent()
            for _ in 0..<iterations {
                _ = naivePlanPlaceIDs(places: places, anchor: Self.taipeiAnchor)
            }
            let naiveMs = (CFAbsoluteTimeGetCurrent() - naiveStart) * 1000.0 / Double(iterations)

            let optStart = CFAbsoluteTimeGetCurrent()
            let cachedPoints = SaveNearbyWakeupFencePlanner.makeGeoPoints(from: places)
            for _ in 0..<iterations {
                _ = SaveNearbyWakeupFencePlanner.planFences(points: cachedPoints, anchor: Self.taipeiAnchor)
            }
            let optMs = (CFAbsoluteTimeGetCurrent() - optStart) * 1000.0 / Double(iterations)

            let speedup = naiveMs / max(optMs, 1e-6)
            print(String(
                format: "[100x-bench] N=%d: naive=%.4f ms/op, optimized_pod=%.4f ms/op, speedup=%.1fx",
                count, naiveMs, optMs, speedup
            ))
            XCTAssertLessThan(optMs, naiveMs, "Optimized planner must beat naive baseline at N=\(count)")
        }
    }

    // MARK: - 13. Proactive 3-Place Alert Prompt Policy & Coordinator Invariants

    func testProactivePromptPolicyMilestoneBoundariesAndFailClosedGuards() {
        XCTAssertEqual(SaveNearbyWakeupPolicy.proactivePromptSavedPlacesCount, 3)

        for count in [-5, -1, 0, 1, 2] {
            let decision = SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: count,
                isEnabled: false,
                hasResponded: false,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .notDetermined
            )
            XCTAssertEqual(
                decision,
                .ineligibleBelowMilestone(requiredPlaces: 3),
                "Expected count \(count) to stay below 3-place prompt threshold"
            )
        }

        for count in [3, 4, 5, 50] {
            let decision = SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: count,
                isEnabled: false,
                hasResponded: false,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .authorizedWhenInUse
            )
            XCTAssertEqual(decision, .eligible, "Expected count \(count) to qualify")
        }

        XCTAssertEqual(
            SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: 5,
                isEnabled: false,
                hasResponded: false,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .notDetermined,
                isReviewerDemo: true
            ),
            .ineligibleReviewerDemo
        )
        XCTAssertEqual(
            SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: 5,
                isEnabled: false,
                hasResponded: false,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .notDetermined,
                isAutomatedTestRun: true
            ),
            .ineligibleAutomatedTest
        )
        XCTAssertEqual(
            SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: 5,
                isEnabled: true,
                hasResponded: false,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .authorizedAlways
            ),
            .ineligibleAlreadyEnabled
        )
        XCTAssertEqual(
            SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: 5,
                isEnabled: false,
                hasResponded: true,
                notificationAuthorizationStatus: .authorized,
                locationAuthorizationStatus: .notDetermined
            ),
            .ineligibleAlreadyResponded
        )
        XCTAssertEqual(
            SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                savedPlacesCount: 5,
                isEnabled: false,
                hasResponded: false,
                notificationAuthorizationStatus: .denied,
                locationAuthorizationStatus: .notDetermined
            ),
            .ineligibleNotificationsDenied
        )
        for deniedLocation in [CLAuthorizationStatus.denied, .restricted] {
            XCTAssertEqual(
                SaveNearbyWakeupPolicy.evaluateProactivePrompt(
                    savedPlacesCount: 5,
                    isEnabled: false,
                    hasResponded: false,
                    notificationAuthorizationStatus: .authorized,
                    locationAuthorizationStatus: deniedLocation
                ),
                .ineligibleLocationDenied
            )
        }
    }

    func testProactivePromptDefersWhileModalOpenThenPresentsAndPersistsDismissal() async {
        let suiteName = "savvy.tests.nearbyPrompt.dismiss.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let monitor = FakeGeofenceMonitor(lastKnownLocation: CLLocation(latitude: 25.0330, longitude: 121.5654))
        let scheduler = FakeWakeupNotificationScheduler()
        scheduler.authStatus = .authorized
        var queuedCallbackCount = 0

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor,
            notificationScheduler: scheduler,
            automatedTestProvider: { false },
            locationAuthorizationStatusProvider: { .authorizedWhenInUse },
            onProactivePromptQueued: { queuedCallbackCount += 1 }
        )

        XCTAssertFalse(manager.hasPendingOrPresentedProactivePrompt)
        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 2), .ineligibleBelowMilestone(requiredPlaces: 3))
        XCTAssertFalse(manager.hasPendingProactivePrompt)
        XCTAssertFalse(manager.hasPendingOrPresentedProactivePrompt)
        XCTAssertEqual(queuedCallbackCount, 0)

        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 3), .eligible)
        XCTAssertTrue(manager.hasPendingProactivePrompt)
        XCTAssertTrue(manager.hasPendingOrPresentedProactivePrompt)
        XCTAssertEqual(queuedCallbackCount, 1)

        // While a sheet/modal is active, defer without losing the queued prompt.
        let deferred = await manager.presentPendingProactivePromptIfReady(
            savedPlacesCount: 3,
            canPresentNow: { false }
        )
        XCTAssertEqual(deferred, .deferredUntilChromeClears)
        XCTAssertTrue(manager.hasPendingProactivePrompt)
        XCTAssertTrue(manager.hasPendingOrPresentedProactivePrompt)
        XCTAssertFalse(manager.isProactivePromptPresented)

        // Once chrome clears, present the native alert.
        let presented = await manager.presentPendingProactivePromptIfReady(
            savedPlacesCount: 3,
            canPresentNow: { true }
        )
        XCTAssertEqual(presented, .eligible)
        XCTAssertTrue(manager.isProactivePromptPresented)
        XCTAssertFalse(manager.hasPendingProactivePrompt)
        XCTAssertTrue(manager.hasPendingOrPresentedProactivePrompt)

        // Tapping "Not Now" persists responded state so it never prompts again.
        manager.dismissProactivePrompt()
        XCTAssertFalse(manager.isProactivePromptPresented)
        XCTAssertFalse(manager.hasPendingOrPresentedProactivePrompt)
        XCTAssertTrue(manager.hasRespondedToProactivePrompt)
        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 4), .ineligibleAlreadyResponded)
    }

    func testProactivePromptAcceptEnablesMonitoringAndBlocksRePrompting() async {
        let suiteName = "savvy.tests.nearbyPrompt.accept.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let anchor = CLLocation(latitude: 25.0330, longitude: 121.5654)
        let monitor = FakeGeofenceMonitor(lastKnownLocation: anchor)
        let scheduler = FakeWakeupNotificationScheduler()
        scheduler.authStatus = .authorized

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor,
            notificationScheduler: scheduler,
            automatedTestProvider: { false },
            locationAuthorizationStatusProvider: { .authorizedAlways }
        )
        let places = makeGridPlaces(count: 3)

        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 3), .eligible)
        let decision = await manager.presentPendingProactivePromptIfReady(
            savedPlacesCount: 3,
            canPresentNow: { true }
        )
        XCTAssertEqual(decision, .eligible)
        XCTAssertTrue(manager.isProactivePromptPresented)

        let enabled = await manager.acceptProactivePrompt(
            places: places,
            ownerID: "user-a",
            currentLocation: anchor
        )
        XCTAssertTrue(enabled)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.isProactivePromptPresented)
        XCTAssertTrue(manager.hasRespondedToProactivePrompt)
        XCTAssertEqual(manager.monitoredPlaceCount, 3)

        // Turning it off later must NOT re-trigger the one-time proactive alert.
        _ = await manager.setEnabled(false, places: places)
        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 4), .ineligibleAlreadyResponded)
    }

    func testProactivePromptCancelsOnDeniedNotificationsRefreshAndAccountSwitch() async {
        let suiteName = "savvy.tests.nearbyPrompt.cancel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let monitor = FakeGeofenceMonitor(lastKnownLocation: nil)
        let scheduler = FakeWakeupNotificationScheduler()
        scheduler.authStatus = .denied

        let manager = SaveNearbyWakeupManager(
            userDefaults: defaults,
            stateStore: InMemorySaveNearbyWakeupStateStore(),
            monitor: monitor,
            notificationScheduler: scheduler,
            automatedTestProvider: { false },
            locationAuthorizationStatusProvider: { .authorizedWhenInUse }
        )

        // Initially cached status is .notDetermined -> queues, then async refresh catches .denied.
        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 3), .eligible)
        let deniedResult = await manager.presentPendingProactivePromptIfReady(
            savedPlacesCount: 3,
            canPresentNow: { true }
        )
        XCTAssertEqual(deniedResult, .ineligibleNotificationsDenied)
        XCTAssertFalse(manager.isProactivePromptPresented)
        XCTAssertFalse(manager.hasPendingProactivePrompt)

        // Account switch clears any queued prompt so Account A cannot leak to Account B.
        scheduler.authStatus = .authorized
        await manager.refreshNotificationAuthorizationStatus()
        manager.handleAccountChange(currentUserId: "user-a")
        XCTAssertEqual(manager.queueProactivePromptIfEligible(savedPlacesCount: 3), .eligible)
        XCTAssertTrue(manager.hasPendingProactivePrompt)

        manager.handleAccountChange(currentUserId: "user-b")
        XCTAssertFalse(manager.hasPendingProactivePrompt)
        let afterSwitch = await manager.presentPendingProactivePromptIfReady(
            savedPlacesCount: 3,
            canPresentNow: { true }
        )
        XCTAssertEqual(afterSwitch, .noPendingPrompt)
    }

    func testProactivePromptLocalizedCopyCoversAllLanguages() {
        for language in AppLanguage.allCases {
            let title = SaveNearbyWakeupCopy.proactivePromptTitle(language: language)
            let message = SaveNearbyWakeupCopy.proactivePromptMessage(language: language)
            let enable = SaveNearbyWakeupCopy.proactivePromptEnableButton(language: language)
            let dismiss = SaveNearbyWakeupCopy.proactivePromptDismissButton(language: language)
            XCTAssertFalse(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertTrue(message.contains("200m"), "Expected 200m radius in \(language) prompt message")
            XCTAssertFalse(enable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(dismiss.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

// MARK: - Test Doubles

@MainActor
private final class FakeGeofenceMonitor: SaveGeofenceRegionMonitoring {
    var monitoredRegions: Set<CLRegion> = []
    var isCircularRegionMonitoringAvailable: Bool = true
    var lastKnownLocation: CLLocation?
    var isMonitoringSignificantChanges: Bool = false

    init(lastKnownLocation: CLLocation?) {
        self.lastKnownLocation = lastKnownLocation
    }

    func startMonitoring(for region: CLRegion) {
        monitoredRegions.insert(region)
    }

    func stopMonitoring(for region: CLRegion) {
        monitoredRegions.remove(region)
    }

    func startMonitoringSignificantLocationChanges() {
        isMonitoringSignificantChanges = true
    }

    func stopMonitoringSignificantLocationChanges() {
        isMonitoringSignificantChanges = false
    }
}

@MainActor
private final class FakeWakeupNotificationScheduler: SaveWakeupNotificationScheduling {
    var authStatus: UNAuthorizationStatus = .authorized
    var scheduledContents: [SaveNearbyWakeupNotificationContent] = []

    func authorizationStatus() async -> UNAuthorizationStatus {
        authStatus
    }

    func requestAuthorization() async -> Bool {
        authStatus == .authorized
    }

    func schedule(_ content: SaveNearbyWakeupNotificationContent) async throws {
        scheduledContents.append(content)
    }
}

@MainActor
private final class SuspendingWakeupNotificationScheduler: SaveWakeupNotificationScheduling {
    var authStatus: UNAuthorizationStatus = .authorized
    var scheduledContents: [SaveNearbyWakeupNotificationContent] = []
    private var authContinuation: CheckedContinuation<Bool, Never>?
    private var startedContinuation: CheckedContinuation<Void, Never>?

    func authorizationStatus() async -> UNAuthorizationStatus {
        authStatus
    }

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            authContinuation = continuation
            startedContinuation?.resume()
            startedContinuation = nil
        }
    }

    func waitUntilRequestStarted() async {
        if authContinuation != nil { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func resumeAuthorization(granted: Bool) {
        authStatus = granted ? .authorized : .denied
        let cont = authContinuation
        authContinuation = nil
        cont?.resume(returning: granted)
    }

    func schedule(_ content: SaveNearbyWakeupNotificationContent) async throws {
        scheduledContents.append(content)
    }
}
