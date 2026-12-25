import CoreLocation
import Foundation

/// Only the fields needed to match a venue on this device. Never cache a post
/// body, a friend's identity or a list of their venues in the saved-place store.
struct SaveFriendReminderPoint: Decodable {
    let latitude: Double
    let longitude: Double
    var coordinate_system: PlaceCoordinateSystem? = nil
    var location_provider: PlaceMatchProvider? = nil
    var google_place_id: String? = nil
    var provider_place_id: String? = nil

    static func venueKey(googleID: String?, provider: PlaceMatchProvider?, providerID: String?) -> String? {
        if let id = googleID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return "google_places:\(id)"
        }
        guard let provider, let id = providerID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        return "\(provider.rawValue):\(id)"
    }

    var venueKey: String? {
        Self.venueKey(googleID: google_place_id, provider: location_provider, providerID: provider_place_id)
    }

    static func key(_ place: Place) -> String? {
        venueKey(googleID: place.googlePlaceId, provider: place.locationProvider, providerID: place.providerPlaceId)
    }

    /// A moved branch, another account or a different provider cannot inherit an old alert.
    static func token(owner: String, key: String, coordinate: CLLocationCoordinate2D) -> UUID {
        let lat = Int64((coordinate.latitude * 100_000).rounded())
        let lon = Int64((coordinate.longitude * 100_000).rounded())
        return SaveRecipientPlaceIdentity.id(source: "nearby-friend:\(key):\(lat):\(lon)", ownerSubject: owner)
    }

    /// Common venue mute identity shared across personal and friend reminders so
    /// switching which type monitors a venue preserves its 7-day mute window.
    static func muteID(key: String) -> UUID {
        SaveRecipientPlaceIdentity.id(source: "nearby-venue-mute:\(key)", ownerSubject: nil)
    }

    static func muteID(for place: Place) -> UUID? {
        key(place).map(muteID(key:))
    }

    func geoPoint(owner: String) -> SaveNearbyWakeupGeoPoint? {
        guard let key = venueKey,
              Place.supportsMapProjection(coordinate_system ?? .wgs84, provider: location_provider),
              SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: latitude, longitude: longitude) else { return nil }
        let coordinate = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: latitude, longitude: longitude, coordinateSystem: (coordinate_system ?? .wgs84).rawValue
        )
        guard SaveNearbyWakeupPolicy.hasValidCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude) else { return nil }
        return .init(placeID: Self.token(owner: owner, key: key, coordinate: .init(latitude: coordinate.latitude, longitude: coordinate.longitude)),
                     latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

struct SaveFriendReminderPage: Decodable {
    let items: [SaveFriendReminderPoint]
    let nextCursor: String?

    @MainActor
    static func load(owner: String) async throws -> [SaveFriendReminderPoint] {
        let auth = PrivyAuthService.shared
        let generation = auth.sessionGeneration
        func current() -> Bool {
            auth.currentUserId == owner && auth.sessionGeneration == generation && !auth.isReviewerDemo && !Task.isCancelled
        }
        guard current() else { throw CancellationError() }
        return try await SAVEPendingImportSessionScope.$current.withValue((generation: generation, owner: owner)) {
            var results: [SaveFriendReminderPoint] = []
            var seen = Set<String>()
            var cursor: String?
            repeat {
                let page = try await SupabaseService.shared.fetchFriendReminderPage(cursor: cursor)
                guard current() else { throw CancellationError() }
                results += page.items
                cursor = page.nextCursor
                if let cursor, !seen.insert(cursor).inserted { throw URLError(.cannotParseResponse) }
            } while cursor != nil
            return results
        }
    }
}

extension SaveNearbyWakeupPolicy {
    nonisolated static let friendPrefix = regionIdentifierPrefix + "friend."
    nonisolated static func friendID(_ identifier: String) -> UUID? {
        guard identifier.hasPrefix(friendPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(friendPrefix.count)))
    }
}

extension SaveNearbyWakeupCopyBuilder {
    static func friend(token: UUID, language: AppLanguage) -> SaveNearbyWakeupNotificationContent {
        .init(identifier: SaveNearbyWakeupPolicy.friendPrefix + token.uuidString,
              title: language.localized(english: "A friend’s pick is nearby", traditionalChinese: "附近有朋友推薦的地點",
                                         simplifiedChinese: "附近有朋友推荐的地点", japanese: "近くに友だちのおすすめがあります",
                                         korean: "근처에 친구가 추천한 장소가 있어요"),
              body: language.localized(english: "Open the map to see their recommendation.", traditionalChinese: "打開地圖看看朋友的推薦。",
                                       simplifiedChinese: "打开地图看看朋友的推荐。", japanese: "地図でおすすめを確認しましょう。",
                                       korean: "지도를 열어 친구의 추천을 확인하세요."),
              payload: .init(placeID: token, isFriend: true))
    }
}
