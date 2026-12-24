#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import SwiftUI
import XCTest
@testable import SAVE

@MainActor
final class LiveMapPlaceTests: XCTestCase {
    private let venueID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let listID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let otherListID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let timestamp = Date(timeIntervalSince1970: 1_700_000_000)

    func testSavedWGS84KeepsOriginalMemoryAndStableIdentity() throws {
        let original = savedFixture()
        let first = try XCTUnwrap(LiveMapPlace.saved(original))
        let repeated = try XCTUnwrap(LiveMapPlace.saved(original))
        XCTAssertEqual(first.id, repeated.id)
        XCTAssertEqual(first.listPayload.id, repeated.listPayload.id)
        XCTAssertEqual(first.place, original)
        XCTAssertEqual(first.origin, .saved)
        XCTAssertEqual(first.sourceLabel, "已收藏")
        XCTAssertEqual(first.coordinate.latitude, original.latitude)
        XCTAssertEqual(first.coordinate.longitude, original.longitude)
        XCTAssertEqual(first.listPayload.source, .savedPlace)
        XCTAssertEqual(first.listPayload.sourceID, original.id.uuidString)
    }

    func testSavedProjectionCannotCreateASecondConfirmationCandidate() throws {
        XCTAssertNil(try XCTUnwrap(LiveMapPlace.saved(savedFixture())).confirmationCandidate)
    }

    func testNativeCandidateConfirmationKeepsExactVenueWithoutInventedMemory() throws {
        let projection = try XCTUnwrap(LiveMapPlace.search(searchFixture()))
        let candidate = try XCTUnwrap(projection.confirmationCandidate)
        XCTAssertEqual(candidate.id, projection.id)
        XCTAssertEqual(candidate.title, projection.place.name)
        XCTAssertEqual(candidate.subtitle, projection.place.address)
        XCTAssertEqual(candidate.latitude, projection.coordinate.latitude)
        XCTAssertEqual(candidate.longitude, projection.coordinate.longitude)
        XCTAssertEqual(candidate.sourcePlatform, .appleMaps)
        XCTAssertEqual(URLComponents(string: try XCTUnwrap(candidate.sourceURL))?.host, "maps.apple.com")
        XCTAssertNil(candidate.photoURL)
        XCTAssertNil(candidate.businessPhotoURLs)
        XCTAssertNil(candidate.rating)
        XCTAssertNil(candidate.reviewCount)
    }

    func testSharedConfirmationDoesNotReproduceSenderPhotosRatingOrSource() throws {
        let projection = try XCTUnwrap(LiveMapPlace.shared(teamFixture(), listID: listID))
        let candidate = try XCTUnwrap(projection.confirmationCandidate)
        XCTAssertEqual(candidate.title, projection.place.name)
        XCTAssertEqual(candidate.sourcePlatform, .other)
        XCTAssertNil(candidate.sourceURL)
        XCTAssertNil(candidate.photoURL)
        XCTAssertNil(candidate.businessPhotoURLs)
        XCTAssertNil(candidate.rating)
        XCTAssertNil(candidate.reviewCount)
        XCTAssertFalse(candidate.evidence.joined().contains("PRIVATE"))
    }

    func testNativeDuplicateResolvesToActualSavedIdentityAndMemory() throws {
        var owned = savedFixture()
        let item = searchFixture()
        owned.name = try XCTUnwrap(item.name)
        owned.latitude = item.placemark.coordinate.latitude
        owned.longitude = item.placemark.coordinate.longitude
        let candidate = try XCTUnwrap(LiveMapPlace.search(item))
        let resolved = try XCTUnwrap(candidate.existingSavedProjection(in: [owned]))
        XCTAssertEqual(resolved.origin, .saved)
        XCTAssertEqual(resolved.place, owned)
        XCTAssertEqual(resolved.place.status, .visited)
        XCTAssertEqual(resolved.place.note, "PRIVATE_NOTE_SENTINEL")
        XCTAssertNil(resolved.confirmationCandidate)
    }

    func testNativePlaceDoesNotAdoptNearbyDifferentBusinessMemory() throws {
        var owned = savedFixture()
        let item = searchFixture()
        owned.name = "A different venue"
        owned.latitude = item.placemark.coordinate.latitude
        owned.longitude = item.placemark.coordinate.longitude
        let candidate = try XCTUnwrap(LiveMapPlace.search(item))
        XCTAssertNil(candidate.existingSavedProjection(in: [owned]))
    }

    func testSavedRejectsInvalidCoordinatesAndNonWGS84() {
        for (latitude, longitude) in invalidCoordinates {
            var place = savedFixture()
            place.latitude = latitude
            place.longitude = longitude
            XCTAssertNil(LiveMapPlace.saved(place), "Rejected coordinate: \(latitude),\(longitude)")
        }
        for system in [PlaceCoordinateSystem.gcj02, .bd09] {
            var place = savedFixture()
            place.coordinateSystem = system
            XCTAssertNil(LiveMapPlace.saved(place))
        }
    }

    func testSearchReconstructedMapItemsHaveStableVenueIdentity() throws {
        let first = try XCTUnwrap(LiveMapPlace.search(searchFixture()))
        let repeated = try XCTUnwrap(LiveMapPlace.search(searchFixture()))
        XCTAssertEqual(first.id, repeated.id)
        XCTAssertEqual(first.place.id, repeated.place.id)
        XCTAssertEqual(first.listPayload, repeated.listPayload)
        XCTAssertEqual(first.origin, .search)
        XCTAssertEqual(first.sourceLabel, "搜尋結果候選")
        XCTAssertEqual(first.place.name, "Fixture Cafe")
        XCTAssertEqual(first.place.locationProvider, .appleMaps)
        XCTAssertEqual(first.place.resolvedCoordinateSystem, .wgs84)
        XCTAssertEqual(first.listPayload.source, .mapCandidate)
    }

    func testSearchSameNameAtDifferentCoordinatesDoesNotCollide() throws {
        let first = try XCTUnwrap(LiveMapPlace.search(searchFixture()))
        let second = try XCTUnwrap(LiveMapPlace.search(searchFixture(latitude: 25.045)))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.place.id, second.place.id)
        XCTAssertNotEqual(first.listPayload.id, second.listPayload.id)
    }

    func testSearchRejectsZeroCoordinate() {
        XCTAssertNil(LiveMapPlace.search(searchFixture(latitude: 0, longitude: 0)))
    }

    func testTeamCandidateDiscardsSenderMemoryAndPreservesInput() throws {
        let item = teamFixture()
        let original = item
        XCTAssertFalse(item.photoURLs.isEmpty, "The privacy fixture must actually contain photos")
        XCTAssertNotNil(item.note)
        XCTAssertNotNil(item.rating)
        let projected = try XCTUnwrap(LiveMapPlace.shared(item, listID: listID))
        XCTAssertEqual(item, original)
        XCTAssertEqual(projected.origin, .shared)
        XCTAssertEqual(projected.sourceLabel, "隊伍候選")
        XCTAssertEqual(projected.listPayload.source, .mapCandidate)
        XCTAssertEqual(projected.place.status, .wantToGo)
        assertNoSenderMemory(projected.place)
        try assertPrivatePayloadIsEmpty(projected.listPayload)
    }

    func testFriendVisitedPostIsSharedCandidateWithoutVisitOrRecommendationMemory() throws {
        let post = postFixture()
        let original = post
        let first = try XCTUnwrap(LiveMapPlace.sharedPost(post))
        let repeated = try XCTUnwrap(LiveMapPlace.sharedPost(post))
        XCTAssertEqual(post, original)
        XCTAssertEqual(post.status, .visited)
        XCTAssertEqual(first.id, repeated.id)
        XCTAssertEqual(first.place.id, repeated.place.id)
        XCTAssertEqual(first.origin, .shared)
        XCTAssertEqual(first.sourceLabel, "朋友已分享")
        XCTAssertEqual(first.place.status, .wantToGo)
        XCTAssertEqual(first.listPayload.source, .mapCandidate)
        XCTAssertEqual(first.place.providerPlaceId, post.provider_place_id)
        assertNoSenderMemory(first.place)
        try assertPrivatePayloadIsEmpty(first.listPayload)
    }

    func testSharedSourcesRejectInvalidAndNonWGS84Coordinates() {
        for (latitude, longitude) in invalidCoordinates {
            var item = teamFixture()
            item.latitude = latitude
            item.longitude = longitude
            XCTAssertNil(LiveMapPlace.shared(item, listID: listID))
            var post = postFixture()
            post.latitude = latitude
            post.longitude = longitude
            XCTAssertNil(LiveMapPlace.sharedPost(post))
        }
        for system in [PlaceCoordinateSystem.gcj02, .bd09] {
            var item = teamFixture()
            item.coordinateSystem = system
            XCTAssertNil(LiveMapPlace.shared(item, listID: listID))
            var post = postFixture()
            post.coordinate_system = system
            XCTAssertNil(LiveMapPlace.sharedPost(post))
        }
        var missing = postFixture()
        missing.latitude = nil
        XCTAssertNil(LiveMapPlace.sharedPost(missing))
        missing = postFixture()
        missing.longitude = nil
        XCTAssertNil(LiveMapPlace.sharedPost(missing))
    }

    func testSavedSharePayloadAllowlistKeepsVenueAndTypedCoordinateIdentityOnly() throws {
        let source = savedFixture()
        let payload = try XCTUnwrap(LiveMapPlace.saved(source)).listPayload
        XCTAssertEqual(payload.title, source.name)
        XCTAssertEqual(payload.subtitle, source.address)
        XCTAssertEqual(payload.latitude, source.latitude)
        XCTAssertEqual(payload.longitude, source.longitude)
        XCTAssertEqual(payload.category, source.category)
        XCTAssertEqual(payload.coordinateSystem, .wgs84)
        XCTAssertEqual(payload.locationProvider, .googlePlaces)
        XCTAssertEqual(payload.googlePlaceId, source.googlePlaceId)
        try assertPrivatePayloadIsEmpty(payload)
        // Sanitizing a share must not erase the account's private saved memory.
        XCTAssertEqual(source.note, "PRIVATE_NOTE_SENTINEL")
        XCTAssertEqual(source.status, .visited)
        XCTAssertEqual(source.rating, 2.5)
    }

    func testListAndOriginNamespacesPreventIdentityCollisions() throws {
        let item = teamFixture()
        let first = try XCTUnwrap(LiveMapPlace.shared(item, listID: listID))
        let repeated = try XCTUnwrap(LiveMapPlace.shared(item, listID: listID))
        let anotherList = try XCTUnwrap(LiveMapPlace.shared(item, listID: otherListID))
        let saved = try XCTUnwrap(LiveMapPlace.saved(savedFixture()))
        let post = try XCTUnwrap(LiveMapPlace.sharedPost(postFixture()))
        XCTAssertEqual(first.id, repeated.id)
        XCTAssertEqual(first.listPayload.id, repeated.listPayload.id)
        XCTAssertEqual(Set([first.id, anotherList.id, saved.id, post.id]).count, 4)
        XCTAssertEqual(Set([first.place.id, anotherList.place.id, saved.place.id, post.place.id]).count, 4)
        XCTAssertEqual(Set([first.listPayload.id, anotherList.listPayload.id,
                            saved.listPayload.id, post.listPayload.id]).count, 4)
    }

    func testUnknownTeamCategoryStaysUnknownInSharedPayload() throws {
        var item = teamFixture()
        item.category = nil
        let projected = try XCTUnwrap(LiveMapPlace.shared(item, listID: listID))
        XCTAssertNil(projected.listPayload.category)
        XCTAssertEqual(projected.origin, .shared)
    }

    func testAmapGCJ02ProjectionsMapAccuratelyInMainlandChina() throws {
        var amapSaved = savedFixture()
        amapSaved.latitude = 31.2397
        amapSaved.longitude = 121.4998
        amapSaved.coordinateSystem = .gcj02
        amapSaved.locationProvider = .amap
        amapSaved.googlePlaceId = nil
        amapSaved.providerPlaceId = "B00155SHBUND"
        amapSaved.providerMapUrl = "https://uri.amap.com/marker?position=121.4998,31.2397&name=Bund&src=save"

        let savedPin = try XCTUnwrap(LiveMapPlace.saved(amapSaved))
        XCTAssertEqual(savedPin.coordinate.latitude, 31.2397, accuracy: 1e-7)
        XCTAssertEqual(savedPin.coordinate.longitude, 121.4998, accuracy: 1e-7)
        XCTAssertEqual(savedPin.listPayload.coordinateSystem, .gcj02)
        XCTAssertEqual(savedPin.listPayload.locationProvider, .amap)

        var amapShared = teamFixture()
        amapShared.latitude = 31.1434
        amapShared.longitude = 121.6580
        amapShared.coordinateSystem = .gcj02
        amapShared.locationProvider = .amap
        let sharedPin = try XCTUnwrap(LiveMapPlace.shared(amapShared, listID: listID))
        XCTAssertEqual(sharedPin.coordinate.latitude, 31.1434, accuracy: 1e-7)
        XCTAssertEqual(sharedPin.coordinate.longitude, 121.6580, accuracy: 1e-7)
        let candidate = try XCTUnwrap(sharedPin.confirmationCandidate)
        let expectedWGS = ChinaCoordinateTransform.gcj02ToWGS84(latitude: 31.1434, longitude: 121.6580)
        XCTAssertEqual(candidate.latitude, expectedWGS.latitude, accuracy: 1e-7)
        XCTAssertEqual(candidate.longitude, expectedWGS.longitude, accuracy: 1e-7)
        XCTAssertEqual(candidate.coordinate.latitude, 31.1434, accuracy: 1e-6)
        XCTAssertEqual(candidate.coordinate.longitude, 121.6580, accuracy: 1e-6)

        // Apple MapKit search inside Mainland China normalizes GCJ-02 placemark coordinates into WGS-84 storage.
        let shanghaiSearch = try XCTUnwrap(LiveMapPlace.search(searchFixture(latitude: 31.2397, longitude: 121.4998)))
        let searchWGS = ChinaCoordinateTransform.gcj02ToWGS84(latitude: 31.2397, longitude: 121.4998)
        XCTAssertEqual(shanghaiSearch.place.latitude, searchWGS.latitude, accuracy: 1e-7)
        XCTAssertEqual(shanghaiSearch.place.longitude, searchWGS.longitude, accuracy: 1e-7)
        XCTAssertEqual(shanghaiSearch.coordinate.latitude, 31.2397, accuracy: 1e-6)
        XCTAssertEqual(shanghaiSearch.coordinate.longitude, 121.4998, accuracy: 1e-6)
        XCTAssertNotNil(shanghaiSearch.existingSavedProjection(in: [amapSaved]))
    }

    func testCleanedSearchAddressTableInvariants() {
        let cases: [(name: String, title: String?, expected: String, label: String)] = [
            ("鼎泰豐", "鼎泰豐, 台北市大安區信義路二段194號", "台北市大安區信義路二段194號", "CJK comma separator"),
            ("鼎泰豐", "鼎泰豐，106台灣台北市大安區信義路二段194號", "106台灣台北市大安區信義路二段194號", "CJK fullwidth comma"),
            ("鼎泰豐", "鼎泰豐 106台灣台北市大安區信義路二段194號", "106台灣台北市大安區信義路二段194號", "CJK space separator"),
            ("藍瓶咖啡", "藍瓶咖啡 · 台北市信義區松智路17號", "台北市信義區松智路17號", "CJK middle dot separator"),
            ("藍瓶咖啡", "藍瓶咖啡 - 台北市信義區松智路17號", "台北市信義區松智路17號", "CJK dash separator"),
            ("Café Luna", "Cafe Luna, 123 Oak St, Taipei", "123 Oak St, Taipei", "Latin diacritic/case-insensitive comma"),
            ("Blue Bottle", "Blue Bottle 66 Mint St, San Francisco", "66 Mint St, San Francisco", "Latin space separator"),
            ("中山", "中山北路一段10號", "中山北路一段10號", "CJK street sharing leading characters"),
            ("Park", "Park Avenue 100, New York", "Park Avenue 100, New York", "Latin street name sharing leading word"),
            ("Fixture", "Fixture Street 1", "Fixture Street 1", "Latin Street suffix preserved"),
            ("Fika", "FikaFika Street 33", "FikaFika Street 33", "Non-boundary prefix preserved"),
            ("Fixture Cafe", "Fixture Cafe", "", "Exact duplicate becomes empty"),
            ("Fixture Cafe", "Fixture Cafe, ", "", "Duplicate with trailing separator becomes empty"),
            ("Fixture Cafe", nil, "", "Nil title stays empty"),
            ("Fixture Cafe", "", "", "Empty title stays empty"),
            ("Fixture Cafe", "   \n ", "", "Whitespace-only title stays empty"),
            ("Fixture Cafe", "106台北市大安區永康街15號", "106台北市大安區永康街15號", "Clean address untouched")
        ]

        for entry in cases {
            XCTAssertEqual(
                LiveMapPlace.cleanedSearchAddress(title: entry.title, name: entry.name),
                entry.expected,
                entry.label
            )
        }
    }

    private var invalidCoordinates: [(Double, Double)] {
        [(.nan, 121.54), (25.03, .nan), (.infinity, 121.54),
         (0, 0), (90.01, 121.54), (25.03, 180.01)]
    }

    private func savedFixture() -> Place {
        Place(id: venueID, name: "Fixture Cafe", address: "Fixture Street 1",
              latitude: 25.03, longitude: 121.54, googlePlaceId: "ChIJ_fixture_public_id",
              category: .cafe, status: .visited, rating: 2.5, note: "PRIVATE_NOTE_SENTINEL",
              sourceUrl: "https://example.invalid/PRIVATE_URL_SENTINEL", sourcePlatform: .instagram,
              coordinateSystem: .wgs84, locationProvider: .googlePlaces,
              providerPlaceId: "fixture-provider-id", providerMapUrl: "https://example.invalid/private-map",
              sourceImageUrl: "https://example.invalid/PRIVATE_PHOTO_SENTINEL",
              businessPhotoUrls: ["https://example.invalid/PRIVATE_PHOTO_SENTINEL"],
              extractedDishes: ["PRIVATE_DISH_SENTINEL"], priceRange: "PRIVATE_PRICE_SENTINEL",
              recommender: "PRIVATE_AUTHOR_SENTINEL", googleRating: 4.8,
              googlePriceLevel: 3, openingHours: "PRIVATE_HOURS_SENTINEL", createdAt: timestamp,
              visibility: .privateMemory)
    }

    private func teamFixture() -> SaveListItem {
        var item = SaveListItem.from(place: savedFixture(), addedByDisplayName: "PRIVATE_AUTHOR_SENTINEL",
                                     addedAt: timestamp)
        item.id = venueID
        item.reviewCount = 123
        // Bypass URL normalization in `from(place:)`: exercise nonempty raw sender fields.
        item.photoURLs = ["https://example.invalid/PRIVATE_PHOTO_SENTINEL"]
        item.extraPlaceIds = ["PRIVATE_ALIAS_SENTINEL"]
        return item
    }

    private func postFixture() -> SharedPlacePost {
        SharedPlacePost(id: venueID, name: "Fixture Cafe", address: "Fixture Street 1",
                        latitude: 25.03, longitude: 121.54, google_place_id: "ChIJ_fixture_public_id",
                        coordinate_system: .wgs84, location_provider: .googlePlaces,
                        provider_place_id: "fixture-provider-id",
                        provider_map_url: "https://example.invalid/PRIVATE_URL_SENTINEL",
                        category: PlaceCategory.cafe.rawValue, status: .visited, stars: 4.5,
                        caption: "PRIVATE_NOTE_SENTINEL", shared_at: "2026-11-14T06:00:00Z",
                        author_id: "fixture-author", author_name: "PRIVATE_AUTHOR_SENTINEL",
                        author_handle: "PRIVATE_HANDLE_SENTINEL",
                        author_avatar_url: "https://example.invalid/PRIVATE_PHOTO_SENTINEL",
                        visible_to_followers: true, photo_count: 3, photo_version: "fixture-version")
    }

    private func searchFixture(latitude: Double = 25.03, longitude: Double = 121.54) -> MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
            latitude: latitude, longitude: longitude)))
        item.name = "Fixture Cafe"
        item.pointOfInterestCategory = .cafe
        return item
    }

    private func assertNoSenderMemory(_ place: Place, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(place.note, file: file, line: line)
        XCTAssertNil(place.rating, file: file, line: line)
        XCTAssertNil(place.googleRating, file: file, line: line)
        XCTAssertNil(place.recommender, file: file, line: line)
        XCTAssertNil(place.sourceUrl, file: file, line: line)
        XCTAssertNil(place.sourceImageUrl, file: file, line: line)
        XCTAssertTrue(place.businessPhotoUrls?.isEmpty ?? true, file: file, line: line)
    }

    private func assertPrivatePayloadIsEmpty(
        _ payload: SaveListItem, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertNil(payload.note, file: file, line: line)
        XCTAssertNil(payload.rating, file: file, line: line)
        XCTAssertNil(payload.reviewCount, file: file, line: line)
        XCTAssertNil(payload.sourceURL, file: file, line: line)
        XCTAssertTrue(payload.photoURLs.isEmpty, file: file, line: line)
        XCTAssertTrue(payload.addedByDisplayName.isEmpty, file: file, line: line)
        XCTAssertNil(payload.extraPlaceIds, file: file, line: line)
        XCTAssertNil(payload.providerMapUrl, file: file, line: line)
        let encoded = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        XCTAssertFalse(encoded.contains("PRIVATE_"), file: file, line: line)
    }

    func testSavedDetailSupportsMappedAndUnmappedPlacesWithoutLeakingMapPins() throws {
        let cases: [(name: String, lat: Double, lon: Double, status: PlaceStatus, note: String?, expectsMapPin: Bool)] = [
            ("鼎泰豐 新生店", 25.0339, 121.5324, .wantToGo, "Starter pack curated spot", true),
            ("Source-only ramen", 0.0, 0.0, .visited, "No coordinates yet", false),
            ("NaN coord cafe", .nan, 121.54, .wantToGo, nil, false),
        ]

        for entry in cases {
            var place = savedFixture()
            place.name = entry.name
            place.latitude = entry.lat
            place.longitude = entry.lon
            place.status = entry.status
            place.note = entry.note

            if entry.expectsMapPin {
                XCTAssertNotNil(LiveMapPlace.saved(place), "\(entry.name) should produce a map pin")
            } else {
                XCTAssertNil(LiveMapPlace.saved(place), "\(entry.name) must not become a map pin")
            }

            let detail = LiveMapPlace.savedDetail(place)
            XCTAssertEqual(detail.id, "saved:\(place.id.uuidString)")
            XCTAssertEqual(detail.origin, LiveMapOrigin.saved)
            XCTAssertEqual(detail.place.id, place.id)
            XCTAssertEqual(detail.place.status, entry.status)
            XCTAssertEqual(detail.place.note, entry.note)
            XCTAssertTrue(detail.listPayload.latitude.isFinite)
            XCTAssertTrue(detail.listPayload.longitude.isFinite)
            _ = try JSONEncoder().encode(detail.listPayload)
        }
    }

    func testSavedDetailPayloadAlwaysJSONEncodableForExtremeCoordinates() throws {
        let extremeCoords: [(Double, Double, Bool)] = [
            (.nan, .nan, false),
            (.nan, 121.54, false),
            (25.04, .infinity, false),
            (-.infinity, 121.54, false),
            (0.0, 0.0, false),
            (95.0, 121.54, false),
            (25.04, 185.0, false),
            (25.0339, 121.5324, true),
        ]
        for (lat, lon, expectsMapPin) in extremeCoords {
            var place = savedFixture()
            place.latitude = lat
            place.longitude = lon
            XCTAssertEqual(LiveMapPlace.saved(place) != nil, expectsMapPin)
            let detail = LiveMapPlace.savedDetail(place)
            XCTAssertTrue(detail.listPayload.latitude.isFinite)
            XCTAssertTrue(detail.listPayload.longitude.isFinite)
            let encoded = try JSONEncoder().encode(detail.listPayload)
            XCTAssertFalse(encoded.isEmpty)
        }
    }

    func testLivePlaceMatchIndexFormalEquivalenceAcrossFuzzedPlaces() {
        var state: UInt64 = 0x5A77_CAFE_1234_5678
        func nextInt(_ upper: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(upper))
        }

        let names = ["", "鼎泰豐 新生店", "Simple Kaffa", "Simple  Kaffa", "Ｓｉｍｐｌｅ　Ｋａｆｆａ", "Cafe Foo", "Ramen Bar", "Noodle House"]
        let addresses = ["", "台北市中正區信義路二段277號", "No. 27 Zhongxiao E Rd", "Da'an District"]
        let providers: [PlaceMatchProvider?] = [nil, .googlePlaces, .appleMaps, .amap]
        let providerIDs: [String?] = [nil, "", "  ", "pid_1", "pid_2", "pid_3"]
        let googleIDs: [String?] = [nil, "", "gid_1", "gid_2", "gid_3"]
        let sharedUUIDs = (0..<12).map { _ in UUID() }

        func makePlace(useSharedID: Bool) -> Place {
            let lat: Double
            let lon: Double
            switch nextInt(5) {
            case 0: lat = 25.0339; lon = 121.5324
            case 1: lat = 25.0342; lon = 121.5325 // ~35m away (<120m)
            case 2: lat = 25.0500; lon = 121.5600 // >3km away (>120m)
            case 3: lat = 0.0; lon = 0.0
            default: lat = .nan; lon = .nan
            }
            return Place(
                id: useSharedID ? sharedUUIDs[nextInt(sharedUUIDs.count)] : UUID(),
                name: names[nextInt(names.count)],
                address: addresses[nextInt(addresses.count)],
                latitude: lat,
                longitude: lon,
                googlePlaceId: googleIDs[nextInt(googleIDs.count)],
                category: .food,
                status: .wantToGo,
                sourcePlatform: .other,
                coordinateSystem: .wgs84,
                locationProvider: providers[nextInt(providers.count)],
                providerPlaceId: providerIDs[nextInt(providerIDs.count)],
                createdAt: timestamp
            )
        }

        let corpus = (0..<120).map { i in makePlace(useSharedID: i % 4 == 0) }
        let index = LivePlaceMatchIndex(corpus)

        for trial in 0..<160 {
            let query = makePlace(useSharedID: trial % 5 == 0)
            let expected = corpus.contains { $0.matches(query) }
            let actual = index.containsMatch(for: query)
            XCTAssertEqual(actual, expected, "Formal equivalence failed on trial \(trial)")
        }
    }

    func testExploreSourceFilterFastHostExtractionMatchesEveryPlatformAndRejectsSpoofs() {
        let cases: [(url: String?, filter: LiveExploreSourceFilter, expected: Bool)] = [
            ("https://www.threads.com/@savvysave_/post/abc", .threads, true),
            ("HTTPS://M.THREADS.NET:443/post/1?foo=bar#top", .threads, true),
            ("https://evilthreads.com/post/1", .threads, false),
            ("https://user:pass@instagram.com/p/123/", .instagram, true),
            ("https://www.xiaohongshu.com/explore/123", .xiaohongshu, true),
            ("https://xhslink.com/o/abc", .xiaohongshu, true),
            ("https://youtu.be/dQw4w9WgXcQ", .youtube, true),
            ("https://www.tiktok.com/@chef/video/1", .tiktok, true),
            ("https://v.douyin.com/xyz/", .douyin, true),
            ("https://x.com/user/status/1", .x, true),
            ("https://twitter.com/user/status/1", .x, true),
            ("not a url", .threads, false),
            ("", .threads, false),
            (nil, .threads, false),
        ]

        for entry in cases {
            var place = savedFixture()
            place.sourceUrl = entry.url
            let pin = LiveMapPlace.savedDetail(place)
            XCTAssertEqual(
                entry.filter.matches(pin: pin),
                entry.expected,
                "URL \(entry.url ?? "nil") for \(entry.filter.rawValue)"
            )
        }
    }

    func testLiveLoupeCoordinatorUsesIOS16DidSelectAnnotationAndRoutesSelections() throws {
        var selectedPinIDs: [String] = []
        var selectedGroupIDs: [String] = []
        var selectedHeatZoneIDs: [String] = []
        var selectedFeaturesCount = 0
        var deselectedFeaturesCount = 0

        let makeRepresentable: (Bool) -> LiveLoupeMapRepresentable = { isInteractive in
            LiveLoupeMapRepresentable(
                position: .constant(.automatic),
                singlePins: [],
                groupedPins: [],
                heatZonePills: [],
                heatZoneCircles: [],
                routes: [],
                activePinID: nil,
                isInteractive: isInteractive,
                reduceMotion: false,
                featureDeselectSerial: 0,
                onSelectPin: { selectedPinIDs.append($0.id) },
                onSelectGroup: { selectedGroupIDs.append($0.id) },
                onSelectHeatZone: { selectedHeatZoneIDs.append($0.id) },
                onSelectFeatureAnnotation: { _ in selectedFeaturesCount += 1 },
                onDeselectFeatureAnnotation: { deselectedFeaturesCount += 1 },
                onCameraSettled: { _, _ in }
            )
        }

        let coordinator = makeRepresentable(true).makeCoordinator()
        XCTAssertTrue(
            coordinator.responds(to: Selector(("mapView:didSelectAnnotation:"))),
            "Coordinator must implement iOS 16+ mapView(_:didSelect annotation:) so MKMapFeatureAnnotation POI taps fire"
        )
        XCTAssertTrue(
            coordinator.responds(to: Selector(("mapView:didDeselectAnnotation:"))),
            "Coordinator must implement iOS 16+ mapView(_:didDeselect annotation:) for MKMapFeatureAnnotation deselection"
        )
        XCTAssertFalse(
            coordinator.responds(to: Selector(("mapView:didSelectAnnotationView:"))),
            "Coordinator must not implement legacy didSelectAnnotationView: (prevents double-fire and regression)"
        )
        XCTAssertFalse(
            coordinator.responds(to: Selector(("mapView:didDeselectAnnotationView:"))),
            "Coordinator must not implement legacy didDeselectAnnotationView:"
        )

        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let pin = try XCTUnwrap(LiveMapPlace.saved(savedFixture()))
        let pinDescriptor = LiveLoupeSinglePinDescriptor.makeForSavedPin(pin)
        let pinAnnotation = LiveLoupeSinglePinAnnotation(descriptor: pinDescriptor)

        let group = LiveExplorePinGroup(pins: [pin], center: pin.coordinate)
        let groupDescriptor = LiveLoupeGroupDescriptor(
            id: "group:\(group.id)",
            group: group,
            coordinate: group.center,
            symbolName: "fork.knife",
            count: 2,
            prominent: true,
            accessibilityID: "group.fixture",
            accessibilityLabel: "Group",
            accessibilityValue: "2",
            accessibilityHint: ""
        )
        let groupAnnotation = LiveLoupeGroupAnnotation(descriptor: groupDescriptor)

        let zone = LiveMapHeatZone(
            id: "zone:daan",
            label: "大安區",
            center: pin.coordinate,
            radiusMeters: 450,
            discussionCount: 12,
            placeCount: 5,
            heatScore: 8.5,
            isSocialBacked: true,
            hotPlaceIDs: [pin.id]
        )
        let zoneDescriptor = LiveLoupeHeatZoneDescriptor(
            id: "heat:\(zone.id)",
            zone: zone,
            coordinate: zone.center,
            label: zone.label,
            discussionCount: zone.discussionCount,
            accessibilityID: "heat.fixture",
            accessibilityLabel: zone.label,
            accessibilityHint: ""
        )
        let zoneAnnotation = LiveLoupeHeatZoneAnnotation(descriptor: zoneDescriptor)

        // Interactive mode routes custom pin, cluster group, and heat-zone annotations, while ignoring unknown annotations.
        coordinator.mapView(mapView, didSelect: pinAnnotation)
        coordinator.mapView(mapView, didSelect: groupAnnotation)
        coordinator.mapView(mapView, didSelect: zoneAnnotation)
        let unrelated = MKPointAnnotation()
        unrelated.coordinate = pin.coordinate
        coordinator.mapView(mapView, didSelect: unrelated)

        XCTAssertEqual(selectedPinIDs, [pin.id])
        XCTAssertEqual(selectedGroupIDs, [group.id])
        XCTAssertEqual(selectedHeatZoneIDs, [zone.id])
        XCTAssertEqual(selectedFeaturesCount, 0)
        XCTAssertEqual(deselectedFeaturesCount, 0)

        // Non-interactive mode suppresses all selection routing.
        coordinator.parent = makeRepresentable(false)
        coordinator.mapView(mapView, didSelect: pinAnnotation)
        coordinator.mapView(mapView, didSelect: groupAnnotation)
        coordinator.mapView(mapView, didSelect: zoneAnnotation)

        XCTAssertEqual(selectedPinIDs, [pin.id])
        XCTAssertEqual(selectedGroupIDs, [group.id])
        XCTAssertEqual(selectedHeatZoneIDs, [zone.id])
    }
}

#endif

#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import SwiftUI
import XCTest
@testable import SAVE

@MainActor
final class LiveMapSearchStateTests: XCTestCase {
    private let region = MKCoordinateRegion(center: .init(latitude: 25.04, longitude: 121.54),
                                             span: .init(latitudeDelta: 0.07, longitudeDelta: 0.07))
    private func result(_ name: String) throws -> LiveMapPlace {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: region.center)); item.name = name
        return try XCTUnwrap(LiveMapPlace.search(item))
    }
    func testLateOldResponseCannotReplaceNewSearch() async throws {
        var pending: [String: CheckedContinuation<[LiveMapPlace], Error>] = [:]
        let model = LiveMapSearchModel { text, _ in
            try await withCheckedThrowingContinuation { pending[text] = $0 }
        }
        model.submit("Old café", region: region)
        while pending["Old café"] == nil { await Task.yield() }
        model.submit("New café", region: region)
        while pending["New café"] == nil { await Task.yield() }
        pending["New café"]?.resume(returning: [try result("New café")])
        while model.searching { await Task.yield() }
        pending["Old café"]?.resume(returning: [try result("Old café")])
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(model.values.map(\.place.name), ["New café"])
        XCTAssertEqual(model.query, "New café")
    }
    func testResetRejectsInFlightResultsAndClearsHistory() async throws {
        var pending: CheckedContinuation<[LiveMapPlace], Error>?
        let model = LiveMapSearchModel { _, _ in try await withCheckedThrowingContinuation { pending = $0 } }
        model.submit("Private query", region: region)
        while pending == nil { await Task.yield() }
        model.reset()
        pending?.resume(returning: [try result("Old account result")])
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(model.query.isEmpty); XCTAssertTrue(model.recent.isEmpty)
        XCTAssertTrue(model.values.isEmpty); XCTAssertFalse(model.searching)
    }
    func testHistoryOnlyRecordsIntentAndReopenKeepsCompletedResults() async throws {
        let place = try result("Coffee")
        var calls = 0
        let model = LiveMapSearchModel { _, _ in calls += 1; return [place] }
        model.query = "Coffee"; model.queryChanged(region: region)
        XCTAssertTrue(model.recent.isEmpty)
        model.submit(region: region)
        while model.searching { await Task.yield() }
        model.suspend(); model.resume(region: region)
        XCTAssertEqual(model.query, "Coffee"); XCTAssertEqual(model.values.count, 1)
        XCTAssertEqual(calls, 1)
        model.submit("coffee", region: region)
        XCTAssertEqual(model.recent, ["coffee"])
        model.clearRecent(); XCTAssertTrue(model.recent.isEmpty)
        XCTAssertEqual(model.query, "coffee")
        model.reset()
    }
    func testFailureCanRetryAndEmptyQueryRestoresInitialState() async {
        var calls = 0
        let model = LiveMapSearchModel { _, _ in
            calls += 1
            if calls == 1 { throw URLError(.notConnectedToInternet) }
            return []
        }
        model.submit("Cafe", region: region)
        while model.searching { await Task.yield() }
        XCTAssertEqual(model.failure, .unavailable)
        model.submit(region: region)
        while model.searching { await Task.yield() }
        XCTAssertEqual(model.failure, .empty)
        model.query = ""; model.queryChanged(region: region)
        XCTAssertNil(model.failure); XCTAssertFalse(model.searching)
        XCTAssertEqual(model.recent, ["Cafe"])
    }
}
#endif

#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import UIKit
import XCTest
@testable import SAVE

@MainActor
final class LiveMapLayeringAndDockTests: XCTestCase {
    private let taipeiCenter = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    /// Wednesday 2026-12-16 13:00 UTC (weekday = 4 -> Google day = 3).
    private var wednesday1PM: Date {
        utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 13, minute: 0))!
    }

    private func openWednesdayPeriods(openMinutes: Int = 11 * 60, closeMinutes: Int = 22 * 60) -> [SavePlaceOpeningPeriod] {
        [SavePlaceOpeningPeriod(day: 3, openMinutes: openMinutes, closeMinutes: closeMinutes)]
    }

    private func makePlace(
        id: UUID = UUID(),
        name: String,
        category: PlaceCategory = .food,
        status: PlaceStatus = .wantToGo,
        latOffset: Double = 0,
        lonOffset: Double = 0,
        openingPeriods: [SavePlaceOpeningPeriod]? = nil,
        bookingUrl: String? = nil,
        bookingProvider: String? = nil,
        extractedDishes: [String]? = nil,
        highlights: [String]? = nil,
        mergedSources: [PlaceSourceRecord]? = nil
    ) -> Place {
        var place = Place(
            id: id,
            name: name,
            address: "台北市大安區仁愛路四段 1 號",
            latitude: taipeiCenter.latitude + latOffset,
            longitude: taipeiCenter.longitude + lonOffset,
            category: category,
            status: status,
            sourceUrl: "https://threads.net/@creator1/post/1",
            sourcePlatform: .threads,
            extractedDishes: extractedDishes,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        place.sourceHandle = "creator1"
        place.placeHighlights = highlights
        place.openingPeriods = openingPeriods
        place.bookingUrl = bookingUrl
        place.bookingProvider = bookingProvider
        place.mergedSources = mergedSources
        return place
    }

    func testSinglePinDescriptorCapturesVisitedMultiSourceAndBookingState() throws {
        let basePlace = makePlace(name: "Plain Spot", status: .wantToGo)
        let visitedPlace = makePlace(
            id: basePlace.id,
            name: "Plain Spot",
            status: .visited,
            bookingUrl: "https://inline.app/booking/test-venue",
            bookingProvider: "inline",
            mergedSources: [
                PlaceSourceRecord(platform: .instagram, sourceUrl: "https://instagram.com/p/abc", handle: "creator2"),
                PlaceSourceRecord(platform: .tiktok, sourceUrl: "https://tiktok.com/@creator3/video/1", handle: "creator3")
            ]
        )

        let basePin = try XCTUnwrap(LiveMapPlace.saved(basePlace))
        let visitedPin = try XCTUnwrap(LiveMapPlace.saved(visitedPlace))

        let baseDesc = LiveLoupeSinglePinDescriptor.makeForSavedPin(basePin)
        let visitedDesc = LiveLoupeSinglePinDescriptor.makeForSavedPin(visitedPin)

        XCTAssertFalse(baseDesc.isVisited)
        XCTAssertEqual(baseDesc.endorsementSourceCount, 1)
        XCTAssertFalse(baseDesc.showsMultiSourceBadge)
        XCTAssertNil(baseDesc.multiSourceBadgeLabel)
        XCTAssertFalse(baseDesc.hasVerifiedBooking)

        XCTAssertTrue(visitedDesc.isVisited)
        XCTAssertEqual(visitedDesc.endorsementSourceCount, 3)
        XCTAssertTrue(visitedDesc.showsMultiSourceBadge)
        XCTAssertEqual(visitedDesc.multiSourceBadgeLabel, "3")
        XCTAssertTrue(visitedDesc.hasVerifiedBooking)
        XCTAssertNotEqual(baseDesc.visualSignature, visitedDesc.visualSignature)
        XCTAssertNotEqual(baseDesc.renderCacheKey(scale: 3.0), visitedDesc.renderCacheKey(scale: 3.0))

        // Invalid or credentialed booking URLs must never trigger the booking badge.
        let unsafeBookingPlace = makePlace(
            name: "Unsafe Booking",
            bookingUrl: "https://user:pass@inline.app/bad"
        )
        let unsafeDesc = LiveLoupeSinglePinDescriptor.makeForSavedPin(try XCTUnwrap(LiveMapPlace.saved(unsafeBookingPlace)))
        XCTAssertFalse(unsafeDesc.hasVerifiedBooking)

        // Sprite rendering caches cleanly for O(1) pan reuse.
        let firstSprite = LiveLoupePinRenderer.shared.singlePinSprite(for: visitedDesc, scale: 3.0)
        XCTAssertGreaterThan(firstSprite.image.size.width, 0)
        let cached = LiveLoupePinRenderer.shared.cachedSinglePinSprite(for: visitedDesc, scale: 3.0)
        XCTAssertNotNil(cached)
        let secondSprite = LiveLoupePinRenderer.shared.singlePinSprite(for: visitedDesc, scale: 3.0)
        XCTAssertTrue(firstSprite.image === secondSprite.image)
    }

    func testMapFieldFiltersIndividualAndComposablePredicates() throws {
        // 1. Open + Walkable (~220m) + Multi-source (2)
        let ideal = makePlace(
            name: "Ideal Bistro",
            latOffset: 0.002,
            openingPeriods: openWednesdayPeriods(),
            mergedSources: [PlaceSourceRecord(platform: .instagram, sourceUrl: "https://instagram.com/p/ideal", handle: "ig_food")]
        )
        // 2. Open + Far (~2.2 km) + Single-source
        let farOpen = makePlace(
            name: "Far Open Ramen",
            latOffset: 0.02,
            openingPeriods: openWednesdayPeriods()
        )
        // 3. Closed + Walkable (~110m) + Multi-source
        let closedNear = makePlace(
            name: "Closed Bar",
            latOffset: 0.001,
            openingPeriods: openWednesdayPeriods(openMinutes: 18 * 60, closeMinutes: 23 * 60),
            mergedSources: [PlaceSourceRecord(platform: .instagram, sourceUrl: "https://instagram.com/p/bar", handle: "ig_bar")]
        )
        // 4. Unknown hours + Walkable (~110m) + Single-source
        let unknownHours = makePlace(
            name: "No Hours Cafe",
            latOffset: -0.001,
            openingPeriods: nil
        )

        let pins = try [ideal, farOpen, closedNear, unknownHours].map { try XCTUnwrap(LiveMapPlace.saved($0)) }

        let openOnly = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.openNow],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(Set(openOnly.map(\.place.name)), ["Ideal Bistro", "Far Open Ramen"])

        let walkOnly = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.walk10m],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(Set(walkOnly.map(\.place.name)), ["Ideal Bistro", "Closed Bar", "No Hours Cafe"])

        let multiOnly = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.multiSource],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(Set(multiOnly.map(\.place.name)), ["Ideal Bistro", "Closed Bar"])

        let allThree = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.openNow, .walk10m, .multiSource],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(allThree.map(\.place.name), ["Ideal Bistro"])

        // Missing or non-finite reference coordinate with walk10m returns empty safely instead of crashing.
        let walkNoRef = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.walk10m],
            referenceCoordinate: nil,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertTrue(walkNoRef.isEmpty)

        let walkNaNRef = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [.walk10m],
            referenceCoordinate: CLLocationCoordinate2D(latitude: .nan, longitude: 121.56),
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertTrue(walkNaNRef.isEmpty)
    }

    func testMapFieldFilterMonotonicityProperty() throws {
        var pins: [LiveMapPlace] = []
        for idx in 0..<40 {
            let isOpen = idx % 3 == 0
            let isMulti = idx % 4 == 0
            let place = makePlace(
                name: "Spot \(idx)",
                latOffset: Double(idx % 10) * 0.0015,
                lonOffset: Double(idx / 10) * 0.001,
                openingPeriods: isOpen ? openWednesdayPeriods() : (idx % 2 == 0 ? openWednesdayPeriods(openMinutes: 19 * 60, closeMinutes: 23 * 60) : nil),
                mergedSources: isMulti ? [PlaceSourceRecord(platform: .instagram, sourceUrl: "https://instagram.com/p/\(idx)", handle: "h\(idx)")] : nil
            )
            pins.append(try XCTUnwrap(LiveMapPlace.saved(place)))
        }

        let emptyResult = LiveMapFieldFilterEngine.filter(
            pins,
            activeFilters: [],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(emptyResult.map(\.id), pins.map(\.id))

        let subsets: [Set<LiveMapFieldFilter>] = [
            [], [.openNow], [.walk10m], [.multiSource],
            [.openNow, .walk10m], [.openNow, .multiSource], [.walk10m, .multiSource],
            [.openNow, .walk10m, .multiSource]
        ]
        var resultsBySubset: [Set<LiveMapFieldFilter>: Set<String>] = [:]
        for subset in subsets {
            let ids = Set(LiveMapFieldFilterEngine.filter(
                pins,
                activeFilters: subset,
                referenceCoordinate: taipeiCenter,
                now: wednesday1PM,
                calendar: utcCalendar
            ).map(\.id))
            resultsBySubset[subset] = ids
        }

        // Property: adding any filter never expands the result set.
        for base in subsets {
            for extra in LiveMapFieldFilter.allCases {
                let superset = base.union([extra])
                XCTAssertTrue(
                    resultsBySubset[superset]!.isSubset(of: resultsBySubset[base]!),
                    "Adding \(extra) expanded results beyond \(base)"
                )
            }
        }
    }

    func testNearbyPickPermutationAndLatestIdentityWin() {
        // A pairwise 25 m tolerance creates a cycle at 10, 30 and 50 m.
        let spots = [10, 30, 50].map { metres in
            makePlace(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", 60 - metres))!,
                      name: "\(metres)", latOffset: Double(metres) / 111_320)
        }
        func pick(_ input: [Place]) -> LiveOpenNearbyPickerState {
            .build(from: input, referenceCoordinate: taipeiCenter, now: wednesday1PM,
                   calendar: utcCalendar, allowUnknownHoursFallback: true)
        }
        let expected = spots.map(\.id)
        for first in 0..<3 {
            for step in [1, 2] {
                let order = (0..<3).map { spots[(first + step * $0) % 3] }
                XCTAssertEqual(pick(order).candidates.map(\.id), expected)
            }
        }
        let a = spots[0]
        var visited = a
        visited.status = .visited
        XCTAssertTrue(pick([a, visited]).isEmpty)
        XCTAssertEqual(pick([visited, a, a]).candidates.map(\.id), [a.id])
    }

    func testNearbyPickRechecksRadiusAndHoursAcrossChanges() throws {
        let local = makePlace(name: "Update", latOffset: 0.001)
        let pending = makePlace(name: "Other", latOffset: 0.002)
        let state = LiveOpenNearbyPickerState.build(
            from: [local, pending], referenceCoordinate: taipeiCenter,
            now: wednesday1PM, calendar: utcCalendar, maxWalkMeters: 300, allowUnknownHoursFallback: true)
        func refresh(_ place: Place) throws -> LiveOpenNearbyPickerState {
            try XCTUnwrap(state.reconciled(with: [place, pending], now: wednesday1PM, calendar: utcCalendar))
        }
        var moved = local
        moved.latitude = taipeiCenter.latitude + 0.004
        XCTAssertEqual(try refresh(moved).candidates.map(\.id), [pending.id])
        moved.latitude = taipeiCenter.latitude + 0.0015
        XCTAssertEqual(try refresh(moved).current?.distanceMeters ?? 0, 167, accuracy: 2)
        var confirmed = local
        confirmed.openingPeriods = openWednesdayPeriods()
        let updated = try refresh(confirmed)
        XCTAssertEqual(updated.candidates.map(\.id), [confirmed.id])
        XCTAssertFalse(updated.hoursUnconfirmed)
        let fallback = try XCTUnwrap(updated.reconciled(with: [local, pending], now: wednesday1PM, calendar: utcCalendar))
        XCTAssertTrue(fallback.hoursUnconfirmed)
        XCTAssertEqual(fallback.candidates.count, 2)
    }

    func testNearbyPickGeographicBoundaries() {
        var across = makePlace(name: "Across")
        across.latitude = 0
        across.longitude = -179.999
        func pick(_ center: CLLocationCoordinate2D, _ radius: Double) -> LiveOpenNearbyPickerState {
            .build(from: [across], referenceCoordinate: center, now: wednesday1PM, calendar: utcCalendar,
                   maxWalkMeters: radius, allowUnknownHoursFallback: true)
        }
        let center = CLLocationCoordinate2D(latitude: 0, longitude: 179.999)
        XCTAssertEqual(pick(center, 225).current?.distanceMeters ?? 0, 222.6, accuracy: 1)
        XCTAssertTrue(pick(center, 220).isEmpty)
        for radius in [-1.0, .infinity, .nan] {
            XCTAssertTrue(pick(center, radius).isEmpty)
        }
        XCTAssertTrue(pick(.init(latitude: 0, longitude: -180.0001), 300).isEmpty)
        across.latitude = 89
        across.longitude = 0.1
        XCTAssertFalse(pick(.init(latitude: 89, longitude: 0), 210).isEmpty)
    }

    func testNearbyPickBurstAtTwoThousandPlaces() {
        let places = (0..<2_000).map { makePlace(name: "Place \($0)", latOffset: Double($0) * 0.00001) }
        var timings = [Double]()
        for _ in 0..<5 {
            let start = Date()
            let state = LiveOpenNearbyPickerState.build(
                from: places, referenceCoordinate: taipeiCenter, now: wednesday1PM,
                calendar: utcCalendar, maxWalkMeters: 300, allowUnknownHoursFallback: true)
            timings.append(Date().timeIntervalSince(start) * 1000)
            XCTAssertTrue((265...275).contains(state.candidates.count))
        }
        print("PICK_2000_MS \(timings.sorted())")
    }

    func testUnknownHoursAreSeparateFromOpenAndNeverIncludeClosedOrVisitedPlaces() {
        let unknown = makePlace(name: "Unknown", latOffset: 0.001)
        let empty = makePlace(name: "No hours", latOffset: 0.003, openingPeriods: [])
        let open = makePlace(name: "Open", latOffset: 0.005, openingPeriods: openWednesdayPeriods())
        let closed = makePlace(name: "Dinner", openingPeriods: openWednesdayPeriods(openMinutes: 1080, closeMinutes: 1320))
        let excluded = [closed, makePlace(name: "Visited", status: .visited), makePlace(name: "Far", latOffset: 0.04)]
        func pick(_ places: [Place]) -> LiveOpenNearbyPickerState {
            .build(from: places, referenceCoordinate: taipeiCenter, now: wednesday1PM,
                   calendar: utcCalendar, allowUnknownHoursFallback: true)
        }
        XCTAssertTrue(pick(excluded).isEmpty)
        let preferred = pick([unknown, open, empty] + excluded)
        XCTAssertFalse(preferred.hoursUnconfirmed)
        XCTAssertEqual(preferred.candidates.map(\.id), [open.id])
        let fallback = pick([empty, unknown] + excluded)
        XCTAssertTrue(fallback.hoursUnconfirmed)
        XCTAssertEqual(fallback.candidates.map(\.id), [unknown.id, empty.id])
        XCTAssertNil(fallback.current?.closingLabel)
        var updated = unknown
        updated.openingPeriods = closed.openingPeriods
        let remaining = fallback.reconciled(with: [updated, empty], now: wednesday1PM, calendar: utcCalendar)
        XCTAssertEqual(remaining?.hoursUnconfirmed, true)
        XCTAssertEqual(remaining?.current?.id, empty.id)
    }

    func testOpenNearbyPickerFiltersUnvisitedOpenWalkableAndCyclesWithoutRepeats() {
        let p1 = makePlace(
            name: "Closest Open Dumplings",
            status: .wantToGo,
            latOffset: 0.001,
            openingPeriods: openWednesdayPeriods(),
            extractedDishes: ["Soup Dumplings", "Beef Noodle"],
            highlights: ["Arrive before 13:30"]
        )
        let p2 = makePlace(
            name: "Second Open Cafe",
            category: .cafe,
            status: .wantToGo,
            latOffset: 0.003,
            openingPeriods: openWednesdayPeriods()
        )
        let p3 = makePlace(
            name: "Third Open Bakery",
            category: .cafe,
            status: .wantToGo,
            latOffset: 0.005,
            openingPeriods: openWednesdayPeriods()
        )
        let p4 = makePlace(
            name: "Fourth Open Noodles",
            status: .wantToGo,
            latOffset: 0.007,
            openingPeriods: openWednesdayPeriods()
        )
        let visitedOpen = makePlace(
            name: "Already Visited",
            status: .visited,
            latOffset: 0.0005,
            openingPeriods: openWednesdayPeriods()
        )
        let closedNear = makePlace(
            name: "Closed Dinner",
            status: .wantToGo,
            latOffset: 0.0005,
            openingPeriods: openWednesdayPeriods(openMinutes: 18 * 60, closeMinutes: 23 * 60)
        )
        let farOpen = makePlace(
            name: "Too Far Open",
            status: .wantToGo,
            latOffset: 0.05,
            openingPeriods: openWednesdayPeriods()
        )

        var state = LiveOpenNearbyPickerState.build(
            from: [p4, visitedOpen, closedNear, farOpen, p2, p1, p3],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar,
            language: .traditionalChinese
        )

        XCTAssertEqual(state.candidates.count, 4)
        XCTAssertTrue(state.canShuffle)
        XCTAssertEqual(state.current?.pin.place.name, "Closest Open Dumplings")
        XCTAssertEqual(state.current?.topDishes, ["Soup Dumplings", "Beef Noodle"])
        XCTAssertEqual(state.current?.highlight, "Arrive before 13:30")
        XCTAssertEqual(state.current?.closingLabel, "營業至 22:00")

        // First full cycle must visit all 4 distinct picks with ZERO repeats.
        var cycleIDs: [UUID] = []
        if let first = state.current { cycleIDs.append(first.id) }
        for _ in 0..<3 {
            if let next = state.nextPick() {
                cycleIDs.append(next.id)
            }
        }
        XCTAssertEqual(cycleIDs.count, 4)
        XCTAssertEqual(Set(cycleIDs).count, 4, "Shuffle cycle repeated a candidate before exhausting all picks")

        // Next pick wraps cleanly to a fresh cycle and never gets stuck.
        let wrapped = state.nextPick()
        XCTAssertNotNil(wrapped)
        XCTAssertEqual(wrapped?.id, cycleIDs[0])
    }

    func testOpenNearbyPickerHonestEmptyStateForSparseUser() {
        let closed = makePlace(
            name: "Closed Place",
            status: .wantToGo,
            openingPeriods: openWednesdayPeriods(openMinutes: 19 * 60, closeMinutes: 23 * 60)
        )
        var emptyState = LiveOpenNearbyPickerState.build(
            from: [closed],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertTrue(emptyState.isEmpty)
        XCTAssertNil(emptyState.current)
        XCTAssertFalse(emptyState.canShuffle)
        XCTAssertNil(emptyState.nextPick())
    }

    func testMicroRoutePlannerProducesLunchCafeWalkDinnerAndFeedsLiveRoutePlan() async {
        let lunch = makePlace(name: "Beef Noodle Lunch", category: .food, latOffset: 0.001, lonOffset: 0.001)
        let cafe = makePlace(name: "Pour-Over Cafe", category: .cafe, latOffset: 0.003, lonOffset: 0.002)
        let walk = makePlace(name: "Huashan Park Walk", category: .attraction, latOffset: 0.005, lonOffset: 0.003)
        let dinner = makePlace(name: "Izakaya Dinner", category: .bar, latOffset: 0.007, lonOffset: 0.004)

        let draft = LiveMicroRoutePlanner.plan(
            from: [dinner, walk, cafe, lunch],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )

        XCTAssertFalse(draft.isEmpty)
        XCTAssertEqual(draft.stops.count, 4)
        XCTAssertEqual(draft.stops.map(\.role), [.lunch, .cafe, .walk, .dinner])
        XCTAssertEqual(draft.stops.map(\.pin.place.name), [
            "Beef Noodle Lunch",
            "Pour-Over Cafe",
            "Huashan Park Walk",
            "Izakaya Dinner"
        ])
        XCTAssertEqual(draft.estimatedWalkMinutesBetweenStops.count, 3)
        XCTAssertNotNil(draft.boundingRegion)

        // Feed ordered stops into LiveRoutePlan with deterministic mock walking directions.
        final class StubDirections: LiveWalkingDirections {
            func route() async throws -> MKRoute { MKRoute() }
            func cancel() {}
        }

        let routePlan = LiveRoutePlan(
            ownerSubject: "test-owner",
            sessionGeneration: 1,
            makeDirections: { _ in StubDirections() },
            sessionIsCurrent: { true }
        )
        await routePlan.build(draft.pins, listID: UUID())
        XCTAssertEqual(routePlan.stops.map(\.id), draft.pins.map(\.id))
        XCTAssertEqual(routePlan.routes.count, 3)
        XCTAssertTrue(routePlan.isAccessValidated)

        routePlan.cancel()
        XCTAssertTrue(routePlan.routes.isEmpty)
        XCTAssertTrue(routePlan.stops.isEmpty)
    }

    func testMicroRoutePlannerEmptyStateWhenFewerThanTwoMappablePlaces() {
        let single = makePlace(name: "Only One", category: .food)
        let draft = LiveMicroRoutePlanner.plan(from: [single], referenceCoordinate: taipeiCenter)
        XCTAssertTrue(draft.isEmpty)
        XCTAssertTrue(draft.stops.isEmpty)
        XCTAssertTrue(draft.estimatedWalkMinutesBetweenStops.isEmpty)
    }

    func testMicroRoutePlannerReturnsEmptyWhenPlacesAreScatteredAcrossCities() {
        // 4 places in 4 distant cities (Taipei, Taichung, Kaohsiung, Tokyo) — no walkable cluster exists.
        let taipei = makePlace(name: "Taipei Ramen", category: .food, latOffset: 0.0, lonOffset: 0.0)
        let taichung = makePlace(name: "Taichung Cafe", category: .cafe, latOffset: -0.9, lonOffset: -0.85)
        let kaohsiung = makePlace(name: "Kaohsiung Park", category: .attraction, latOffset: -2.4, lonOffset: -1.2)
        let tokyo = makePlace(name: "Tokyo Izakaya", category: .bar, latOffset: 10.6, lonOffset: 14.2)

        let scatteredDraft = LiveMicroRoutePlanner.plan(
            from: [taipei, taichung, kaohsiung, tokyo],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertTrue(scatteredDraft.isEmpty, "Intercity scattered places must not fabricate a walkable micro-route")
        XCTAssertTrue(scatteredDraft.stops.isEmpty)
        XCTAssertTrue(scatteredDraft.estimatedWalkMinutesBetweenStops.isEmpty)

        // If unvisited saves are scattered across cities but a visited save shares a walkable neighborhood
        // with an unvisited save, the planner falls back to the walkable cluster without bypassing radiusMeters.
        let nearbyVisited = makePlace(
            name: "Taipei Nearby Cafe",
            category: .cafe,
            status: .visited,
            latOffset: 0.004,
            lonOffset: 0.002
        )
        let mixedDraft = LiveMicroRoutePlanner.plan(
            from: [taipei, tokyo, nearbyVisited],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertEqual(mixedDraft.stops.count, 2)
        XCTAssertEqual(Set(mixedDraft.stops.map(\.pin.place.name)), ["Taipei Ramen", "Taipei Nearby Cafe"])
    }

    func testMergingRequiredPinsPreservesMicroRouteStopsUnderIncompatibleMapFilters() throws {
        let lunch = makePlace(name: "Unvisited Lunch", category: .food, status: .wantToGo, latOffset: 0.001, lonOffset: 0.001)
        let cafe = makePlace(name: "Unvisited Cafe", category: .cafe, status: .wantToGo, latOffset: 0.003, lonOffset: 0.002)
        let visitedBar = makePlace(name: "Visited Bar", category: .bar, status: .visited, latOffset: 0.005, lonOffset: 0.003)

        let savedPins = [lunch, cafe, visitedBar].compactMap(LiveMapPlace.saved)
        let draft = LiveMicroRoutePlanner.plan(
            from: [lunch, cafe, visitedBar],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertEqual(draft.stops.count, 2)

        // Simulate user having "Visited" filter active: LiveMapPinScope excludes the unvisited micro-route stops.
        let scopedVisitedOnly = LiveMapPinScope.resolve(
            saved: savedPins,
            discovery: [],
            friendEntries: [],
            groupPlaces: [],
            savedPlaces: [lunch, cafe, visitedBar],
            searchPin: nil,
            savedOnly: true,
            showsFriends: false,
            hasActiveCollaborativeList: false,
            broadenActiveList: false,
            city: .all,
            category: nil,
            status: .visited,
            sourceFilter: .saved
        )
        XCTAssertEqual(scopedVisitedOnly.map(\.place.name), ["Visited Bar"])

        let merged = LiveMapFieldFilterEngine.mergingRequiredPins(
            scopedVisitedOnly,
            requiredPins: draft.pins
        )
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(Set(merged.map(\.id)).count, 3, "Merged pins must not duplicate existing IDs")
        for stopPin in draft.pins {
            XCTAssertTrue(merged.contains(where: { $0.id == stopPin.id }), "Active micro-route stop missing from map pins")
        }

        // Re-merging already-present pins must be idempotent (zero duplicates).
        let mergedAgain = LiveMapFieldFilterEngine.mergingRequiredPins(merged, requiredPins: draft.pins)
        XCTAssertEqual(mergedAgain.map(\.id), merged.map(\.id))
    }

    func testQuickPlanSnapshotsReconcileDeletedAndUpdatedPlaces() {
        let p1 = makePlace(
            name: "First Dumplings",
            category: .food,
            status: .wantToGo,
            latOffset: 0.001,
            lonOffset: 0.001,
            openingPeriods: openWednesdayPeriods()
        )
        let p2 = makePlace(
            name: "Second Cafe",
            category: .cafe,
            status: .wantToGo,
            latOffset: 0.003,
            lonOffset: 0.002,
            openingPeriods: openWednesdayPeriods()
        )

        // Open-nearby picker drops deleted current candidate and refreshes surviving candidate metadata.
        let picker = LiveOpenNearbyPickerState.build(
            from: [p1, p2],
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: utcCalendar,
            language: .traditionalChinese
        )
        XCTAssertEqual(picker.current?.id, p1.id)

        var renamedP2 = p2
        renamedP2.name = "Second Cafe Renamed"
        let afterDeletingCurrent = picker.reconciled(
            with: [renamedP2],
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(afterDeletingCurrent?.candidates.count, 1)
        XCTAssertEqual(afterDeletingCurrent?.current?.id, p2.id)
        XCTAssertEqual(afterDeletingCurrent?.current?.pin.place.name, "Second Cafe Renamed")
        XCTAssertNil(afterDeletingCurrent?.reconciled(with: [], now: wednesday1PM, calendar: utcCalendar))

        // Checking in a nearby pick as .visited must also remove it and advance to remaining unvisited picks.
        var visitedP1 = p1
        visitedP1.status = .visited
        let afterCheckingInCurrent = picker.reconciled(
            with: [visitedP1, renamedP2],
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(afterCheckingInCurrent?.candidates.count, 1)
        XCTAssertEqual(afterCheckingInCurrent?.current?.id, p2.id)
        var visitedP2 = renamedP2
        visitedP2.status = .visited
        XCTAssertNil(afterCheckingInCurrent?.reconciled(
            with: [visitedP1, visitedP2],
            now: wednesday1PM,
            calendar: utcCalendar
        ))

        // Micro-route draft refreshes updated stop metadata and invalidates when any stop is deleted.
        let draft = LiveMicroRoutePlanner.plan(
            from: [p1, p2],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertEqual(draft.stops.count, 2)

        let refreshedDraft = draft.reconciled(with: [p1, renamedP2])
        XCTAssertEqual(refreshedDraft?.stops.count, 2)
        XCTAssertEqual(refreshedDraft?.stops.last?.pin.place.name, "Second Cafe Renamed")
        XCTAssertNil(draft.reconciled(with: [renamedP2]), "Deleting a stop must invalidate the active micro-route draft")
    }

    func testMicroRoutePlannerRespectsKnownOpeningHoursAndFlagsConflicts() throws {
        // Wednesday (day = 3):
        // - Dinner-Only Izakaya (closer to center, so it comes first in geo order): 18:00–22:00
        // - Lunch Ramen: 11:30–14:30
        // - Afternoon Cafe: 13:00–18:00
        // - Closed-All-Day Bistro: open only on Monday (day = 1)
        let dinnerOnly = makePlace(
            name: "Dinner Only Izakaya",
            category: .food,
            status: .wantToGo,
            latOffset: 0.0005,
            lonOffset: 0.0005,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 18 * 60, closeMinutes: 22 * 60)]
        )
        let lunchSpot = makePlace(
            name: "Lunch Ramen",
            category: .food,
            status: .wantToGo,
            latOffset: 0.002,
            lonOffset: 0.002,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 11 * 60 + 30, closeMinutes: 14 * 60 + 30)]
        )
        let afternoonCafe = makePlace(
            name: "Afternoon Cafe",
            category: .cafe,
            status: .wantToGo,
            latOffset: 0.003,
            lonOffset: 0.002,
            openingPeriods: [SavePlaceOpeningPeriod(day: 3, openMinutes: 13 * 60, closeMinutes: 18 * 60)]
        )

        let draft = LiveMicroRoutePlanner.plan(
            from: [dinnerOnly, lunchSpot, afternoonCafe],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(draft.stops.count, 3)
        XCTAssertFalse(draft.hasOpeningHoursConflict, "Compatible lunch, cafe, and dinner slots must have zero hours conflicts")

        let lunchAssigned = try XCTUnwrap(draft.stops.first(where: { $0.role == .lunch }))
        let dinnerAssigned = try XCTUnwrap(draft.stops.first(where: { $0.role == .dinner }))
        XCTAssertEqual(lunchAssigned.pin.place.id, lunchSpot.id, "Lunch slot must pick lunch-open restaurant, not dinner-only venue")
        XCTAssertEqual(dinnerAssigned.pin.place.id, dinnerOnly.id, "Dinner-only restaurant must be routed to dinner slot (18:30)")
        XCTAssertFalse(lunchAssigned.hasOpeningHoursConflict)
        XCTAssertFalse(dinnerAssigned.hasOpeningHoursConflict)

        // When only a closed-on-Wednesday spot and an open cafe exist, the closed stop must explicitly surface an hours conflict.
        let closedOnWednesday = makePlace(
            name: "Monday Only Bistro",
            category: .food,
            status: .wantToGo,
            latOffset: 0.001,
            lonOffset: 0.001,
            openingPeriods: [SavePlaceOpeningPeriod(day: 1, openMinutes: 11 * 60, closeMinutes: 21 * 60)]
        )
        let conflictDraft = LiveMicroRoutePlanner.plan(
            from: [closedOnWednesday, afternoonCafe],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese,
            now: wednesday1PM,
            calendar: utcCalendar
        )
        XCTAssertEqual(conflictDraft.stops.count, 2)
        XCTAssertTrue(conflictDraft.hasOpeningHoursConflict)
        let closedStop = try XCTUnwrap(conflictDraft.stops.first(where: { $0.pin.place.id == closedOnWednesday.id }))
        let openStop = try XCTUnwrap(conflictDraft.stops.first(where: { $0.pin.place.id == afternoonCafe.id }))
        XCTAssertTrue(closedStop.hasOpeningHoursConflict, "Stop known to be closed at its scheduled time must flag hasOpeningHoursConflict")
        XCTAssertFalse(openStop.hasOpeningHoursConflict)
    }

    func testMicroRoutePlannerAdvancesStartTimesForLongWalkingLegs() throws {
        // Place lunch and cafe ~2.4 km apart (~30 min walk) within the 3.5 km cluster radius.
        let lunch = makePlace(name: "North Lunch", category: .food, latOffset: 0.0, lonOffset: 0.0)
        let cafe = makePlace(name: "South Cafe", category: .cafe, latOffset: 0.0215, lonOffset: 0.0)
        let walk = makePlace(name: "East Park", category: .attraction, latOffset: 0.0215, lonOffset: 0.018)
        let dinner = makePlace(name: "West Dinner", category: .bar, latOffset: 0.002, lonOffset: 0.018)

        let draft = LiveMicroRoutePlanner.plan(
            from: [lunch, cafe, walk, dinner],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertEqual(draft.stops.count, 4)
        XCTAssertEqual(draft.estimatedWalkMinutesBetweenStops.count, 3)

        // Lunch -> Cafe leg is ~2.4 km (> 25 min walk), so Cafe must be pushed past nominal 14:00 (840 min).
        let lunchStart = try XCTUnwrap(TripClock.minutes(fromDisplay: draft.stops[0].scheduledTimeLabel))
        let cafeStart = try XCTUnwrap(TripClock.minutes(fromDisplay: draft.stops[1].scheduledTimeLabel))
        XCTAssertGreaterThan(draft.estimatedWalkMinutesBetweenStops[0], 15)
        XCTAssertGreaterThan(cafeStart, 14 * 60, "Long walking leg must advance cafe start past 14:00")
        XCTAssertGreaterThanOrEqual(cafeStart, lunchStart + draft.stops[0].durationMinutes + draft.estimatedWalkMinutesBetweenStops[0])

        // Global feasibility invariant across every consecutive leg in the itinerary.
        for idx in 0..<(draft.stops.count - 1) {
            let startA = try XCTUnwrap(TripClock.minutes(fromDisplay: draft.stops[idx].scheduledTimeLabel))
            let startB = try XCTUnwrap(TripClock.minutes(fromDisplay: draft.stops[idx + 1].scheduledTimeLabel))
            let walkMin = draft.estimatedWalkMinutesBetweenStops[idx]
            XCTAssertGreaterThanOrEqual(
                startB,
                startA + draft.stops[idx].durationMinutes + walkMin,
                "Stop \(idx + 1) starts before walking from stop \(idx) completes"
            )
        }
    }

    func testMicroRoutePlanResumesAfterMidFlightSuspensionAndReconcilesCompletedRoutes() async {
        let lunch = makePlace(name: "Ramen", category: .food, latOffset: 0.001, lonOffset: 0.001)
        let cafe = makePlace(name: "Cafe", category: .cafe, latOffset: 0.003, lonOffset: 0.002)
        let draft = LiveMicroRoutePlanner.plan(
            from: [lunch, cafe],
            referenceCoordinate: taipeiCenter,
            outputLanguage: .traditionalChinese
        )
        XCTAssertEqual(draft.pins.count, 2)

        final class ControllableDirections: LiveWalkingDirections {
            private let shouldBlock: Bool
            private var continuation: CheckedContinuation<MKRoute, Error>?
            init(shouldBlock: Bool) { self.shouldBlock = shouldBlock }
            func route() async throws -> MKRoute {
                guard shouldBlock else { return MKRoute() }
                return try await withCheckedThrowingContinuation { cont in
                    continuation = cont
                }
            }
            func cancel() {
                continuation?.resume(throwing: CancellationError())
                continuation = nil
            }
        }

        var attempt = 0
        let routePlan = LiveRoutePlan(
            ownerSubject: "test-owner",
            sessionGeneration: 1,
            makeDirections: { _ in
                attempt += 1
                return ControllableDirections(shouldBlock: attempt == 1)
            },
            sessionIsCurrent: { true }
        )

        let firstSession = UUID()
        let inFlight = Task { @MainActor in
            await routePlan.build(draft.pins, listID: firstSession)
        }
        await Task.yield()
        await Task.yield()

        // Backgrounding cancels the in-flight directions calculation.
        routePlan.suspendForNavigation()
        await inFlight.value
        XCTAssertTrue(routePlan.routes.isEmpty)
        XCTAssertFalse(routePlan.isAccessValidated)

        // Foreground resume rebuilds the interrupted draft and publishes routes.
        let resumedSession = UUID()
        await routePlan.build(draft.pins, listID: resumedSession)
        XCTAssertEqual(routePlan.routes.count, 1)
        XCTAssertTrue(routePlan.isAccessValidated)

        // Subsequent backgrounding after completion retains routes and reconciles without rebuilding.
        routePlan.suspendForNavigation()
        XCTAssertFalse(routePlan.isAccessValidated)
        XCTAssertEqual(routePlan.routes.count, 1)

        routePlan.reconcile(listID: resumedSession, places: draft.pins)
        XCTAssertTrue(routePlan.isAccessValidated)
        XCTAssertEqual(routePlan.routes.count, 1)
        XCTAssertEqual(attempt, 2, "Reconciling a completed micro-route must not re-request directions")
    }

    func testPlaceFulfillmentModelBookingProvidersDishesAndGoogleMapsURL() {
        let inlinePlace = makePlace(
            name: "Din Tai Fung",
            openingPeriods: openWednesdayPeriods(),
            bookingUrl: "https://inline.app/booking/dintaifung",
            bookingProvider: "inline",
            extractedDishes: ["Xiao Long Bao", "Truffle Dumpling", "xiao long bao"]
        )
        let model = LivePlaceFulfillmentModel.build(
            for: inlinePlace,
            at: wednesday1PM,
            calendar: utcCalendar,
            language: .traditionalChinese
        )
        XCTAssertEqual(model.bookingURL?.host, "inline.app")
        XCTAssertEqual(model.bookingProviderName, "inline")
        XCTAssertEqual(model.recommendedDishes, ["Xiao Long Bao", "Truffle Dumpling"])
        XCTAssertEqual(model.googleMapsURL?.host, "www.google.com")
        XCTAssertEqual(model.isOpenNow, true)
        XCTAssertEqual(model.closingLabel, "營業至 22:00")

        let tableCheckPlace = makePlace(
            name: "Tokyo Sushi",
            bookingUrl: "https://www.tablecheck.com/shops/tokyo-sushi/reserve",
            bookingProvider: nil
        )
        XCTAssertEqual(tableCheckPlace.bookingProviderDisplayName, "TableCheck")

        let eztablePlace = makePlace(
            name: "Taipei Steak",
            bookingUrl: "https://tw.eztable.com/restaurant/123",
            bookingProvider: "eztable"
        )
        XCTAssertEqual(eztablePlace.bookingProviderDisplayName, "EZTABLE")
    }

    func testMapFieldFilterAndPinDescriptorThroughputAt200Pins() throws {
        var pins: [LiveMapPlace] = []
        pins.reserveCapacity(200)
        for idx in 0..<200 {
            let place = makePlace(
                name: "Benchmark Venue \(idx)",
                category: PlaceCategory.allCases[idx % PlaceCategory.allCases.count],
                status: idx % 3 == 0 ? .visited : .wantToGo,
                latOffset: Double((idx % 20) - 10) * 0.0007,
                lonOffset: Double((idx / 20) - 5) * 0.0007,
                openingPeriods: idx % 2 == 0 ? openWednesdayPeriods() : nil,
                bookingUrl: idx % 5 == 0 ? "https://inline.app/booking/b\(idx)" : nil,
                bookingProvider: idx % 5 == 0 ? "inline" : nil,
                mergedSources: idx % 4 == 0
                    ? [PlaceSourceRecord(platform: .instagram, sourceUrl: "https://instagram.com/p/b\(idx)", handle: "bench\(idx)")]
                    : nil
            )
            pins.append(try XCTUnwrap(LiveMapPlace.saved(place)))
        }

        let iterations = 50
        let clock = ContinuousClock()
        var filteredTotal = 0
        var signatureAccumulator = 0
        let elapsed = clock.measure {
            for _ in 0..<iterations {
                let filtered = LiveMapFieldFilterEngine.filter(
                    pins,
                    activeFilters: [.openNow, .walk10m, .multiSource],
                    referenceCoordinate: taipeiCenter,
                    now: wednesday1PM,
                    calendar: utcCalendar
                )
                filteredTotal &+= filtered.count
                for pin in pins {
                    let desc = LiveLoupeSinglePinDescriptor.makeForSavedPin(pin)
                    signatureAccumulator &+= desc.visualSignature &+ desc.renderCacheKey(scale: 3.0).utf8.count
                }
            }
        }

        let totalMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        let perBatchMs = totalMs / Double(iterations)
        print("[100x-bench] N=200 filter+descriptor+cacheKey: \(String(format: "%.3f", perBatchMs)) ms/batch (50 runs = \(String(format: "%.2f", totalMs)) ms, filteredTotal=\(filteredTotal), acc=\(signatureAccumulator))")
        XCTAssertGreaterThan(filteredTotal, 0)
        XCTAssertLessThan(perBatchMs, 25.0, "200-pin filter + descriptor batch exceeded 25ms frame budget")
    }

    func testOpenNearbyPickerRevalidatesOpeningHoursOnReconcileAndShuffle() throws {
        let calendar = utcCalendar
        let earlySpot = makePlace(
            name: "Early Close Bistro",
            status: .wantToGo,
            latOffset: 0.001,
            openingPeriods: openWednesdayPeriods(openMinutes: 11 * 60, closeMinutes: 20 * 60)
        )
        let midSpot = makePlace(
            name: "Mid Close Cafe",
            category: .cafe,
            status: .wantToGo,
            latOffset: 0.002,
            openingPeriods: openWednesdayPeriods(openMinutes: 11 * 60, closeMinutes: 22 * 60)
        )
        let lateSpot = makePlace(
            name: "Late Night Bar",
            category: .bar,
            status: .wantToGo,
            latOffset: 0.003,
            openingPeriods: openWednesdayPeriods(openMinutes: 11 * 60, closeMinutes: 23 * 60 + 30)
        )
        let allPlaces = [earlySpot, midSpot, lateSpot]

        // At 13:00 UTC, all 3 spots are open; current pick is Early Close Bistro.
        let initial = LiveOpenNearbyPickerState.build(
            from: allPlaces,
            referenceCoordinate: taipeiCenter,
            now: wednesday1PM,
            calendar: calendar,
            language: .traditionalChinese
        )
        XCTAssertEqual(initial.candidates.map(\.id), [earlySpot.id, midSpot.id, lateSpot.id])
        XCTAssertEqual(initial.current?.id, earlySpot.id)

        // At 20:30 UTC (after Early Close Bistro closed at 20:00), foreground reconcile drops it.
        let wednesday830PM = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 20, minute: 30))
        )
        let reconciledAfterEarlyClose = try XCTUnwrap(
            initial.reconciled(with: allPlaces, now: wednesday830PM, calendar: calendar, language: .traditionalChinese)
        )
        XCTAssertEqual(reconciledAfterEarlyClose.candidates.map(\.id), [midSpot.id, lateSpot.id])
        XCTAssertEqual(reconciledAfterEarlyClose.current?.id, midSpot.id)

        // Tapping "Next pick" at 20:30 UTC when Early Close Bistro was still current advances directly to unseen Mid Close Cafe without skipping it.
        let shuffledAfterCurrentClosed = try XCTUnwrap(
            initial.advancingPickAfterReconciling(
                with: allPlaces,
                now: wednesday830PM,
                calendar: calendar,
                language: .traditionalChinese
            )
        )
        XCTAssertEqual(shuffledAfterCurrentClosed.picked.id, midSpot.id)
        XCTAssertEqual(shuffledAfterCurrentClosed.state.candidates.map(\.id), [midSpot.id, lateSpot.id])

        // At 22:15 UTC (Mid Close Cafe has also closed at 22:00), shuffling skips Mid Close Cafe and picks Late Night Bar.
        let wednesday1015PM = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 22, minute: 15))
        )
        let shuffledAfterMidClosed = try XCTUnwrap(
            shuffledAfterCurrentClosed.state.advancingPickAfterReconciling(
                with: allPlaces,
                now: wednesday1015PM,
                calendar: calendar,
                language: .traditionalChinese
            )
        )
        XCTAssertEqual(shuffledAfterMidClosed.picked.id, lateSpot.id)
        XCTAssertFalse(shuffledAfterMidClosed.state.canShuffle)

        // At 23:45 UTC (all venues closed), both reconcile and shuffle return nil so no closed venue can be recommended.
        let wednesday1145PM = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 23, minute: 45))
        )
        XCTAssertNil(
            shuffledAfterMidClosed.state.reconciled(
                with: allPlaces,
                now: wednesday1145PM,
                calendar: calendar,
                language: .traditionalChinese
            )
        )
        XCTAssertNil(
            shuffledAfterMidClosed.state.advancingPickAfterReconciling(
                with: allPlaces,
                now: wednesday1145PM,
                calendar: calendar,
                language: .traditionalChinese
            )
        )
    }
}
#endif
