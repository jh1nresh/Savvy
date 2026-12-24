#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import XCTest
@testable import SAVE

@MainActor
final class LiveFriendMapPlacesTests: XCTestCase {
    private let firstID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let secondID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let thirdID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let fourthID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!

    func testDifferentAuthorsAtSameVenueKeepEveryPostAndStablePin() {
        let posts = [post(id: firstID, author: "Author A"), post(id: secondID, author: "Author B")]
        let values = LiveFriendMapPlace.projections(posts: posts)
        XCTAssertEqual(values.map(\.postID), [firstID, secondID])
        XCTAssertEqual(values.map(\.authorName), ["Author A", "Author B"])
        XCTAssertEqual(Set(values.map { $0.pin.id }).count, 2)
        XCTAssertEqual(values.map { $0.pin.id }, LiveFriendMapPlace.projections(posts: posts).map { $0.pin.id })
        XCTAssertEqual(values.map { $0.pin.place.name }, ["Fixture Cafe", "Fixture Cafe"])
    }

    func testVisitAndShareLabelsReflectSenderStatusWithoutRecommendationClaim() throws {
        let visited = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(status: .visited)]).first)
        let shared = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(status: .wantToGo)]).first)
        XCTAssertTrue(visited.hasVisited)
        XCTAssertFalse(shared.hasVisited)
        XCTAssertEqual(visited.statusTitle(.traditionalChinese), "Author・去過")
        XCTAssertEqual(shared.statusTitle(.traditionalChinese), "Author・分享")
        XCTAssertEqual(visited.statusTitle(.english), "Author・Visited")
        XCTAssertEqual(shared.statusTitle(.english), "Author・Shared")
        XCTAssertEqual(visited.statusName(.traditionalChinese), "去過")
        XCTAssertEqual(shared.statusName(.english), "Shared")
        XCTAssertEqual(visited.pin.origin, .shared)
        XCTAssertEqual(visited.pin.place.status, .wantToGo)
    }

    func testMissingAuthorUsesNeutralLocalizedFallbackWithoutRenamingRealAuthor() throws {
        let unknown = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(author: " \n ")]).first)
        XCTAssertEqual(unknown.authorName, "朋友")
        XCTAssertEqual(unknown.statusTitle(.english), "Friend・Shared")
        XCTAssertEqual(unknown.statusTitle(.traditionalChinese), "朋友・分享")
        let named = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(author: "朋友")]).first)
        XCTAssertEqual(named.statusTitle(.english), "朋友・Shared")
    }

    func testInvalidCoordinatesAndWithdrawnPostsAreOmitted() {
        var nan = post(); nan.latitude = .nan
        var missing = post(); missing.longitude = nil
        var zero = post(); zero.latitude = 0; zero.longitude = 0
        var gcj = post(); gcj.coordinate_system = .gcj02
        var outside = post(); outside.latitude = 91
        let values = LiveFriendMapPlace.projections(posts: [post(), nan, missing, zero, gcj, outside, post(visible: false)])
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.postID, firstID)

        var amapPost = post(id: secondID)
        amapPost.latitude = 39.9163
        amapPost.longitude = 116.3972
        amapPost.coordinate_system = .gcj02
        amapPost.location_provider = .amap
        let amapValues = LiveFriendMapPlace.projections(posts: [amapPost])
        XCTAssertEqual(amapValues.count, 1)
        XCTAssertEqual(amapValues.first?.pin.coordinate.latitude ?? 0, 39.9163, accuracy: 1e-7)
        XCTAssertEqual(amapValues.first?.pin.coordinate.longitude ?? 0, 116.3972, accuracy: 1e-7)
    }

    func testSenderMemoryAndAvatarNeverEnterRecipientPlaceOrSharePayload() throws {
        let source = post(status: .visited, avatar: "https://example.invalid/private-avatar.jpg")
        let value = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [source]).first)
        XCTAssertNotNil(value.avatarURL)
        XCTAssertNil(value.pin.place.note)
        XCTAssertNil(value.pin.place.rating)
        XCTAssertNil(value.pin.place.googleRating)
        XCTAssertNil(value.pin.place.recommender)
        XCTAssertNil(value.pin.place.sourceImageUrl)
        XCTAssertTrue(value.pin.place.businessPhotoUrls?.isEmpty ?? true)
        let payload = value.pin.listPayload
        XCTAssertNil(payload.note)
        XCTAssertNil(payload.rating)
        XCTAssertNil(payload.sourceURL)
        XCTAssertTrue(payload.photoURLs.isEmpty)
        XCTAssertTrue(payload.addedByDisplayName.isEmpty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(payload), as: UTF8.self).contains("private-"))
        let parked = value.unplacedVenue(ownerSubject: "viewer")
        XCTAssertNotEqual(parked.id, source.id)
        XCTAssertNotEqual(parked.id, value.unplacedVenue(ownerSubject: "someone-else").id)
        XCTAssertEqual(parked.status, .wantToGo)
        XCTAssertNil(parked.note)
        XCTAssertNil(parked.rating)
        XCTAssertNil(parked.recommender)
        XCTAssertEqual(source.caption, "private-caption")
        XCTAssertEqual(source.status, .visited)
    }

    func testAvatarURLPolicyAcceptsWebURLsAndRejectsUnsafeMetadata() throws {
        for url in ["https://example.invalid/avatar.jpg", "http://example.invalid/avatar.jpg"] {
            let value = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(avatar: url)]).first)
            XCTAssertEqual(value.avatarURL?.absoluteString, url)
        }
        for url in ["relative/avatar.jpg", "file:///tmp/avatar.jpg", "https://", "https://user:password@example.invalid/avatar.jpg"] {
            let value = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [post(avatar: url)]).first)
            XCTAssertNil(value.avatarURL)
        }
    }

    func testSameNormalizedVenueGroupsAllAuthorsWithoutLosingTheirStatuses() throws {
        let first = post(id: firstID, author: "Author A", status: .visited, name: "Fixture  Cafe")
        var nearby = post(id: secondID, author: "Author B", name: " fixture cafe\n")
        nearby.latitude = 25.030004
        nearby.longitude = 121.540004
        let values = LiveFriendMapPlace.projections(posts: [first, nearby])
        let groups = LiveFriendMapPlace.groupedByVenue(values)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.map(\.postID), [firstID, secondID])
        XCTAssertEqual(group.map(\.authorName), ["Author A", "Author B"])
        XCTAssertEqual(group.map { $0.statusName(.traditionalChinese) }, ["去過", "分享"])
        XCTAssertEqual(group.first?.pin.coordinate.latitude, first.latitude)
        XCTAssertEqual(group.last?.pin.coordinate.latitude, nearby.latitude)
    }

    func testOtherNamesAndDistantBranchesStaySeparateWithStableGroupAndPostOrder() {
        let first = post(id: firstID, name: "Fixture Cafe")
        let differentName = post(id: secondID, name: "Another Cafe")
        var distantBranch = post(id: thirdID, name: "Fixture Cafe")
        distantBranch.latitude = 25.04
        let repeatedVenue = post(id: fourthID, status: .visited, name: "FIXTURE CAFE")
        let values = LiveFriendMapPlace.projections(posts: [first, differentName, distantBranch, repeatedVenue])
        let expected = [[firstID, fourthID], [secondID], [thirdID]]
        XCTAssertEqual(LiveFriendMapPlace.groupedByVenue(values).map { $0.map(\.postID) }, expected)
        XCTAssertEqual(LiveFriendMapPlace.groupedByVenue(values).map { $0.map(\.postID) }, expected)
    }

    func testOnlyExplicitRecommendationsCarryAnEndorsement() throws {
        let old = post(status: .visited)
        var rec = post(id: secondID, status: .wantToGo)
        rec.recommended = true
        var both = post(id: thirdID, status: .visited)
        both.recommended = true
        let projections = LiveFriendMapPlace.projections(posts: [old, rec, both])
        XCTAssertEqual(projections.map(\.isRecommended), [false, true, true])
        XCTAssertEqual(projections.map(\.hasVisited), [true, false, true])
        XCTAssertEqual(projections[1].statusTitle(.traditionalChinese), "Author・推薦")
        XCTAssertEqual(projections[2].statusTitle(.english), "Author・Visited & recommended")
        let draft = SharedPostDraft(status: .visited, stars: nil, caption: "", recommended: true)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        XCTAssertEqual(json["recommended"] as? Bool, true)
        XCTAssertEqual(Set(json.keys), ["recommended", "status", "stars", "caption"])
        XCTAssertFalse(SharedPostDraft(status: .visited, stars: 5, caption: "").recommended)
    }

    func testFriendMapReadsEveryPageFiltersAuthorsBeforeGroupingAndClearsOnFailure() async throws {
        let backend = TestFriendPosts()
        let first = post(id: firstID, author: "Sam", status: .visited)
        var second = post(id: secondID, author: "Sam")
        second.recommended = true
        let third = post(id: thirdID, name: "Library")
        backend.pages = [
            "": .init(items: [first, post(id: fourthID, visible: false)], nextCursor: "more"),
            "more": .init(items: [first, second, third], nextCursor: nil)
        ]
        let feed = LiveFriendMapFeed(service: backend, owner: "viewer", generation: 7, isCurrent: { true })
        await feed.refresh()
        XCTAssertEqual(backend.reads, ["", "more"])
        XCTAssertEqual(feed.venues.map(\.count), [2, 1])
        XCTAssertEqual(feed.authors.count, 3, "Different people can have the same display name")
        feed.filter = .recommended
        XCTAssertEqual(feed.filtered.map(\.id), [secondID])
        feed.filter = .visited
        XCTAssertEqual(feed.filtered.map(\.id), [firstID])
        feed.authorID = second.author_id
        XCTAssertTrue(feed.filtered.isEmpty)
        feed.filter = .all
        XCTAssertEqual(feed.filtered.map(\.id), [secondID])
        backend.pages["more"] = nil
        await feed.refresh()
        XCTAssertTrue(feed.failed)
        XCTAssertTrue(feed.entries.isEmpty, "Do not keep a partial or previously authorized feed")
        backend.pages["more"] = .init(items: [second], nextCursor: "more")
        await feed.refresh()
        XCTAssertTrue(feed.failed)
        XCTAssertTrue(feed.entries.isEmpty)
    }

    func testFeedRejectsLatePageAfterNewerRefreshDismissalOrSessionChange() async {
        let backend = TestFriendPosts()
        backend.pages[""] = .init(items: [post()], nextCursor: nil)
        var current = true
        let feed = LiveFriendMapFeed(service: backend, owner: "viewer", generation: 7, isCurrent: { current })
        backend.beforeReturn = { feed.clear(resetFilters: true) }
        await feed.refresh()
        XCTAssertTrue(feed.entries.isEmpty)
        XCTAssertFalse(feed.isLoading)
        backend.beforeReturn = { current = false }
        await feed.refresh()
        XCTAssertTrue(feed.entries.isEmpty)
        XCTAssertFalse(feed.failed)
    }

    func testSelectionRevalidatesAndFollowCompletionCannotReviveSuspendedMap() async throws {
        let backend = TestFriendPosts()
        let feed = LiveFriendMapFeed(service: backend, owner: "viewer", generation: 7, isCurrent: { true })
        backend.pages[""] = .init(items: [post()], nextCursor: nil)
        await feed.refresh()
        XCTAssertEqual(feed.filtered.count, 1)
        backend.pages[""] = .init(items: [], nextCursor: nil)
        let selection = feed.refreshForSelection()
        XCTAssertTrue(feed.entries.isEmpty)
        await selection.value
        XCTAssertFalse(feed.isLoading)
        XCTAssertTrue(feed.filtered.isEmpty)
        backend.pages[""] = .init(items: [post()], nextCursor: nil)
        try await feed.updateFollowing {
            XCTAssertEqual(SAVEPendingImportSessionScope.current?.owner, "viewer")
            feed.clear()
        }
        XCTAssertTrue(feed.entries.isEmpty)
        XCTAssertEqual(backend.reads.count, 2)
    }

    func testNearbyTapRechecksTheHttpProjectionWithoutChangingMapFilters() async throws {
        // Synthetic responses from the authenticated friends-local-fixture HTTP run.
        let locations = Data(#"""
        {"items":[{"id":"33333333-3333-4333-8333-333333333333","latitude":25.033,"longitude":121.565,
          "coordinate_system":"WGS84","location_provider":null,"google_place_id":"local-test-bistro",
          "provider_place_id":null}],"nextCursor":null}
        """#.utf8)
        let posts = Data(#"""
        {"items":[{"id":"33333333-3333-4333-8333-333333333333","name":"Local Test Bistro","address":"1 Fixture Street",
          "latitude":25.033,"longitude":121.565,"category":"museum","google_place_id":"local-test-bistro",
          "coordinate_system":"WGS84","location_provider":null,"provider_place_id":null,"provider_map_url":null,
          "status":"wantToGo","recommended":true,"stars":null,"caption":"A public caption","shared_at":"2026-12-24T13:52:55.504Z",
          "photo_count":0,"photo_version":"2026-12-24T13:52:55.511Z","author_id":"friends-http-B","author_name":"Local Friend B",
          "author_handle":"local-friend-b","author_avatar_url":null,"visible_to_followers":true}],"nextCursor":null}
        """#.utf8)
        let point = try XCTUnwrap(JSONDecoder().decode(SaveFriendReminderPage.self, from: locations).items.first)
        let token = try XCTUnwrap(point.geoPoint(owner: "viewer")?.placeID)
        let backend = TestFriendPosts()
        let page = try JSONDecoder().decode(SharedPlacePostsPage.self, from: posts)
        backend.pages[""] = page
        let feed = LiveFriendMapFeed(service: backend, owner: "viewer", generation: 7, isCurrent: { true })
        feed.filter = .visited
        feed.authorID = "another-friend"
        let reader = feed.reminderReader()
        XCTAssertNil(reader.matchingReminder(token))
        await reader.refresh()
        XCTAssertEqual(reader.matchingReminder(token)?.place.name, "Local Test Bistro")
        XCTAssertFalse(try XCTUnwrap(reader.filtered.first).hasVisited)
        XCTAssertNil(reader.matchingReminder(try XCTUnwrap(point.geoPoint(owner: "other")?.placeID)))
        var withdrawn = try XCTUnwrap(page.items.first)
        withdrawn.recommended = false
        backend.pages[""] = .init(items: [withdrawn], nextCursor: nil)
        await reader.refresh()
        XCTAssertNil(reader.matchingReminder(token))
        XCTAssertEqual(feed.filter, .visited)
        XCTAssertEqual(feed.authorID, "another-friend")
        XCTAssertTrue(feed.entries.isEmpty)
    }

    func testUnfollowDefersResumedFeedUntilWriteSettles() async throws {
        let backend = TestFriendPosts()
        let feed = LiveFriendMapFeed(service: backend, owner: "viewer", generation: 7, isCurrent: { true })
        backend.pages[""] = .init(items: [post()], nextCursor: nil)
        await feed.refresh()
        XCTAssertEqual(feed.entries.count, 1)
        try await feed.updateFollowing {
            feed.clear()
            await feed.refresh()
            XCTAssertTrue(feed.entries.isEmpty, "A foreground read must not republish a pending unfollow")
            XCTAssertEqual(backend.reads.count, 1)
            backend.pages[""] = .init(items: [], nextCursor: nil)
        }
        XCTAssertEqual(backend.reads.count, 2)
        XCTAssertTrue(feed.entries.isEmpty)
        XCTAssertFalse(feed.isLoading)
    }

    func testOverlayKeepsPersonalSearchAndSourceScopeAndNeverEntersAList() throws {
        var share = post()
        share.google_place_id = "first"
        share.recommended = true
        let entry = try XCTUnwrap(LiveFriendMapPlace.projections(posts: [share]).first)
        var neighbor = post(id: secondID)
        neighbor.google_place_id = "other-branch"
        XCTAssertEqual(LiveFriendMapPlace.groupedByVenue(LiveFriendMapPlace.projections(posts: [share, neighbor])).count, 2)
        var mine = entry.pin.place
        mine.googlePlaceId = "other-branch"
        mine.note = "private"
        let saved = try XCTUnwrap(LiveMapPlace.saved(mine))
        let item = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 25.04, longitude: 121.54)))
        item.name = "Search"
        let search = try XCTUnwrap(LiveMapPlace.search(item))
        func resolve(_ source: LiveExploreSourceFilter, overlay: Bool, list: Bool = false,
                     category: PlaceCategory? = nil) -> [LiveMapPlace] {
            LiveMapPinScope.resolve(saved: [saved], discovery: [], friendEntries: [entry], groupPlaces: [],
                                    savedPlaces: [mine], searchPin: search, savedOnly: source == .saved,
                                    showsFriends: overlay, hasActiveCollaborativeList: list,
                                    category: category, sourceFilter: source)
        }
        for source in [LiveExploreSourceFilter.saved, .all] {
            XCTAssertEqual(resolve(source, overlay: false).map(\.id), [saved.id, search.id])
            XCTAssertEqual(resolve(source, overlay: true).map(\.id), [saved.id, entry.pin.id, search.id])
            XCTAssertEqual(resolve(source, overlay: true, category: .food).map(\.id), [search.id])
            XCTAssertFalse(resolve(source, overlay: true, list: true).contains { $0.id == entry.pin.id })
        }
        mine.googlePlaceId = "first"
        let matching = try XCTUnwrap(LiveMapPlace.saved(mine))
        let pins = LiveMapPinScope.resolve(saved: [matching], discovery: [], friendEntries: [entry], groupPlaces: [],
                                           savedPlaces: [mine], showsFriends: true, sourceFilter: .saved)
        XCTAssertEqual(pins.map(\.id), [matching.id])
        XCTAssertEqual(pins.first?.friendPostID, entry.pin.id)
        var sameName = try XCTUnwrap(pins.first)
        let original = LiveLoupeSinglePinDescriptor.makeForSavedPin(sameName)
        sameName.friendPostID = "post:\(secondID.uuidString)"
        XCTAssertNotEqual(original.visualSignature, LiveLoupeSinglePinDescriptor.makeForSavedPin(sameName).visualSignature,
                          "Switching between two friends named Mia must rebind the saved marker")
        XCTAssertEqual(pins.first?.place.note, "private")
        XCTAssertNil(entry.pin.place.note)
    }

    func testOverlayVisibilityIsOptInScopedAndKeepsOtherSharesSeparate() async throws {
        let backend = TestFriendPosts()
        var recommendation = post(id: secondID, author: "Mia", status: .visited)
        recommendation.recommended = true
        backend.pages[""] = .init(items: [post(), recommendation], nextCursor: nil)
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        func make(_ owner: String) -> LiveFriendMapFeed {
            LiveFriendMapFeed(service: backend, owner: owner, generation: 7, overlayDefaults: defaults, isCurrent: { true })
        }
        let feed = make("viewer")
        XCTAssertFalse(feed.overlayEnabled)
        await feed.refresh()
        XCTAssertTrue(backend.reads.isEmpty)
        feed.setOverlayEnabled(true)
        XCTAssertTrue(make("viewer").overlayEnabled)
        XCTAssertFalse(make("other").overlayEnabled)
        await feed.refresh()
        XCTAssertEqual(feed.filtered.map(\.id), [secondID])
        let pin = try XCTUnwrap(feed.filtered.first?.pin)
        XCTAssertEqual(feed.cardPosts(for: pin.id).map(\.id), [secondID, firstID])
        feed.authorID = recommendation.author_id
        XCTAssertEqual(feed.cardPosts(for: pin.id).map(\.id), [secondID])
        feed.authorID = nil
        backend.beforeReturn = { feed.setOverlayEnabled(false) }
        await feed.refresh()
        backend.beforeReturn = nil
        XCTAssertFalse(feed.isLoading)
        XCTAssertTrue(feed.entries.isEmpty)
        try await feed.updateFollowing {}
        await feed.refresh()
        XCTAssertEqual(backend.reads, ["", ""])
        XCTAssertTrue(feed.cardPosts(for: pin.id).isEmpty)
        XCTAssertFalse(make("viewer").overlayEnabled)
    }

    private func post(id: UUID? = nil, author: String = "Author", status: PlaceStatus = .wantToGo,
                      visible: Bool = true, avatar: String? = nil, name: String = "Fixture Cafe") -> SharedPlacePost {
        SharedPlacePost(id: id ?? firstID, name: name, address: "Fixture Street 1",
                        latitude: 25.03, longitude: 121.54, coordinate_system: .wgs84,
                        category: PlaceCategory.cafe.rawValue, status: status, stars: 4.5,
                        caption: "private-caption", shared_at: "2026-11-14T06:00:00Z",
                        author_id: (id ?? firstID).uuidString, author_name: author, author_handle: nil,
                        author_avatar_url: avatar, visible_to_followers: visible, photo_count: 3)
    }
}

@MainActor
private final class TestFriendPosts: LiveFriendPostsAPI {
    var reads: [String] = []
    var pages: [String: SharedPlacePostsPage] = [:]
    var beforeReturn: (() -> Void)?
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage {
        XCTAssertEqual(SAVEPendingImportSessionScope.current?.owner, "viewer")
        XCTAssertEqual(SAVEPendingImportSessionScope.current?.generation, 7)
        XCTAssertFalse(mine)
        XCTAssertEqual(filter, .all)
        reads.append(cursor ?? "")
        guard let page = pages[cursor ?? ""] else { throw URLError(.notConnectedToInternet) }
        beforeReturn?()
        return page
    }
    func fetchSharedPost(id: UUID) async throws -> SharedPlacePost { throw URLError(.unsupportedURL) }
    func putSharedPost(id: UUID, draft: SharedPostDraft) async throws -> SharedPlacePost { throw URLError(.unsupportedURL) }
    func withdrawSharedPost(id: UUID) async throws { throw URLError(.unsupportedURL) }
    func saveSharedPost(id: UUID) async throws -> Place { throw URLError(.unsupportedURL) }
}
#endif
