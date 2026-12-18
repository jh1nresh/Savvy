import CoreLocation
import XCTest
@testable import SAVE

/// Regression coverage for duplicate Map Stamps.
///
/// The same real-world venue can reach the map through different entry points
/// (a social link with a `sourceUrl`, a Google map pin with a `googlePlaceId`,
/// a confirmed review candidate). `Place.matches(_:)` is the gate that stops a
/// second copy from being saved. These cases pin the identity signals it must
/// honour so the same place is never stamped twice.
final class PlaceDeduplicationTests: XCTestCase {

    // Same venue: saved once from Instagram (sourceUrl, no place id), then found
    // again via Google map search (place id, no sourceUrl). Must be one place.
    @MainActor
    func testSamePlaceFromDifferentSourcesIsDeduplicated() {
        let fromMapSearch = makePlace(
            name: "Hidden Moon Cafe",
            address: "No. 12, Yongkang Street, Da'an District, Taipei",
            googlePlaceId: "ChIJhiddenmoon123",
            sourceUrl: nil
        )
        let withSamePlaceId = makePlace(
            name: "Hidden Moon Cafe",
            address: "12 Yongkang St, Taipei",
            googlePlaceId: "ChIJhiddenmoon123",
            sourceUrl: "https://instagram.com/p/abc123"
        )

        // googlePlaceId is the strongest identity: two saves sharing it are one place,
        // even when their sourceUrl/address strings differ.
        XCTAssertTrue(withSamePlaceId.matches(fromMapSearch),
                      "Same googlePlaceId must be treated as the same place")
        XCTAssertTrue(fromMapSearch.matches(withSamePlaceId),
                      "matches(_:) must be symmetric for googlePlaceId")
    }

    // No place id on either side, but the same name at the same coordinate.
    // Address strings differ slightly (abbreviations) — must still dedupe.
    @MainActor
    func testSameNameAndCoordinateIsDeduplicatedDespiteAddressDrift() {
        let saved = makePlace(
            name: "Onibus Coffee",
            address: "2-14-1 Kamiuma, Setagaya",
            latitude: 35.6465,
            longitude: 139.6745,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        let resaved = makePlace(
            name: "Onibus Coffee",
            address: "2 Chome-14-1 Kamiuma, Setagaya City, Tokyo",
            latitude: 35.6465,
            longitude: 139.6745,
            googlePlaceId: nil,
            sourceUrl: nil
        )

        XCTAssertTrue(saved.matches(resaved),
                      "Same name at the same coordinate is the same place")
    }

    // Normalised source URL: a tracking query / trailing slash must not defeat dedup.
    @MainActor
    func testSameSourceURLWithTrackingParamsIsDeduplicated() {
        let saved = makePlace(
            name: "Blue Bottle",
            address: "Tokyo",
            googlePlaceId: nil,
            sourceUrl: "https://instagram.com/p/xyz/"
        )
        let resaved = makePlace(
            name: "Blue Bottle",
            address: "Tokyo",
            googlePlaceId: nil,
            sourceUrl: "https://instagram.com/p/xyz?utm_source=ig_web"
        )

        XCTAssertTrue(saved.matches(resaved),
                      "Same source post must dedupe regardless of tracking params")
    }

    // Guard against over-matching: genuinely different places stay distinct.
    @MainActor
    func testDistinctPlacesDoNotMatch() {
        let a = makePlace(
            name: "Hidden Moon Cafe",
            address: "Taipei",
            latitude: 25.0330,
            longitude: 121.5654,
            googlePlaceId: "ChIJaaa",
            sourceUrl: nil
        )
        let b = makePlace(
            name: "Ramen Nagi",
            address: "Tokyo",
            latitude: 35.6938,
            longitude: 139.7034,
            googlePlaceId: "ChIJbbb",
            sourceUrl: nil
        )

        XCTAssertFalse(a.matches(b),
                       "Different venues must never be treated as duplicates")
    }

    /// Punctuation placement is a word boundary. Backend savedPlaceLimit.normalized
    /// must stay in lockstep so a 51st distinct venue is not counted as a duplicate.
    @MainActor
    func testPunctuationPlacementKeepsNearbyVenuesDistinct() {
        let first = makePlace(
            name: "AB-C",
            address: "1 Example Road",
            latitude: 25.0,
            longitude: 121.0,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        let second = makePlace(
            name: "A-BC",
            address: "1 Example Road",
            latitude: 25.0,
            longitude: 121.0,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        XCTAssertFalse(first.matches(second))
        XCTAssertEqual(Place.consolidated([first, second]).count, 2)
        let folded = makePlace(
            name: "Ｃａｆé!",
            address: "1 Main St",
            latitude: 25.0,
            longitude: 121.0,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        let ascii = makePlace(
            name: "cafe",
            address: "1 Main St",
            latitude: 25.0005,
            longitude: 121.0,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        XCTAssertTrue(folded.matches(ascii))
    }

    /// Mid-word and word-final Latin diacritics fold away. Must stay in
    /// lockstep with backend savedPlaceLimit.normalized so a 51st venue
    /// that only differs by an accent is not counted as new.
    @MainActor
    func testLatinDiacriticsFoldForVenueIdentityIncludingMidWord() {
        let sao = makePlace(name: "São Cafe", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        let saoAscii = makePlace(name: "Sao Cafe", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        XCTAssertTrue(sao.matches(saoAscii))
        let zurich = makePlace(name: "Zürich Bar", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        let zurichAscii = makePlace(name: "Zurich Bar", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        XCTAssertTrue(zurich.matches(zurichAscii))
        let cafe = makePlace(name: "Café", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        let cafeAscii = makePlace(name: "Cafe", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        let cafeDecomposed = makePlace(name: "Cafe\u{0301}", address: "1 Example Road", googlePlaceId: nil, sourceUrl: nil)
        XCTAssertTrue(cafe.matches(cafeAscii))
        XCTAssertTrue(cafeDecomposed.matches(cafeAscii))
    }

    @MainActor
    func testOnePostCanRecommendDifferentVenuesAtTheSameCoordinate() {
        let first = makePlace(name: "Cafe", address: "Mall floor 1", googlePlaceId: nil, sourceUrl: "https://instagram.com/p/list")
        let second = makePlace(name: "Museum", address: "Mall floor 2", googlePlaceId: nil, sourceUrl: "https://instagram.com/p/list")
        XCTAssertFalse(first.matches(second))
        XCTAssertFalse(second.matches(first))
        XCTAssertEqual(Place.consolidated([first, second]).count, 2)
    }

    @MainActor
    func testDifferentProviderIDsKeepNearbyBranchesSeparate() {
        let first = makePlace(name: "Coffee", address: "Mall", googlePlaceId: "branch-1", sourceUrl: nil)
        let second = makePlace(name: "Coffee", address: "Mall", googlePlaceId: "branch-2", sourceUrl: nil)
        XCTAssertFalse(first.matches(second))
    }

    @MainActor
    func testRemoteDuplicatesMergeAllSourcesAndResolveOldRouteIDs() throws {
        var first = makePlace(name: "Coffee", address: "Taipei", googlePlaceId: "venue", sourceUrl: "https://instagram.com/p/first")
        first.createdAt = Date(timeIntervalSince1970: 1)
        first.note = "Try the latte"
        var second = makePlace(name: "咖啡", address: "台北", googlePlaceId: "venue", sourceUrl: "https://example.com/recommendation")
        second.createdAt = Date(timeIntervalSince1970: 2)
        second.note = "Quiet upstairs"
        let result = Place.consolidated([second, first])
        let merged = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(merged.id, first.id)
        XCTAssertEqual(merged.savedIDs, [first.id, second.id])
        XCTAssertTrue(merged.sourceEvidence.contains("Source URL: https://instagram.com/p/first"))
        XCTAssertTrue(merged.sourceEvidence.contains("Source URL: https://example.com/recommendation"))
        XCTAssertTrue(merged.sourceEvidence.contains("Try the latte"))
        XCTAssertTrue(merged.sourceEvidence.contains("Quiet upstairs"))
        XCTAssertEqual(result.indexedBySavedID[second.id]?.id, first.id)
        XCTAssertEqual(Place.consolidated(result), result)
        let map = MapViewModel(usesRemotePersistence: false)
        map.places = result
        XCTAssertEqual(map.placesForRoute(placeIDs: [second.id]).map(\.id), [first.id])
    }

    @MainActor
    func testSourceReplacementSupportsLegacySingleAndAllNewSuccessors() {
        var source = review(date: 1, located: false)
        let first = UUID(), second = UUID()
        source.supersededByCandidateID = first
        XCTAssertEqual(source.replacementCandidateIDs, [first])
        source.supersededByCandidateIDs = [first, second]
        XCTAssertEqual(source.replacementCandidateIDs, [first, second])
    }

    @MainActor
    func testRepeatedTerminalImportsNeverAnnounceNewClues() throws {
        let savedID = UUID(), rejectedID = UUID()
        let pending = review(date: 2, located: true)
        for id in [savedID, rejectedID] {
            XCTAssertThrowsError(try MapViewModel.reviewImportResultIDs([id], visibleCandidates: [])) { error in
                guard case ReviewCandidateError.sourceAlreadyReviewed = error else {
                    return XCTFail("Expected an already-reviewed acknowledgement")
                }
            }
        }
        XCTAssertEqual(try MapViewModel.reviewImportResultIDs([savedID, pending.id, rejectedID, pending.id], visibleCandidates: [pending]), [pending.id])
        XCTAssertEqual(try MapViewModel.reviewImportResultIDs([], visibleCandidates: [pending]), [])
    }

    @MainActor
    func testNewestReviewComesFirstEvenWhenItHasNoLocation() {
        let ready = review(date: 1, located: true)
        let clue = review(date: 2, located: false)
        XCTAssertEqual([ready, clue].sorted(by: PlaceReviewCandidate.newestFirst).map(\.id), [clue.id, ready.id])
        var tie = clue
        tie.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        XCTAssertEqual([clue, tie].sorted(by: PlaceReviewCandidate.newestFirst).first?.id, tie.id)
    }

    @MainActor
    func testConfirmingReviewPreservesOriginalCollectionDate() {
        let candidate = review(date: 100, located: true)
        let place = Place.from(candidate)
        XCTAssertEqual(place.createdAt, candidate.createdAt)
    }

    @MainActor
    func testRekeyToServerIDKeepsRecipientMemory() {
        var local = makePlace(name: "Cafe", address: "1 Test Way", googlePlaceId: "venue", sourceUrl: nil)
        let localID = local.id
        let serverID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        local.status = .visited
        local.note = "Ask for the window"
        local.category = .food
        let rekeyed = local.rekeyed(to: serverID)
        XCTAssertEqual(rekeyed.id, serverID)
        XCTAssertEqual(rekeyed.status, .visited)
        XCTAssertEqual(rekeyed.note, "Ask for the window")
        XCTAssertEqual(rekeyed.category, .food)
        XCTAssertTrue(rekeyed.savedIDs.contains(localID))
        XCTAssertEqual(local.rekeyed(to: localID).id, localID)
    }

    @MainActor
    func testSameVenueSupplementPreservesFirstCollectionDate() {
        var first = makePlace(name: "Cafe", address: "1 Test Way", googlePlaceId: "venue", sourceUrl: nil)
        first.createdAt = Date(timeIntervalSince1970: 1)
        var second = first
        second.createdAt = Date(timeIntervalSince1970: 2)
        XCTAssertEqual(second.mergingSources(from: first).createdAt, first.createdAt)
    }

    @MainActor
    func testSameIDRemoteLocalMergeKeepsLocalHighlightsAndEvidence() {
        var remote = makePlace(name: "Cafe", address: "1 Test Way", googlePlaceId: "venue", sourceUrl: nil)
        remote.note = "Must try the bun"
        remote.placeHighlights = nil
        remote.additionalSourceEvidence = nil
        remote.createdAt = Date(timeIntervalSince1970: 1)
        var local = remote
        local.placeHighlights = ["Window seats"]
        local.vibeTags = ["quiet"]
        local.accessNotes = ["Walk-up"]
        local.recommendedItems = [RecommendedItem(name: "Cortado", price: "$6")]
        local.additionalSourceEvidence = ["Original source note"]
        let merged = Place.consolidated([remote, local]).first
        XCTAssertEqual(merged?.note, "Must try the bun")
        XCTAssertEqual(merged?.placeHighlights, ["Window seats"])
        XCTAssertEqual(merged?.vibeTags, ["quiet"])
        XCTAssertEqual(merged?.accessNotes, ["Walk-up"])
        XCTAssertEqual(merged?.recommendedItems, [RecommendedItem(name: "Cortado", price: "$6")])
        XCTAssertTrue(merged?.sourceEvidence.contains("Original source note") == true)
    }

    @MainActor
    func testSameIDRemoteLocalMergeDoesNotRestoreClearedStructuredMemory() {
        var remote = makePlace(name: "Cafe", address: "1 Test Way", googlePlaceId: "venue", sourceUrl: nil)
        remote.note = "Must try the bun"
        remote.placeHighlights = []
        remote.vibeTags = []
        remote.accessNotes = []
        remote.recommendedItems = []
        remote.additionalSourceEvidence = []
        remote.createdAt = Date(timeIntervalSince1970: 1)
        var local = remote
        local.placeHighlights = ["Window seats"]
        local.vibeTags = ["quiet"]
        local.accessNotes = ["Walk-up"]
        local.recommendedItems = [RecommendedItem(name: "Cortado", price: "$6")]
        local.additionalSourceEvidence = ["Original source note"]
        let merged = Place.consolidated([remote, local]).first
        XCTAssertEqual(merged?.note, "Must try the bun")
        XCTAssertEqual(merged?.placeHighlights, [])
        XCTAssertEqual(merged?.vibeTags, [])
        XCTAssertEqual(merged?.accessNotes, [])
        XCTAssertEqual(merged?.recommendedItems, [])
        XCTAssertEqual(merged?.additionalSourceEvidence, [])
        XCTAssertFalse(merged?.sourceEvidence.contains("Original source note") == true)
    }

    @MainActor
    func testImportIdentityKeepsBranchesAndSourceOnlySeparate() {
        let existing = review(date: 1, located: true)
        var pending = PendingReviewCandidate(
            candidateName: "  CAFE  ", address: "1 Test Way", category: "cafe",
            latitude: existing.latitude, longitude: existing.longitude,
            sourceURL: "https://example.com/post", sourceText: nil,
            evidence: [], confidence: 1, missingInfo: [], savedAt: Date()
        )
        XCTAssertTrue(existing.matchesImport(pending))
        pending.latitude = 26
        XCTAssertFalse(existing.matchesImport(pending))
        pending.latitude = existing.latitude
        pending.candidateName = "Other Cafe"
        XCTAssertFalse(existing.matchesImport(pending))
        pending.isSourceOnly = true
        XCTAssertFalse(existing.matchesImport(pending))
    }

    @MainActor
    func testSourceIdentityRetainsContentQueriesAndRejectsCredentials() {
        XCTAssertEqual(SaveSourceIdentity.url("https://example.com/post?id=1&utm_source=ig"), SaveSourceIdentity.url("https://example.com/post?id=1"))
        XCTAssertNotEqual(SaveSourceIdentity.url("https://example.com/post?id=1"), SaveSourceIdentity.url("https://example.com/post?id=2"))
        XCTAssertNil(SaveSourceIdentity.url("https://user:secret@example.com/post"))
        XCTAssertNil(SaveSourceIdentity.url("not a link"))
    }

    @MainActor
    func testProviderMatchAndMapCandidateMatchSavedPlacesCanonically() {
        var huashan = makePlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "100台灣台北市中正區金山南路一段8號",
            latitude: 25.0441,
            longitude: 121.5317,
            googlePlaceId: "ChIJhuashan123",
            sourceUrl: nil
        )
        huashan.locationProvider = .googlePlaces
        huashan.providerPlaceId = "ChIJhuashan123"

        var appleSaved = makePlace(
            name: "Hidden Ramen",
            address: "Da'an, Taipei",
            latitude: 25.0330,
            longitude: 121.5500,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        appleSaved.locationProvider = .appleMaps
        appleSaved.providerPlaceId = "apple-poi-999"

        let savedPlaces = [huashan, appleSaved]

        // 1. Matches by Google Place ID even when display name varies
        let googleMatch = PlaceProviderMatch(
            provider: .googlePlaces,
            id: "ChIJhuashan123",
            name: "Yakiniku Huashan",
            address: "Zhongzheng, Taipei",
            latitude: 25.0442,
            longitude: 121.5318,
            rating: 4.8,
            reviewCount: 200,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertEqual(googleMatch.existingSavedPlace(in: savedPlaces)?.id, huashan.id)

        // 2. Matches by (locationProvider, providerPlaceId) for Apple Maps
        let appleMatch = PlaceProviderMatch(
            provider: .appleMaps,
            id: "apple-poi-999",
            name: "Hidden Ramen Taipei",
            address: "Da'an",
            latitude: 25.0331,
            longitude: 121.5501,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertEqual(appleMatch.existingSavedPlace(in: savedPlaces)?.id, appleSaved.id)

        // 3. Matches by normalized name + <120m coordinates without any provider ID
        let nameAndCoordMatch = PlaceProviderMatch(
            provider: .appleMaps,
            id: "apple-other-id",
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.0449, // ~89m north (< 120m)
            longitude: 121.5317,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertEqual(nameAndCoordMatch.existingSavedPlace(in: savedPlaces)?.id, huashan.id)

        // 4. Distinct branch of the same chain > 120m away must NOT match
        let hsinchuBranch = PlaceProviderMatch(
            provider: .googlePlaces,
            id: "ChIJhsinchu456",
            name: "山上走走-日式燒肉 - 新竹店",
            address: "新竹市東區中正路96巷24號",
            latitude: 24.8066,
            longitude: 120.9686,
            rating: 4.7,
            reviewCount: 150,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertNil(hsinchuBranch.existingSavedPlace(in: savedPlaces))
    }

    @MainActor
    func testMapCandidateSearchServiceDedupMatchesCanonicalPlaceRules() {
        let saved = makePlace(
            name: "八和和牛燒肉專門店",
            address: "台北市大安區安和路一段102巷4號",
            latitude: 25.0360,
            longitude: 121.5522,
            googlePlaceId: "ChIJbaheAnhe",
            sourceUrl: nil
        )

        // Same chain name at a different branch (> 120m away) must NOT be hidden as already saved
        let otherBranchSameName = SaveMapCandidate(
            id: "apple:dunbei",
            title: "八和和牛燒肉專門店",
            subtitle: "台北市松山區敦化北路100號",
            latitude: 25.0528,
            longitude: 121.5491,
            locationProvider: .appleMaps,
            providerPlaceId: "dunbei"
        )
        XCTAssertFalse(
            MapCandidateSearchService.isAlreadySaved(otherBranchSameName, in: [saved]),
            "Distinct chain branches with the same title must not be hidden"
        )

        // Different restaurant in the same building/mall (< 80m) must NOT be hidden
        let neighborVenue = SaveMapCandidate(
            id: "apple:neighbor",
            title: "隔壁咖啡廳",
            subtitle: "台北市大安區安和路一段102巷6號",
            latitude: 25.0361,
            longitude: 121.5523
        )
        XCTAssertFalse(
            MapCandidateSearchService.isAlreadySaved(neighborVenue, in: [saved]),
            "Unrelated nearby venue <80m away must not be treated as already saved"
        )

        // Same place ~95m away with fullwidth/spacing drift IS already saved
        let driftMatch = SaveMapCandidate(
            id: "apple:anhe-drift",
            title: "  八和和牛燒肉專門店 ",
            subtitle: "大安區",
            latitude: 25.0368, // ~89m north
            longitude: 121.5522
        )
        XCTAssertTrue(MapCandidateSearchService.isAlreadySaved(driftMatch, in: [saved]))

        // Same Google Place ID with English title IS already saved
        let googleIDMatch = SaveMapCandidate(
            id: "google_places:ChIJbaheAnhe",
            title: "Bahe Wagyu Yakiniku",
            subtitle: "Da'an, Taipei",
            latitude: 25.0360,
            longitude: 121.5522,
            sourcePlatform: .googleMaps,
            locationProvider: .googlePlaces,
            providerPlaceId: "ChIJbaheAnhe",
            googlePlaceId: "ChIJbaheAnhe"
        )
        XCTAssertTrue(MapCandidateSearchService.isAlreadySaved(googleIDMatch, in: [saved]))
    }

    @MainActor
    func testTaiwanISOAdministrativeAreaAndShareAreaLabelSkipPostcodes() {
        XCTAssertEqual(
            MapCandidateSearchService.normalizedTaiwanAdministrativeArea("TPE", isoCountryCode: "TW", country: "台灣"),
            "台北市"
        )
        XCTAssertEqual(
            MapCandidateSearchService.normalizedTaiwanAdministrativeArea("NWT", isoCountryCode: "TW", country: "Taiwan"),
            "新北市"
        )
        XCTAssertEqual(
            MapCandidateSearchService.normalizedTaiwanAdministrativeArea("CA", isoCountryCode: "US", country: "United States"),
            "CA"
        )

        // All 22 Taiwan ISO 3166-2:TW codes normalize to Traditional Chinese city/county names for TW only
        let allTaiwanISO: [(String, String)] = [
            ("TPE", "台北市"), ("NWT", "新北市"), ("TAO", "桃園市"), ("TXG", "台中市"),
            ("TNN", "台南市"), ("KHH", "高雄市"), ("KEE", "基隆市"), ("HSZ", "新竹市"),
            ("CYI", "嘉義市"), ("HSQ", "新竹縣"), ("MIA", "苗栗縣"), ("CHA", "彰化縣"),
            ("NAN", "南投縣"), ("YUN", "雲林縣"), ("CYQ", "嘉義縣"), ("PIF", "屏東縣"),
            ("ILA", "宜蘭縣"), ("HUA", "花蓮縣"), ("TTT", "台東縣"), ("PEN", "澎湖縣"),
            ("KIN", "金門縣"), ("LIE", "連江縣"),
        ]
        for (iso, expected) in allTaiwanISO {
            XCTAssertEqual(
                MapCandidateSearchService.normalizedTaiwanAdministrativeArea(iso, isoCountryCode: "TW", country: "台灣"),
                expected,
                "Expected \(iso) to normalize to \(expected)"
            )
            XCTAssertEqual(
                MapCandidateSearchService.normalizedTaiwanAdministrativeArea(iso, isoCountryCode: "US", country: "United States"),
                iso,
                "Non-Taiwan country must not rewrite \(iso)"
            )
        }

        let candidateWithPostcode = SaveMapCandidate(
            title: "八和和牛燒肉專門店",
            subtitle: "4號 安和路一段102巷, 敦安里, 大安區, TPE, 106064, 台灣",
            latitude: 25.0360,
            longitude: 121.5522
        )
        XCTAssertNotEqual(candidateWithPostcode.shareAreaLabel, "106064")
        XCTAssertFalse(candidateWithPostcode.shareAreaLabel.allSatisfy(\.isNumber))

        // Parameterized postcode matrix: 3..6 digit, hyphenated, and fullwidth postcodes never leak
        let postcodeAddresses: [(String, String)] = [
            ("4號 安和路一段102巷, 大安區, 106, 台灣", "106"),
            ("4號 安和路一段102巷, 大安區, 106064, 台灣", "106064"),
            ("4號 安和路一段102巷, 大安區, １０６０６４, 台灣", "１０６０６４"),
            ("123 Main St, New York, 10001, USA", "10001"),
            ("123 Main St, New York, 10001-1234, USA", "10001-1234"),
            ("1-1-1 Marunouchi, Chiyoda, 100-0005, Japan", "100-0005"),
            ("1-1-1 Marunouchi, Chiyoda, １００－０００５, Japan", "１００－０００５"),
            ("106064", "106064"),
        ]
        for (address, forbiddenPostcode) in postcodeAddresses {
            let candidate = SaveMapCandidate(title: "Test", subtitle: address, latitude: 25.03, longitude: 121.55)
            XCTAssertNotEqual(candidate.shareAreaLabel, forbiddenPostcode, "Postcode leaked for: \(address)")
        }
    }

    @MainActor
    func testSyntheticAppleMapsIDCoordinateJitterStillMatchesSavedPlace() {
        // Counterexample: AppleMapsPlaceSearchService synthesizes IDs as "apple-<name>-<lat>-<lng>".
        // Slight coordinate jitter between searches must not defeat canonical name+distance dedup.
        var saved = makePlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.044100,
            longitude: 121.531700,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        saved.locationProvider = .appleMaps
        saved.providerPlaceId = PlaceProviderMatch.canonicalProviderPlaceId(
            for: .appleMaps,
            rawID: "apple-山上走走-日式燒肉 - 台北華山店-25.044100-121.531700"
        )
        XCTAssertNil(saved.providerPlaceId)

        let jitteredMatch = PlaceProviderMatch(
            provider: .appleMaps,
            id: "apple-山上走走-日式燒肉 - 台北華山店-25.044105-121.531705",
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.044105,
            longitude: 121.531705,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertEqual(jitteredMatch.existingSavedPlace(in: [saved])?.id, saved.id)

        // Boundary distance check: ~105m matches (<120m), ~145m does not (>=120m)
        let inside120m = PlaceProviderMatch(
            provider: .appleMaps,
            id: "apple-near",
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.04505, // ~105m north
            longitude: 121.531700,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertEqual(inside120m.existingSavedPlace(in: [saved])?.id, saved.id)

        let outside120m = PlaceProviderMatch(
            provider: .appleMaps,
            id: "apple-far",
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.04540, // ~145m north
            longitude: 121.531700,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["restaurant"],
            coordinateSystem: .wgs84,
            mapURL: nil
        )
        XCTAssertNil(outside120m.existingSavedPlace(in: [saved]))

        // Synthetic Apple Maps coordinate ID boundary matrix:
        // Positive, Western/Southern negative coords, and hyphenated venue names ("Circum-")
        // MUST be recognized as synthetic; real numeric/dashed provider IDs MUST be preserved.
        let syntheticIDs = [
            "apple-山上走走-25.044100-121.531700",
            "apple-blue bottle-37.7749--122.4194",
            "apple-bills--33.8688-151.2093",
            "apple-cafe--34.6037--58.3816",
            "apple-circum--25.0441-121.5317",
        ]
        for rawID in syntheticIDs {
            XCTAssertTrue(
                PlaceProviderMatch.isSyntheticAppleCoordinateID(rawID),
                "Expected synthetic coordinate ID to be stripped: \(rawID)"
            )
            XCTAssertNil(PlaceProviderMatch.canonicalProviderPlaceId(for: .appleMaps, rawID: rawID))
        }
        let realProviderIDs = [
            "apple-poi-12-34",
            "apple-poi-999",
            "apple-store-2024-01",
            "apple--33.8688-151.2093",
        ]
        for rawID in realProviderIDs {
            XCTAssertFalse(
                PlaceProviderMatch.isSyntheticAppleCoordinateID(rawID),
                "Real provider ID must not be falsely stripped: \(rawID)"
            )
            XCTAssertEqual(PlaceProviderMatch.canonicalProviderPlaceId(for: .appleMaps, rawID: rawID), rawID)
        }

        // Cross-coordinate-system dedup: GCJ-02 saved place vs GCJ-02 Amap match converted to WGS-84
        var gcjSaved = makePlace(
            name: "外灘咖啡",
            address: "上海市黃浦區中山東一路",
            latitude: 31.2304,
            longitude: 121.4737,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        gcjSaved.coordinateSystem = .gcj02
        gcjSaved.locationProvider = .amap
        let gcjMatch = PlaceProviderMatch(
            provider: .amap,
            id: "B00155A1",
            name: "外灘咖啡",
            address: "上海市黃浦區中山東一路",
            latitude: 31.2304,
            longitude: 121.4737,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: ["cafe"],
            coordinateSystem: .gcj02,
            mapURL: nil
        )
        XCTAssertEqual(gcjMatch.existingSavedPlace(in: [gcjSaved])?.id, gcjSaved.id)
    }

    @MainActor
    func testSavedPlaceLookupIndexMatchesLinearScanAndScales() {
        // 1. Exact equivalence across diverse boundary cases (order, IDs, conflicts, diacritics, branches)
        var corpus: [Place] = []
        var googlePlace = makePlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.0441,
            longitude: 121.5317,
            googlePlaceId: "ChIJhuashan123",
            sourceUrl: nil
        )
        googlePlace.locationProvider = .googlePlaces
        googlePlace.providerPlaceId = "ChIJhuashan123"
        corpus.append(googlePlace)

        var amapPlace = makePlace(
            name: "Hidden Cafe",
            address: "Shanghai",
            latitude: 31.2304,
            longitude: 121.4737,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        amapPlace.locationProvider = .amap
        amapPlace.providerPlaceId = "B00155"
        corpus.append(amapPlace)

        let accented = makePlace(
            name: "Café São",
            address: "1 Main St",
            latitude: 35.6500,
            longitude: 139.7000,
            googlePlaceId: nil,
            sourceUrl: nil
        )
        corpus.append(accented)

        let probes: [SaveMapCandidate] = [
            // Google ID match with different localized title
            SaveMapCandidate(title: "Yakiniku", subtitle: "Taipei", latitude: 25.0441, longitude: 121.5317,
                             locationProvider: .googlePlaces, providerPlaceId: "ChIJhuashan123", googlePlaceId: "ChIJhuashan123"),
            // Same provider + conflicting ID at same spot -> must NOT match
            SaveMapCandidate(title: "Hidden Cafe", subtitle: "Shanghai", latitude: 31.2304, longitude: 121.4737,
                             locationProvider: .amap, providerPlaceId: "B99999"),
            // Diacritic folded match <120m
            SaveMapCandidate(title: "Cafe Sao", subtitle: "1 Main St", latitude: 35.6505, longitude: 139.7000),
            // Same name >120m away (different branch) -> must NOT match
            SaveMapCandidate(title: "Café São", subtitle: "Other Branch", latitude: 35.6600, longitude: 139.7000),
            // Empty title -> must NOT match
            SaveMapCandidate(title: "   ", subtitle: "Nowhere", latitude: 25.0441, longitude: 121.5317),
        ]

        let index = SavedPlaceLookupIndex(places: corpus)
        for candidate in probes {
            let probe = candidate.asMatchingPlace()
            let linear = corpus.first { $0.matches(probe) }
            let indexed = index.firstMatch(for: probe)
            XCTAssertEqual(indexed?.id, linear?.id, "Index must match linear Place.matches for \(candidate.title)")
        }

        // Same-UUID probe with renamed title and no provider IDs must also match linear Place.matches
        let sameIDRenamedProbe = Place(
            id: accented.id,
            name: "Completely Different Name",
            address: "Unrelated Address",
            latitude: 0,
            longitude: 0,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .other,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
        XCTAssertEqual(index.firstMatch(for: sameIDRenamedProbe)?.id, accented.id)
        XCTAssertEqual(corpus.first { $0.matches(sameIDRenamedProbe) }?.id, accented.id)

        // Verify MapViewModel.savedPlaceLookupIndex invalidates cleanly when places mutates
        let mapVM = MapViewModel(usesRemotePersistence: false)
        mapVM.places = [googlePlace]
        XCTAssertEqual(mapVM.existingSavedPlace(matching: probes[0])?.id, googlePlace.id)
        XCTAssertNil(mapVM.existingSavedPlace(matching: probes[2]))
        mapVM.places.append(accented)
        XCTAssertEqual(mapVM.existingSavedPlace(matching: probes[2])?.id, accented.id)
        mapVM.places.removeAll()
        XCTAssertNil(mapVM.existingSavedPlace(matching: probes[0]))

        // 2. Large-library benchmark sanity: 1,500 saved places x 60 candidates
        var largeCorpus: [Place] = []
        largeCorpus.reserveCapacity(1_500)
        for i in 0..<1_500 {
            largeCorpus.append(makePlace(
                name: "Saved Venue \(i)",
                address: "\(i) Example Rd",
                latitude: 25.0 + Double(i) * 0.001,
                longitude: 121.5 + Double(i % 50) * 0.001,
                googlePlaceId: "ChIJvenue\(i)",
                sourceUrl: nil
            ))
        }
        var candidates: [SaveMapCandidate] = []
        candidates.reserveCapacity(60)
        for i in 0..<60 {
            let isSaved = (i % 3 == 0)
            let target = i * 20
            let title = isSaved ? "Saved Venue \(target)" : "Fresh Spot \(i)"
            let placeID = isSaved ? "ChIJvenue\(target)" : "ChIJfresh\(i)"
            let lat = 25.0 + Double(target) * 0.001
            let lng = 121.5 + Double(target % 50) * 0.001
            candidates.append(SaveMapCandidate(
                id: "cand-\(i)",
                title: title,
                subtitle: "Taipei",
                latitude: lat,
                longitude: lng,
                locationProvider: .googlePlaces,
                providerPlaceId: placeID,
                googlePlaceId: placeID
            ))
        }

        let linearStart = CFAbsoluteTimeGetCurrent()
        let linearMatches = candidates.map { candidate -> UUID? in
            let probe = candidate.asMatchingPlace()
            return largeCorpus.first { $0.matches(probe) }?.id
        }
        let linearMs = (CFAbsoluteTimeGetCurrent() - linearStart) * 1_000

        let indexedStart = CFAbsoluteTimeGetCurrent()
        let largeIndex = SavedPlaceLookupIndex(places: largeCorpus)
        let indexedMatches = candidates.map { largeIndex.firstMatch(for: $0.asMatchingPlace())?.id }
        let coldIndexedMs = (CFAbsoluteTimeGetCurrent() - indexedStart) * 1_000

        let warmStart = CFAbsoluteTimeGetCurrent()
        let warmMatches = candidates.map { largeIndex.firstMatch(for: $0.asMatchingPlace())?.id }
        let warmIndexedMs = (CFAbsoluteTimeGetCurrent() - warmStart) * 1_000

        XCTAssertEqual(indexedMatches, linearMatches)
        XCTAssertEqual(warmMatches, linearMatches)
        print(
            "SavedPlaceLookupIndex benchmark (1500 saved x 60 candidates): "
            + "linear=\(String(format: "%.2f", linearMs))ms "
            + "coldIndex=\(String(format: "%.2f", coldIndexedMs))ms (\(String(format: "%.1f", linearMs / max(coldIndexedMs, 0.01)))x) "
            + "cachedIndex=\(String(format: "%.2f", warmIndexedMs))ms (\(String(format: "%.1f", linearMs / max(warmIndexedMs, 0.01)))x)"
        )
    }

    @MainActor
    func testReviewCandidateAndDraftErrorsAreLocalizedWithoutMapStampJargon() {
        let allErrors: [ReviewCandidateError] = [
            .needsReliableCoordinates,
            .alreadySavedMapStamp("山上走走-日式燒肉 - 台北華山店"),
            .sourceStillUnresolved,
            .sourceAlreadyReviewed,
            .noActiveCorrectionSession,
            .correctionInFlight,
            .correctionLockedToPreviousStamp,
            .signInRequired,
            .sessionChangedAfterCommit,
            .exactSearchPartiallyCommitted("network timeout"),
        ]

        for error in allErrors {
            for language in AppLanguage.allCases {
                let text = error.localizedMessage(language: language)
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(
                    text.contains("Map Stamp"),
                    "User-facing error must not leak internal 'Map Stamp' jargon: \(text)"
                )
            }
        }

        XCTAssertFalse(
            (ReviewCandidateError.alreadySavedMapStamp("山上走走").errorDescription ?? "").contains("Map Stamp")
        )
        XCTAssertEqual(
            ReviewCandidateError.alreadySavedMapStamp("山上走走-日式燒肉 - 台北華山店")
                .localizedMessage(language: .traditionalChinese),
            "「山上走走-日式燒肉 - 台北華山店」已在你的收藏中。"
        )
        XCTAssertEqual(
            ReviewCandidateError.localizedCorrectionMessage(
                from: "山上走走-日式燒肉 - 台北華山店 is already saved as a Map Stamp.",
                language: .traditionalChinese
            ),
            "「山上走走-日式燒肉 - 台北華山店」已在你的收藏中。"
        )
        XCTAssertEqual(
            ReviewCandidateError.localizedCorrectionMessage(
                from: ReviewCandidateError.correctionInFlight.errorDescription ?? "",
                language: .traditionalChinese
            ),
            ReviewCandidateError.correctionInFlight.localizedMessage(language: .traditionalChinese)
        )

        for draftError in [SavePlaceDraftError.notSaveableMapCandidate, .missingCoordinates] {
            for language in AppLanguage.allCases {
                let text = draftError.message(language: language)
                XCTAssertFalse(text.isEmpty)
                XCTAssertFalse(text.contains("map memory"))
            }
        }
    }

    @MainActor
    func testOpenExistingPlaceRetiresInlineReviewCandidateWithoutError() async {
        let map = MapViewModel(usesRemotePersistence: false)
        let saved = makePlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.0441,
            longitude: 121.5317,
            googlePlaceId: "ChIJhuashan123",
            sourceUrl: nil
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: UUID(),
            name: "山上走走",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: ["Source text: 山上走走"],
            confidence: nil,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        map.places = [saved]
        map.reviewCandidates = [clue]

        let resolved = await map.openExistingPlace(saved, retiringReviewCandidate: clue)
        XCTAssertEqual(resolved?.id, saved.id)
        XCTAssertNil(map.correctionDrawerError)
        XCTAssertFalse(map.reviewCandidates.contains(where: { $0.id == clue.id }))
        XCTAssertEqual(map.places.count, 1)
    }

    @MainActor
    func testOpenExistingPlacePreservesFailureStateWhenClueRetirementFails() async {
        // Remote persistence with no signed-in owner forces `chooseSavedStampFromExactSearch`
        // to fail without a rollback lock (pre-commit failure path).
        let map = MapViewModel(usesRemotePersistence: true)
        let saved = makePlace(
            name: "山上走走-日式燒肉 - 台北華山店",
            address: "台北市中正區金山南路一段8號",
            latitude: 25.0441,
            longitude: 121.5317,
            googlePlaceId: "ChIJhuashan123",
            sourceUrl: nil
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: UUID(),
            name: "山上走走",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: ["Source text: 山上走走"],
            confidence: nil,
            missingInfo: [],
            status: "review",
            createdAt: Date()
        )
        map.places = [saved]
        map.reviewCandidates = [clue]

        let resolved = await map.openExistingPlace(saved, retiringReviewCandidate: clue)
        XCTAssertNil(resolved, "Failed clue retirement must return nil instead of opening as if it succeeded")
        XCTAssertNotNil(map.correctionDrawerError, "Failure message must be preserved for the user")
        XCTAssertEqual(map.activeExactSearchClueID, clue.id, "Restored correction session must be preserved")
        XCTAssertTrue(map.reviewCandidates.contains(where: { $0.id == clue.id }), "Unretired clue must remain in reviewCandidates")
        XCTAssertNil(map.selectedPlace, "Failed openExistingPlace must not focus the saved place")
    }

    @MainActor
    func testSearchAndDuplicateUIContracts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let searchSource = try String(
            contentsOf: root.appendingPathComponent("SAV-E/Views/Drawer/SaveMapSearchContent.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(searchSource.contains("map.search.clear"))
        XCTAssertTrue(searchSource.contains("map.search.close"))
        XCTAssertTrue(searchSource.contains("map.search.clearAndRetype"))
        XCTAssertTrue(searchSource.contains("clearMapSearchResults(preservesExactSearchClue: preservesExactSearchClue)"))
        XCTAssertTrue(searchSource.contains("mapViewModel.savedPlaceLookupIndex"))
        XCTAssertTrue(searchSource.contains("searchRequestID = UUID()"))

        let drawerSource = try String(
            contentsOf: root.appendingPathComponent("SAV-E/Views/Drawer/AIDrawerView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(drawerSource.contains("capture.inlineMatch.saved."))
        XCTAssertTrue(drawerSource.contains("capture.inlineMatch.save."))
        XCTAssertTrue(drawerSource.contains("authorizedUserCoordinateWithoutPrompt"))
        XCTAssertTrue(drawerSource.contains("inlineMatches.prefix(6)"))
        XCTAssertTrue(drawerSource.contains("drawer.unsaved.alreadySavedAction"))

        let contentSource = try String(
            contentsOf: root.appendingPathComponent("SAV-E/App/ContentView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(contentSource.contains(".presentationDetents([.height(430), .large])"))
        XCTAssertTrue(contentSource.contains("已在收藏中"))
        XCTAssertTrue(contentSource.contains("localizedCorrectionMessage"))
        XCTAssertTrue(contentSource.contains("presentFullScreenActionError"))
    }

    @MainActor
    func testMapSearchQueryPolicyHandlesWhitespaceNewlinesUnicodeAndTransitions() {
        // Counterexample Bug A: whitespace/newline-padded initial queries must normalize at init
        // so "Map results · Not saved" stays visible instead of hiding behind submittedQuery != trimmedQuery.
        let paddedCases: [(raw: String, expected: String)] = [
            ("  Conde Bar\n", "Conde Bar"),
            ("\t\n  Conde Bar \r\n\t", "Conde Bar"),
            ("   山上走走 🥩 台北\n ", "山上走走 🥩 台北"),
            ("Café São 🍣\t", "Café São 🍣"),
        ]
        for (raw, expected) in paddedCases {
            let state = SaveMapSearchQueryPolicy.State(initialQuery: raw)
            XCTAssertEqual(state.query, expected, "Initial query must trim: \(raw.debugDescription)")
            XCTAssertEqual(state.submittedQuery, expected, "Initial submittedQuery must trim: \(raw.debugDescription)")
            XCTAssertEqual(state.trimmedQuery, expected)
            XCTAssertTrue(state.canSubmit)
            XCTAssertTrue(
                state.shouldShowMapResults,
                "Normalized non-empty initial query must show map results immediately: \(raw.debugDescription)"
            )
            XCTAssertTrue(
                SaveMapSearchQueryPolicy.shouldShowMapResults(query: raw, submittedQuery: raw),
                "Raw equivalent padded query/submittedQuery must still show map results"
            )
            XCTAssertEqual(
                SaveMapSearchQueryPolicy.normalizedQuery(SaveMapSearchQueryPolicy.normalizedQuery(raw)),
                expected,
                "Normalization must be idempotent"
            )
        }

        // Whitespace-only and empty initial queries must NEVER trigger or show map results.
        for blank in ["", " ", "   \t\n\r  ", "\n\n\t"] {
            let state = SaveMapSearchQueryPolicy.State(initialQuery: blank)
            XCTAssertEqual(state.query, "")
            XCTAssertEqual(state.submittedQuery, "")
            XCTAssertFalse(state.canSubmit)
            XCTAssertFalse(state.shouldShowMapResults)
            XCTAssertFalse(SaveMapSearchQueryPolicy.shouldShowMapResults(query: blank, submittedQuery: blank))
            XCTAssertFalse(SaveMapSearchQueryPolicy.shouldShowMapResults(query: "Conde Bar", submittedQuery: blank))
        }

        // Clear-then-retype and re-submit lifecycle.
        var state = SaveMapSearchQueryPolicy.State(initialQuery: "  Conde Bar\n")
        XCTAssertTrue(state.shouldShowMapResults)

        // Trailing space while focused does not flicker results away; editing text hides stale results.
        state.query = "Conde Bar  "
        XCTAssertTrue(state.shouldShowMapResults)
        state.query = "Conde"
        XCTAssertFalse(state.shouldShowMapResults, "Editing query away from submittedQuery must hide stale map results")

        // Clear resets both query and submittedQuery.
        state.clear()
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(state.submittedQuery, "")
        XCTAssertFalse(state.canSubmit)
        XCTAssertFalse(state.shouldShowMapResults)

        // Submitting whitespace-only after clear is rejected cleanly.
        state.query = " \t\n "
        XCTAssertNil(state.submit())
        XCTAssertEqual(state.submittedQuery, "")
        XCTAssertFalse(state.shouldShowMapResults)

        // Retyping CJK + emoji and submitting normalizes and reveals map results.
        state.query = "  八和和牛 🐮 台北\n"
        XCTAssertTrue(state.canSubmit)
        XCTAssertFalse(state.shouldShowMapResults)
        XCTAssertEqual(state.submit(), "八和和牛 🐮 台北")
        XCTAssertEqual(state.submittedQuery, "八和和牛 🐮 台北")
        XCTAssertTrue(state.shouldShowMapResults)

        // Re-submitting an edited query updates submittedQuery and keeps results visible.
        state.query = "  Onibus Coffee  "
        XCTAssertFalse(state.shouldShowMapResults)
        XCTAssertEqual(state.submit(), "Onibus Coffee")
        XCTAssertTrue(state.shouldShowMapResults)
    }

    @MainActor
    func testSaveDoodleMapPeekOpenRejectsStaleRequestAndMismatchedClueID() async {
        let map = MapViewModel(usesRemotePersistence: false)
        let saved = makePlace(
            name: "Conde Bar",
            address: "Da'an, Taipei",
            latitude: 25.0330,
            longitude: 121.5500,
            googlePlaceId: "ChIJconde123",
            sourceUrl: nil
        )
        let clueA = review(date: 10, located: false)
        let clueB = review(date: 20, located: false)
        map.places = [saved]
        map.reviewCandidates = [clueA, clueB]

        // 1. Stale request is rejected immediately without restoring or mutating clues.
        var restoreCount = 0
        let staleOutcome = await SaveDoodleMapPeekOpen.perform(
            place: saved,
            mapViewModel: map,
            isExactSearchSessionActive: true,
            exactSearchClueID: clueA.id,
            restoreResolution: { restoreCount += 1 },
            isCurrentRequest: { false }
        )
        XCTAssertEqual(staleOutcome, .stayOnSearch)
        XCTAssertEqual(restoreCount, 0, "Stale request must bail before restoreResolution")
        XCTAssertEqual(map.reviewCandidates.count, 2)

        // 2. Non-exact-search session opens the saved stamp directly.
        let directOutcome = await SaveDoodleMapPeekOpen.perform(
            place: saved,
            mapViewModel: map,
            isExactSearchSessionActive: false,
            exactSearchClueID: nil,
            restoreResolution: {},
            isCurrentRequest: { true }
        )
        XCTAssertEqual(directOutcome, .openStamp(saved.id))
        XCTAssertEqual(map.reviewCandidates.count, 2)

        // 3. Mismatched exactSearchClueID vs activeExactSearchClueID stays on search without retiring either clue.
        map.beginExactSearchResolution(for: clueA)
        let mismatchedOutcome = await SaveDoodleMapPeekOpen.perform(
            place: saved,
            mapViewModel: map,
            isExactSearchSessionActive: true,
            exactSearchClueID: clueB.id,
            restoreResolution: {},
            isCurrentRequest: { true }
        )
        XCTAssertEqual(mismatchedOutcome, .stayOnSearch)
        XCTAssertEqual(map.activeExactSearchClueID, clueA.id)
        XCTAssertTrue(map.reviewCandidates.contains(where: { $0.id == clueA.id }))
        XCTAssertTrue(map.reviewCandidates.contains(where: { $0.id == clueB.id }))

        // 4. Matching active clue resolves cleanly and retires only clueA.
        let resolvedOutcome = await SaveDoodleMapPeekOpen.perform(
            place: saved,
            mapViewModel: map,
            isExactSearchSessionActive: true,
            exactSearchClueID: clueA.id,
            restoreResolution: {},
            isCurrentRequest: { true }
        )
        XCTAssertEqual(resolvedOutcome, .resolvedStamp(saved.id))
        XCTAssertFalse(map.reviewCandidates.contains(where: { $0.id == clueA.id }))
        XCTAssertTrue(map.reviewCandidates.contains(where: { $0.id == clueB.id }))
    }

    @MainActor
    private func review(date: Double, located: Bool) -> PlaceReviewCandidate {
        PlaceReviewCandidate(id: UUID(), captureId: UUID(), name: "Cafe", address: located ? "1 Test Way" : "",
            city: nil, latitude: located ? 25.03 : nil, longitude: located ? 121.55 : nil,
            evidence: [], confidence: nil, missingInfo: [], status: located ? "review" : "source_only",
            createdAt: Date(timeIntervalSince1970: date))
    }

    // MARK: - Helper

    @MainActor
    private func makePlace(
        name: String,
        address: String,
        latitude: Double = 25.0330,
        longitude: Double = 121.5654,
        googlePlaceId: String?,
        sourceUrl: String?
    ) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: googlePlaceId,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: sourceUrl,
            sourcePlatform: .other,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
    }
}
