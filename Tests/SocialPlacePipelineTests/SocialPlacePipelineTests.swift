import XCTest
import CoreLocation
import ZIPFoundation
@testable import SAVE

private final class StubPublicSourceSearchService: PublicSourceSearchServiceProtocol {
    var queries: [String] = []

    func search(query: String) async throws -> [PublicSourceSearchResult] {
        queries.append(query)
        if query.contains("DW2ZpyADbZ6") || query.contains("favorite restaurants in LA") {
            return [
                PublicSourceSearchResult(
                    title: "Talia's favorite restaurants in LA - Instagram mirror",
                    url: "https://example.com/ig/DW2ZpyADbZ6",
                    snippet: "Talia says one of my absolutely favorite restaurants in LA is Quarter Sheets Pizza Club. Save this for a slow dinner night."
                )
            ]
        }
        if query.contains("DVqC21VkxPv") || query.contains("關西壽喜燒") {
            return [
                PublicSourceSearchResult(
                    title: "士林日本人老闆開業8年的關西壽喜燒 - Instagram mirror",
                    url: "https://example.com/ig/DVqC21VkxPv",
                    snippet: "俊²分享士林日本人老闆開業8年的關西壽喜燒。店名：牛喜壽喜燒，地址：台北市士林區忠誠路二段200號3樓。"
                )
            ]
        }
        if query.contains("賀鴨郎") || query.contains("houyacantoneserestaurant") {
            return [
                PublicSourceSearchResult(
                    title: "賀鴨郎｜粵菜烤鴨中餐廳-承億酒店",
                    url: "https://www.taiurbanresort.com.tw/restaurant-detail/HOU_YA/",
                    snippet: "賀鴨郎 粵菜烤鴨中餐廳｜B1。餐廳地點 高雄市前鎮區林森四路189號B1。電話訂位 07-3333999。"
                )
            ]
        }
        if query.contains("推薦４間冰店") || query.contains("清水茶香") {
            return [
                PublicSourceSearchResult(
                    title: "清水茶香｜台北冰店推薦",
                    url: "https://example.com/taipei-shaved-ice/qingshui",
                    snippet: "清水茶香 台北冰店，地址 台北市大安區復興南路一段100號。推薦黑糖剉冰與手搖茶。"
                )
            ]
        }
        if query.contains("DZw2oh1AYZy") {
            return [
                PublicSourceSearchResult(
                    title: "最近冰品店都陸續推出 真的愛慘 🍑 - Instagram mirror",
                    url: "https://example.com/ig/DZw2oh1AYZy",
                    snippet: "最近冰品店都陸續推出 真的愛慘 🍑。地址：台北市大安區麗水街7巷11號。"
                )
            ]
        }
        return []
    }
}

private final class StubGooglePlacesService: GooglePlacesServiceProtocol {
    var queries: [String] = []

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        queries.append(query)
        if query.contains("Quarter Sheets Pizza Club") {
            return [
                GooglePlaceMatch(
                    id: "quarter-sheets-pizza-club",
                    name: "Quarter Sheets Pizza Club",
                    address: "1305 Portia St, Los Angeles, CA 90026",
                    latitude: 34.0779,
                    longitude: -118.2543,
                    rating: 4.6,
                    priceLevel: 2
                )
            ]
        }
        if query.contains("Known Cafe") {
            return [
                GooglePlaceMatch(
                    id: "wrong-first",
                    name: "Wrong Tea House",
                    address: "999 Wrong Road",
                    latitude: 25.0,
                    longitude: 121.0,
                    rating: 4.8,
                    priceLevel: 2
                ),
                GooglePlaceMatch(
                    id: "known-cafe",
                    name: "Known Cafe",
                    address: "123 Known Street",
                    latitude: 24.2,
                    longitude: 120.7,
                    rating: 4.6,
                    priceLevel: 2
                )
            ]
        }
        if query.contains("新咖啡實驗室") {
            return [
                GooglePlaceMatch(
                    id: "new-cafe-lab",
                    name: "新咖啡實驗室",
                    address: "台北市大安區咖啡路1號",
                    latitude: 25.033,
                    longitude: 121.565,
                    rating: 4.7,
                    priceLevel: 2
                )
            ]
        }
        if query.localizedCaseInsensitiveContains("5712 Via Montellano") || query.localizedCaseInsensitiveContains("Wild Wonders") {
            return [
                GooglePlaceMatch(
                    id: "wild-wonders",
                    name: "Wild Wonders",
                    address: "5712 Via Montellano, Bonsall, CA 92003",
                    latitude: 33.2927,
                    longitude: -117.2089,
                    rating: 4.9,
                    priceLevel: nil
                )
            ]
        }
        if query.contains("牛喜壽喜燒") {
            return [
                GooglePlaceMatch(
                    id: "niu-xi-sukiyaki",
                    name: "牛喜壽喜燒",
                    address: "台北市士林區忠誠路二段200號3樓",
                    latitude: 25.1164,
                    longitude: 121.5319,
                    rating: 4.5,
                    priceLevel: 2
                )
            ]
        }
        if query.localizedCaseInsensitiveContains("A Cheng Goose") {
            return [
                GooglePlaceMatch(
                    id: "a-cheng-goose",
                    name: "A Cheng Goose",
                    address: "No. 105, Jilin Rd, Zhongshan District, Taipei City",
                    latitude: 25.0562,
                    longitude: 121.5301,
                    rating: 4.3,
                    priceLevel: 2
                )
            ]
        }
        if query.contains("清水茶香") {
            return [
                GooglePlaceMatch(
                    id: "qingshui-tea-taipei",
                    name: "清水茶香 台北復興店",
                    address: "台北市大安區復興南路一段100號",
                    latitude: 25.043,
                    longitude: 121.544,
                    rating: 4.4,
                    priceLevel: 1
                )
            ]
        }
        return []
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        throw GooglePlacesError.noResults
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        nil
    }
}

private final class EmptyGooglePlacesService: GooglePlacesServiceProtocol {
    var queries: [String] = []

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        queries.append(query)
        return []
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        throw GooglePlacesError.noResults
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        nil
    }
}

private final class StubPlaceResolverService: PlaceResolverServiceProtocol {
    var queries: [String] = []

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
        queries.append(query)
        if query.contains("蟹尊苑") {
            return [
                PlaceProviderMatch(
                    provider: .appleMaps,
                    id: "apple-xiezunyuan",
                    name: "蟹尊苑",
                    address: "上海市黄浦区广东路59号",
                    latitude: 31.2389,
                    longitude: 121.4962,
                    rating: 4.7,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["餐饮服务"],
                    coordinateSystem: .wgs84
                )
            ]
        }
        if query.contains("奢海陌野民宿") {
            return [
                PlaceProviderMatch(
                    provider: .appleMaps,
                    id: "apple-shehai-moye",
                    name: "奢海陌野民宿",
                    address: "青岛市崂山区雕龙嘴村",
                    latitude: 36.1689,
                    longitude: 120.6651,
                    rating: 4.8,
                    reviewCount: 42,
                    priceLevel: nil,
                    types: ["住宿服务"],
                    coordinateSystem: .wgs84
                )
            ]
        }
        return []
    }
}

final class SocialPlacePipelineTests: XCTestCase {
    private struct TikTokSourceFixture: Decodable {
        struct Expected: Decodable {
            var sourceIntent: SocialPlaceSourceIntent
            var region: String
            var topic: String
            var placesFound: Int
            var needsRecovery: Bool
            var resolverDecision: SocialPlaceResolverDecisionKind
        }

        var input: TikTokSourceAdapterInput
        var expected: Expected
    }

    private func publicGoogleListPayload(count: Int, reportedCount: Int? = nil) throws -> Data {
        let null = NSNull()
        var rows: [Any] = []
        rows.reserveCapacity(count)
        for index in 0..<count {
            let latitude = 25.0 + Double(index) / 1_000
            let longitude = 121.0 + Double(index) / 1_000
            let coordinates: [Any] = [null, null, latitude, longitude]
            let provider: [Any] = ["provider", "\(index)"]
            let address = "\(index + 1) Test Street"
            let place: [Any] = [null, null, "", null, address, coordinates, provider]
            let row: [Any] = [null, place, "Same name cafe", "Private note"]
            rows.append(row)
        }
        let listID: [Any] = ["fixture-list-123"]
        let owner: [Any] = ["Private owner"]
        let total = reportedCount ?? count
        let list: [Any] = [
            listID, 4, null, owner, "Test list", "",
            null, null, rows, null, null, null, total
        ]
        let envelope: [Any] = [list, ""]
        var payload = Data(")]}'\n".utf8)
        payload.append(try JSONSerialization.data(withJSONObject: envelope))
        return payload
    }

    @MainActor
    func testPublicGoogleListLoadsMoreThanThirtyDistinctBranchesIntoReview() async throws {
        let source = "https://www.google.com/maps/@/data=!3m1!4b1!4m2!11m1!2sfixture-list-123"
        let responseData = try publicGoogleListPayload(count: 32)
        let result = await GoogleMapsPublicListLoader.load(sourceURL: source) { url in
            XCTAssertEqual(url.host, "www.google.com")
            XCTAssertEqual(url.path, "/maps/preview/entitylist/getlist")
            return responseData
        }
        let list = try XCTUnwrap(result)
        XCTAssertNil(list.notice)
        let reviews = SocialLinkReviewCandidateService.shared.googleMapsListReviewCandidates(list, sourceURL: source)
        XCTAssertEqual(reviews.count, 32)
        XCTAssertTrue(reviews.allSatisfy { !$0.isSourceOnly && $0.reviewState == "map_match_ready" })
        XCTAssertEqual(reviews[1].address, "2 Test Street")
        XCTAssertEqual(reviews[1].latitude, 25.001)
        XCTAssertEqual(reviews[1].longitude, 121.001)
        XCTAssertEqual(reviews[1].sourceURL, source)
        XCTAssertTrue(reviews.allSatisfy { $0.missingInfo.contains("Confirm this place before saving as a Map Stamp") })
        XCTAssertFalse(reviews.flatMap(\.evidence).joined().contains("Private"))
    }

    @MainActor
    func testPublicGoogleListIncompleteOrPrivateResponsePreservesOnlySource() throws {
        let partial = GoogleMapsPublicListLoader.parse(try publicGoogleListPayload(count: 32, reportedCount: 501), expectedListID: "fixture-list-123")
        XCTAssertTrue(partial.candidates.isEmpty)
        XCTAssertTrue(partial.notice?.contains("32 of 501") == true)
        let privateList = GoogleMapsPublicListLoader.parse(Data("<html>Sign in</html>".utf8), expectedListID: "fixture-list-123")
        for list in [partial, privateList] {
            let reviews = SocialLinkReviewCandidateService.shared.googleMapsListReviewCandidates(list, sourceURL: "https://www.google.com/maps/placelists/list/fixture-list-123")
            XCTAssertEqual(reviews.count, 1)
            XCTAssertTrue(reviews[0].isSourceOnly)
            XCTAssertNil(reviews[0].latitude)
            XCTAssertEqual(reviews[0].confidence, 0)
            XCTAssertEqual(reviews[0].sourceText, list.notice)
        }
    }

    @MainActor
    func testPublicGoogleListRejectsSpoofedHostAndPreservesNetworkFailure() async {
        let unrelated = await GoogleMapsPublicListLoader.load(sourceURL: "https://www.google.com.evil.test/maps/placelists/list/fixture-list-123") { _ in
            XCTFail("An unrelated host must not trigger list loading")
            return Data()
        }
        XCTAssertNil(unrelated)
        let failed = await GoogleMapsPublicListLoader.load(sourceURL: "https://www.google.com/maps/placelists/list/fixture-list-123") { _ in
            throw URLError(.timedOut)
        }
        XCTAssertTrue(failed?.candidates.isEmpty == true)
        XCTAssertNotNil(failed?.notice)
    }

    @MainActor
    func testGoogleMapsSavedListExtractsEmbeddedPlaceLinks() {
        let html = """
        <a href=\"https://www.google.com/maps/place/Quarter+Sheets+Pizza+Club/@34.0779,-118.2543,17z\">Quarter Sheets Pizza Club</a>
        <a href=\"/maps/place/Courage+Bagels/@34.105,-118.287,17z\">Courage Bagels</a>
        """

        let candidates = GoogleMapsListPlaceExtractor.extractCandidates(
            sourceURL: "https://www.google.com/maps/placelists/list/CA-Foodie",
            title: "CA Foodie · Jerry Chen",
            text: nil,
            metadataTitle: "CA Foodie · Jerry Chen - Google Maps",
            metadataDescription: nil,
            htmlText: html
        )

        XCTAssertEqual(candidates.map(\.name), ["Quarter Sheets Pizza Club", "Courage Bagels"])
        XCTAssertEqual(candidates.first?.latitude, 34.0779)
        XCTAssertEqual(candidates.first?.longitude, -118.2543)
        XCTAssertEqual(candidates.last?.latitude, 34.105)
        XCTAssertEqual(candidates.last?.longitude, -118.287)
        XCTAssertFalse(candidates.contains { $0.name == "CA Foodie · Jerry Chen" })
        XCTAssertTrue(GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: "https://www.google.com/maps/placelists/list/CA-Foodie",
            title: "CA Foodie · Jerry Chen",
            text: nil,
            metadataTitle: "CA Foodie · Jerry Chen - Google Maps",
            metadataDescription: nil
        ))
    }

    @MainActor
    func testGoogleMapsSavedListExtractsEscapedQueryPlaceLinks() {
        let html = #"""
        <a aria-label="Gem Dining" href="https:\/\/www.google.com\/maps?cid=123456789\u0026query_place_id=ChIJ123">Open</a>
        <a title="Stereoscope Coffee" href="/maps?cid=987654321&amp;ftid=0x80c2">Open</a>
        """#

        let candidates = GoogleMapsListPlaceExtractor.extractCandidates(
            sourceURL: "https://maps.app.goo.gl/saved-list",
            title: "Dinner ideas · Google Maps",
            text: nil,
            metadataTitle: "Dinner ideas - Google Maps",
            metadataDescription: nil,
            htmlText: html
        )

        XCTAssertEqual(candidates.map(\.name), ["Gem Dining", "Stereoscope Coffee"])
    }

    @MainActor
    func testGoogleMapsSavedListPrivateShellHasNoInventedCandidates() {
        let html = """
        <title>Private list - Google Maps</title>
        <meta name="description" content="Saved places">
        """

        XCTAssertTrue(GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: "https://maps.app.goo.gl/private-list",
            title: "Private list - Google Maps",
            text: nil,
            metadataTitle: "Private list - Google Maps",
            metadataDescription: "Saved places"
        ))
        XCTAssertTrue(GoogleMapsListPlaceExtractor.extractCandidates(
            sourceURL: "https://maps.app.goo.gl/private-list",
            title: "Private list - Google Maps",
            text: nil,
            metadataTitle: "Private list - Google Maps",
            metadataDescription: "Saved places",
            htmlText: html
        ).isEmpty)
    }

    @MainActor
    func testInstagramTaiwanCaptionUsesAngleBracketVenueBeforeHoursLine() {
        let metadata = """
        煦那皮、台北美食、台中美食、國外旅遊 on Instagram: "<Standard Bread>  #新開幕
        *杜拜巧克力吐司 $399
        *香辣奶油香腸義大利麵 $330
        📢5/29正式營運
        ——————————————
        韓國超紅的Standard Bread ，在台北A11開幕了
        ——————————————
        🏠日～四 11:00～21:30 五六 11:00～22:00 5/29正式營運
        🚇捷運台北101站，步行約10分鐘
        📍臺北市信義區松壽路11號B2F
        #信義區美食 #台北美食 #美食 #reels"
        """

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DY1w2qGSiRT/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: nil,
                metadataTitle: metadata,
                metadataDescription: metadata,
                ocrLines: []
            )
        )

        XCTAssertTrue(analysis.placesFound.contains { $0.displayName == "Standard Bread" })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.contains("11:00") })
        XCTAssertEqual(analysis.placesFound.first?.displayName, "Standard Bread")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "臺北市信義區松壽路11號B2F")
    }

    @MainActor
    func testInstagramTaiwanCaptionExtractsChineseAngleBracketVenueAndAddress() {
        let metadata = """
        <阿夢> 📍中正紀念堂
        *煙花女麵 $350
        *蘋果香酥配冰淇淋 $200
        在台北發現一間超怕你餓到，份量很大的深夜咖啡廳，兼小餐館
        大推煙花女麵，海鮮搭配蕃茄吃起來帶點酸，很夠味超好吃
        甜點選了蘋果香酥配冰淇淋，整體環境是暖色調很舒適
        🏠依店家公告 @among_nimbo
        🚇捷運中正紀念堂站，步行約18分鐘
        📍臺北市中正區寧波西街155號
        #台北美食 #中正紀念堂美食 #深夜咖啡廳
        """

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DXzKpnKSfV9/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: metadata,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.placesFound.count, 1)
        XCTAssertEqual(analysis.placesFound.first?.displayName, "阿夢")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "臺北市中正區寧波西街155號")
        XCTAssertTrue(analysis.placesFound.first?.locationClues.contains("中正紀念堂") == true)
        XCTAssertTrue(analysis.placesFound.first?.evidenceChips.contains("Highlight: Recommended item: 煙花女麵 $350") == true)
        XCTAssertTrue(analysis.placesFound.first?.evidenceChips.contains { $0.contains("份量很大的深夜咖啡廳") } == true)
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "Address-only place clue" })

        let candidate = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
            .reviewCandidates(fromEvidenceText: metadata, sourceURL: "https://www.instagram.com/reel/DXzKpnKSfV9/")
            .first
        XCTAssertEqual(candidate?.placeHighlights.first, "在台北發現一間超怕你餓到，份量很大的深夜咖啡廳，兼小餐館")
        XCTAssertEqual(candidate?.recommendedItems.first?.name, "煙花女麵")
        XCTAssertEqual(candidate?.recommendedItems.first?.price, "$350")
        XCTAssertTrue(candidate?.vibeTags.contains("Large portions") == true)
        XCTAssertTrue(candidate?.vibeTags.contains("Cozy") == true)
        XCTAssertEqual(candidate?.accessNotes.first, "🚇捷運中正紀念堂站，步行約18分鐘")
        XCTAssertEqual(candidate?.sourceHandle, "among_nimbo")
    }

    @MainActor
    func testGoogleTakeoutImportParsesBulkFileFormatsSeparatelyFromSavedListLinks() async throws {
        let json = """
        [
          {
            "name": "Known Cafe",
            "address": "123 Known Street",
            "latitude": 24.2,
            "longitude": 120.7,
            "url": "https://www.google.com/maps/place/Known+Cafe"
          },
          {
            "name": "Review Tea House",
            "address": "No coordinates in export"
          }
        ]
        """
        let geojson = """
        {
          "type": "FeatureCollection",
          "features": [
            {
              "type": "Feature",
              "properties": {
                "name": "Geo Noodles",
                "address": "1 Geo Road",
                "url": "https://www.google.com/maps/place/Geo+Noodles"
              },
              "geometry": {
                "type": "Point",
                "coordinates": [-118.2543, 34.0779]
              }
            }
          ]
        }
        """
        let kml = """
        <kml><Document><Placemark>
          <name>KML Bakery</name>
          <description>1 KML Street https://www.google.com/maps/place/KML+Bakery</description>
          <Point><coordinates>-118.3,34.1,0</coordinates></Point>
        </Placemark></Document></kml>
        """

        let jsonResult = try await parseTakeoutFixture(json, fileExtension: "json")
        let geojsonResult = try await parseTakeoutFixture(geojson, fileExtension: "geojson")
        let kmlResult = try await parseTakeoutFixture(kml, fileExtension: "kml")
        let zipResult = try await parseTakeoutZipFixture(entryName: "Takeout/Maps/Saved Places.json", contents: json)

        XCTAssertEqual(jsonResult.readyDrafts.map(\.name), ["Known Cafe"])
        XCTAssertEqual(jsonResult.reviewDrafts.map(\.name), ["Review Tea House"])
        XCTAssertEqual(geojsonResult.readyDrafts.map(\.name), ["Geo Noodles"])
        XCTAssertEqual(kmlResult.readyDrafts.map(\.name), ["KML Bakery"])
        XCTAssertEqual(zipResult.readyDrafts.map(\.name), ["Known Cafe"])
        XCTAssertFalse(GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: "file:///Takeout/Maps/Saved Places.json",
            title: "Google Takeout export",
            text: json,
            metadataTitle: nil,
            metadataDescription: nil
        ))
    }

    @MainActor
    func testGoogleTakeoutSavedCSVParsesPlacesFiltersWebLinksAndResolvesMissingCoordinates() async throws {
        let csv = "\u{FEFF}Title,Note,URL,Tags,Comment\r\n" +
            "\"Simple Kaffa\",\"Must try \"\"pour over\"\"\r\nWindow seat\",\"https://www.google.com/maps/place/Simple+Kaffa/@25.0400,121.5200,17z/data=!3m1!1s0x3442a97:0x123!8m2!3d25.0439!4d121.5294\",coffee,\r\n" +
            "\"Din Tai Fung\",\"Xinyi flagship\",https://www.google.com/maps/place/Din+Tai+Fung/data=!4m2!3m1!1s0x3442a98:0x456,,\r\n" +
            "\"Random Recipe Article\",\"Saved from Google Search\",https://www.example.com/recipes/ramen,,\r\n" +
            "\"Unverifiable Mystery Spot\",\"\",https://www.google.com/maps/place/Mystery+Spot/data=!4m2!3m1!1s0x0:0x9,,\r\n"

        let zipResult = try await parseTakeoutZipFixture(
            entryName: "Takeout/Saved/台北美食.csv",
            contents: csv
        )

        // Exact !3d!4d coordinate entry is ready immediately; non-place web article is filtered out.
        XCTAssertEqual(zipResult.readyDrafts.map(\.name), ["Simple Kaffa"])
        XCTAssertEqual(zipResult.readyDrafts.first?.latitude, 25.0439)
        XCTAssertEqual(zipResult.readyDrafts.first?.longitude, 121.5294)
        XCTAssertEqual(zipResult.readyDrafts.first?.listName, "台北美食")
        XCTAssertTrue(zipResult.readyDrafts.first?.rawSnippet?.contains("Must try \"pour over\"") == true)
        XCTAssertTrue(zipResult.readyDrafts.first?.rawSnippet?.contains("List: 台北美食") == true)

        XCTAssertEqual(zipResult.reviewDrafts.map(\.name), ["Din Tai Fung", "Unverifiable Mystery Spot"])
        XCTAssertTrue(zipResult.reviewDrafts.allSatisfy(\.canResolveLocation))
        XCTAssertFalse(zipResult.drafts.contains { $0.name == "Random Recipe Article" })

        // On-demand bounded location matching promotes verified name matches and rejects unrelated ones.
        struct StubTakeoutResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                if query.contains("Din Tai Fung") {
                    return [
                        PlaceProviderMatch(
                            provider: .googlePlaces,
                            id: "ChIJ_DinTaiFung_123",
                            name: "Din Tai Fung Xinyi",
                            address: "No. 194, Section 2, Xinyi Rd, Taipei",
                            latitude: 25.0339,
                            longitude: 121.5299,
                            rating: 4.6,
                            reviewCount: 1000,
                            priceLevel: 2,
                            types: ["restaurant"],
                            coordinateSystem: .wgs84
                        )
                    ]
                }
                return [
                    PlaceProviderMatch(
                        provider: .googlePlaces,
                        id: "ChIJ_WrongPlace",
                        name: "Completely Different Hotel",
                        address: "Elsewhere",
                        latitude: 40.7128,
                        longitude: -74.0060,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: ["lodging"],
                        coordinateSystem: .wgs84
                    )
                ]
            }
        }

        let (resolvedDrafts, summary) = await GoogleTakeoutLocationResolver.resolve(
            drafts: zipResult.drafts,
            resolver: StubTakeoutResolver(),
            maxBatch: 10
        )
        XCTAssertEqual(summary.attempted, 2)
        XCTAssertEqual(summary.matched, 1)
        XCTAssertEqual(summary.unresolved, 1)
        XCTAssertEqual(summary.skippedByCap, 0)

        let dinTaiFung = try XCTUnwrap(resolvedDrafts.first { $0.name == "Din Tai Fung" })
        XCTAssertEqual(dinTaiFung.reviewState, .readyToSave)
        XCTAssertEqual(dinTaiFung.latitude, 25.0339)
        XCTAssertEqual(dinTaiFung.longitude, 121.5299)
        XCTAssertEqual(dinTaiFung.googlePlaceId, "ChIJ_DinTaiFung_123")
        XCTAssertEqual(dinTaiFung.toPlace()?.googlePlaceId, "ChIJ_DinTaiFung_123")

        let mystery = try XCTUnwrap(resolvedDrafts.first { $0.name == "Unverifiable Mystery Spot" })
        XCTAssertEqual(mystery.reviewState, .needsReview("Could not verify exact location"))
        XCTAssertNil(mystery.latitude)

        // Invariant: CSV row parser handles CRLF, LF, CR, optional BOM, quoted commas, escaped quotes, and emoji identically.
        let service = GoogleTakeoutImportService()
        for lineEnding in ["\r\n", "\n", "\r"] {
            for bom in ["", "\u{FEFF}"] {
                let sample = "\(bom)Title,Note,URL\(lineEnding)\"Cafe, \"\"A\"\"🍜\",\"Line1\(lineEnding)Line2\",\"https://www.google.com/maps/place/Cafe/@25.0,121.5,17z\"\(lineEnding)"
                let parsedRows = service.parseCSVRows(sample)
                XCTAssertEqual(parsedRows.count, 2)
                XCTAssertEqual(parsedRows[0], ["Title", "Note", "URL"])
                XCTAssertEqual(parsedRows[1][0], "Cafe, \"A\"🍜")
                XCTAssertEqual(parsedRows[1][1], "Line1\(lineEnding)Line2")
                XCTAssertEqual(parsedRows[1][2], "https://www.google.com/maps/place/Cafe/@25.0,121.5,17z")
            }
        }
    }

    @MainActor
    func testOverlordTakeoutGriefSeedsRejectGenericMatchesPreventInfiniteRetryAndHandleHostileCSV() async throws {
        // Seed I1: Generic venue words alone must NEVER falsely verify unrelated matches.
        func makeMatch(_ name: String) -> PlaceProviderMatch {
            PlaceProviderMatch(
                provider: .googlePlaces,
                id: "pid-\(name)",
                name: name,
                address: "Somewhere",
                latitude: 25.04,
                longitude: 121.53,
                rating: nil,
                reviewCount: nil,
                priceLevel: nil,
                types: [],
                coordinateSystem: .wgs84
            )
        }
        func makeDraft(_ name: String) -> ImportedPlaceDraft {
            ImportedPlaceDraft(
                name: name,
                sourceURL: "https://www.google.com/maps/place/\(name)",
                sourceFile: "Want to go.csv",
                sourceFormat: "csv",
                reviewState: .needsReview("No reliable coordinates in export")
            )
        }

        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Coffee House"), for: makeDraft("Blue Bottle Coffee")))
        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Blue Mountain Coffee"), for: makeDraft("Blue Bottle Coffee")))
        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("隨便一家咖啡店"), for: makeDraft("咖啡")))
        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Sushi Bar"), for: makeDraft("Bar")))
        XCTAssertTrue(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("興波咖啡 Simple Kaffa"), for: makeDraft("興波咖啡")))
        XCTAssertTrue(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Din Tai Fung Xinyi"), for: makeDraft("Din Tai Fung")))

        // Explicit source query_place_id and export address must agree when present.
        var placeIDDraft = makeDraft("Din Tai Fung")
        placeIDDraft.sourceURL = "https://www.google.com/maps/search/?api=1&query=Din+Tai+Fung&query_place_id=ChIJ_ExactPin"
        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Din Tai Fung"), for: placeIDDraft))
        var exactIDMatch = makeMatch("Din Tai Fung")
        exactIDMatch = PlaceProviderMatch(
            provider: .googlePlaces,
            id: "ChIJ_ExactPin",
            name: "Din Tai Fung",
            address: "194 Xinyi Rd, Taipei",
            latitude: 25.0339,
            longitude: 121.5299,
            rating: nil,
            reviewCount: nil,
            priceLevel: nil,
            types: [],
            coordinateSystem: .wgs84
        )
        XCTAssertTrue(GoogleTakeoutLocationResolver.isVerifiedMatch(exactIDMatch, for: placeIDDraft))

        var addressedDraft = makeDraft("Din Tai Fung")
        addressedDraft.address = "194 Xinyi Rd, Taipei"
        XCTAssertFalse(GoogleTakeoutLocationResolver.isVerifiedMatch(makeMatch("Din Tai Fung"), for: addressedDraft))
        XCTAssertTrue(GoogleTakeoutLocationResolver.isVerifiedMatch(exactIDMatch, for: addressedDraft))

        // Ambiguous distant branches without address anchor must stay in review instead of guessing.
        struct AmbiguousChainResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [
                    PlaceProviderMatch(provider: .googlePlaces, id: "b1", name: "Blue Bottle Coffee", address: "Tokyo", latitude: 35.68, longitude: 139.76, rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84),
                    PlaceProviderMatch(provider: .googlePlaces, id: "b2", name: "Blue Bottle Coffee", address: "San Francisco", latitude: 37.77, longitude: -122.41, rating: nil, reviewCount: nil, priceLevel: nil, types: [], coordinateSystem: .wgs84),
                ]
            }
        }
        let (ambiguousRes, ambiguousSummary) = await GoogleTakeoutLocationResolver.resolve(
            drafts: [makeDraft("Blue Bottle Coffee")],
            resolver: AmbiguousChainResolver(),
            maxBatch: 5
        )
        XCTAssertEqual(ambiguousSummary.matched, 0)
        XCTAssertEqual(ambiguousSummary.unresolved, 1)
        XCTAssertNil(ambiguousRes.first?.latitude)

        // Seed I2: Bounded batching must NOT infinitely re-try failed items; pass 2 advances cleanly to remaining drafts.
        actor QueryRecorder {
            var queries: [String] = []
            func record(_ q: String) { queries.append(q) }
        }
        let recorder = QueryRecorder()
        struct PaginatedStubResolver: PlaceResolverServiceProtocol {
            let recorder: QueryRecorder
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                await recorder.record(query)
                if query.contains("Unmatched") {
                    throw GooglePlacesError.noResults
                }
                return [
                    PlaceProviderMatch(
                        provider: .googlePlaces,
                        id: "pid-\(query)",
                        name: query,
                        address: "Taipei",
                        latitude: 25.04,
                        longitude: 121.53,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: [],
                        coordinateSystem: .wgs84
                    )
                ]
            }
        }

        let fourDrafts = [
            makeDraft("Alpha Bistro"),
            makeDraft("Unmatched Venue"),
            makeDraft("Gamma Ramen"),
            makeDraft("Delta Bakery")
        ]
        let (afterPass1, summary1) = await GoogleTakeoutLocationResolver.resolve(
            drafts: fourDrafts,
            resolver: PaginatedStubResolver(recorder: recorder),
            maxBatch: 2
        )
        XCTAssertEqual(summary1.attempted, 2)
        XCTAssertEqual(summary1.matched, 1)
        XCTAssertEqual(summary1.unresolved, 1)
        XCTAssertEqual(summary1.skippedByCap, 2)
        // Failed draft must transition out of canResolveLocation so it is never infinitely re-queried.
        XCTAssertFalse(afterPass1[1].canResolveLocation)
        XCTAssertEqual(afterPass1.filter(\.canResolveLocation).count, 2)

        let (afterPass2, summary2) = await GoogleTakeoutLocationResolver.resolve(
            drafts: afterPass1,
            resolver: PaginatedStubResolver(recorder: recorder),
            maxBatch: 2
        )
        XCTAssertEqual(summary2.attempted, 2)
        XCTAssertEqual(summary2.matched, 2)
        XCTAssertEqual(afterPass2.filter(\.canResolveLocation).count, 0)
        let recorded = await recorder.queries
        XCTAssertEqual(recorded.filter { $0.contains("Unmatched") }.count, 1)

        // Seed I3: Hostile CSV edge cases (unclosed quote throws emptyImport cleanly; Null Island stays in review; zero-width stripped; __MACOSX skipped).
        do {
            _ = try await parseTakeoutFixture("Title,URL\n\"unclosed quote,https://www.google.com/maps/place/X", fileExtension: "csv")
            XCTFail("Unclosed quote with no valid rows should fail cleanly with emptyImport")
        } catch let error as GoogleTakeoutImportError {
            XCTAssertEqual(error, .emptyImport)
        }

        let hostileCSV = "Title,URL\n\"Zero\u{200B}Width Cafe\",\"https://www.google.com/maps/place/Zero/@0,0,17z\"\n\"Viewport Camera Cafe\",\"https://www.google.com/maps/place/Viewport+Camera+Cafe/@25.04,121.53,10z\"\n"
        let hostileRes = try await parseTakeoutFixture(hostileCSV, fileExtension: "csv")
        XCTAssertEqual(hostileRes.readyDrafts.count, 0)
        XCTAssertEqual(hostileRes.reviewDrafts.map(\.name), ["ZeroWidth Cafe", "Viewport Camera Cafe"])
    }

    @MainActor
    func testGoogleTakeoutZipDedupPrefersCoordinateBearingDraftOverEarlierCSVRow() async throws {
        let csv = """
        Title,Note,URL,Tags,Comment
        Simple Kaffa,Great latte,https://www.google.com/maps/place/Simple+Kaffa/data=!4m2!3m1!1s0x3442a97:0x123,,
        """
        let json = """
        [
          {
            "name": "Simple Kaffa",
            "address": "No. 27, Sec. 2, Zhongxiao E. Rd, Taipei",
            "latitude": 25.0439,
            "longitude": 121.5294,
            "url": "https://www.google.com/maps/place/Simple+Kaffa/data=!4m2!3m1!1s0x3442a97:0x123"
          }
        ]
        """
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("zip")
        defer { try? FileManager.default.removeItem(at: url) }

        let archive = try XCTUnwrap(Archive(url: url, accessMode: .create))
        let csvData = try XCTUnwrap(csv.data(using: .utf8))
        let jsonData = try XCTUnwrap(json.data(using: .utf8))
        try archive.addEntry(with: "Takeout/Saved/台北咖啡.csv", type: .file, uncompressedSize: Int64(csvData.count)) { pos, size in
            csvData.subdata(in: Int(pos)..<Int(pos) + size)
        }
        try archive.addEntry(with: "Takeout/Maps/Saved Places.json", type: .file, uncompressedSize: Int64(jsonData.count)) { pos, size in
            jsonData.subdata(in: Int(pos)..<Int(pos) + size)
        }

        let result = try await GoogleTakeoutImportService().parse(fileAt: url)
        XCTAssertEqual(result.drafts.count, 1)
        XCTAssertEqual(result.readyDrafts.count, 1)
        XCTAssertEqual(result.readyDrafts.first?.latitude, 25.0439)
        XCTAssertEqual(result.readyDrafts.first?.listName, "台北咖啡")
        XCTAssertTrue(result.readyDrafts.first?.rawSnippet?.contains("Great latte") == true)
        XCTAssertTrue(result.readyDrafts.first?.toPlace()?.note?.contains("Great latte") == true)
    }

    @MainActor
    func testGoogleTakeoutCSVPreservesApostropheMapsURLAndTransientResolverFailuresStayRetryable() async throws {
        // 1. Literal apostrophe in CSV Maps URL must not truncate before !3d!4d pin coordinates.
        let csv = """
        Title,Note,URL,Tags,Comment
        Joe's Cafe,Best espresso,https://www.google.com/maps/place/Joe's+Cafe/data=!8m2!3d25.03!4d121.55,,
        """
        let parsed = try await parseTakeoutFixture(csv, fileExtension: "csv")
        XCTAssertEqual(parsed.readyDrafts.count, 1)
        let joe = try XCTUnwrap(parsed.readyDrafts.first)
        XCTAssertEqual(joe.name, "Joe's Cafe")
        XCTAssertEqual(joe.latitude, 25.03)
        XCTAssertEqual(joe.longitude, 121.55)
        XCTAssertEqual(joe.sourceURL, "https://www.google.com/maps/place/Joe's+Cafe/data=!8m2!3d25.03!4d121.55")

        // 2. Transient provider errors must keep drafts retryable instead of permanently marking them unresolved.
        struct OfflineThenOnlineResolver: PlaceResolverServiceProtocol {
            let shouldFail: Bool
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                if shouldFail { throw URLError(.notConnectedToInternet) }
                return [
                    PlaceProviderMatch(
                        provider: .googlePlaces,
                        id: "ChIJ-offline-retry",
                        name: "Joe's Cafe",
                        address: "Taipei, Taiwan",
                        latitude: 25.03,
                        longitude: 121.55,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: [],
                        coordinateSystem: .wgs84
                    )
                ]
            }
        }

        let unresolvedDraft = ImportedPlaceDraft(
            name: "Joe's Cafe",
            address: "",
            latitude: nil,
            longitude: nil,
            listName: "Coffee",
            sourceURL: "https://www.google.com/maps/place/Joe's+Cafe/",
            sourceFile: "Coffee.csv",
            sourceFormat: "csv",
            rawSnippet: nil,
            reviewState: .needsReview("No reliable coordinates in export")
        )
        let (afterOffline, offlineSummary) = await GoogleTakeoutLocationResolver.resolve(
            drafts: [unresolvedDraft],
            resolver: OfflineThenOnlineResolver(shouldFail: true)
        )
        XCTAssertEqual(offlineSummary.matched, 0)
        XCTAssertEqual(offlineSummary.unresolved, 1)
        XCTAssertTrue(afterOffline[0].canResolveLocation, "Transient provider failures must remain retryable")

        let (afterOnline, onlineSummary) = await GoogleTakeoutLocationResolver.resolve(
            drafts: afterOffline,
            resolver: OfflineThenOnlineResolver(shouldFail: false)
        )
        XCTAssertEqual(onlineSummary.matched, 1)
        XCTAssertEqual(afterOnline[0].latitude, 25.03)
        XCTAssertEqual(afterOnline[0].reviewState, .readyToSave)

        // 3. Mainland-China GCJ-02 matches (e.g. Amap) must be normalized to WGS-84 before promoting the draft.
        let gcjLat = 31.2304
        let gcjLng = 121.4737
        let expectedWGS84 = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: gcjLat,
            longitude: gcjLng,
            coordinateSystem: PlaceCoordinateSystem.gcj02.rawValue
        )
        XCTAssertGreaterThan(abs(expectedWGS84.longitude - gcjLng), 0.001, "Shanghai GCJ-02 -> WGS-84 must apply datum shift")

        struct MainlandAmapResolver: PlaceResolverServiceProtocol {
            let gcjLat: Double
            let gcjLng: Double
            let wgsLat: Double
            let wgsLng: Double
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [
                    PlaceProviderMatch(
                        provider: .amap,
                        id: "B00155L123",
                        name: "Seesaw Coffee",
                        address: "上海市静安区愚园路433号",
                        latitude: gcjLat,
                        longitude: gcjLng,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: [],
                        coordinateSystem: .gcj02
                    ),
                    // Same venue returned in WGS-84 must not trigger >500m branch-ambiguity false positive.
                    PlaceProviderMatch(
                        provider: .googlePlaces,
                        id: "ChIJ-seesaw-shanghai",
                        name: "Seesaw Coffee",
                        address: "433 Yuyuan Rd, Jing'an, Shanghai",
                        latitude: wgsLat,
                        longitude: wgsLng,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: [],
                        coordinateSystem: .wgs84
                    )
                ]
            }
        }

        let shanghaiDraft = ImportedPlaceDraft(
            name: "Seesaw Coffee",
            address: "",
            latitude: nil,
            longitude: nil,
            listName: "Shanghai",
            sourceURL: "https://www.google.com/maps/place/Seesaw+Coffee/",
            sourceFile: "Shanghai.csv",
            sourceFormat: "csv",
            rawSnippet: nil,
            reviewState: .needsReview("No reliable coordinates in export")
        )
        let (shanghaiResolved, shanghaiSummary) = await GoogleTakeoutLocationResolver.resolve(
            drafts: [shanghaiDraft],
            resolver: MainlandAmapResolver(
                gcjLat: gcjLat,
                gcjLng: gcjLng,
                wgsLat: expectedWGS84.latitude,
                wgsLng: expectedWGS84.longitude
            )
        )
        XCTAssertEqual(shanghaiSummary.matched, 1)
        XCTAssertEqual(shanghaiResolved[0].reviewState, .readyToSave)
        XCTAssertEqual(shanghaiResolved[0].latitude ?? 0, expectedWGS84.latitude, accuracy: 1e-6)
        XCTAssertEqual(shanghaiResolved[0].longitude ?? 0, expectedWGS84.longitude, accuracy: 1e-6)
        let savedPlace = try XCTUnwrap(shanghaiResolved[0].toPlace())
        XCTAssertEqual(savedPlace.latitude, expectedWGS84.latitude, accuracy: 1e-6)
        XCTAssertEqual(savedPlace.longitude, expectedWGS84.longitude, accuracy: 1e-6)
    }

    @MainActor
    func testGoogleSavedCollectionPublicLinksRecognizedAndSpoofedHostsRejected() async throws {
        let collectionURL = "https://www.google.com/collections/s/list/Gik0oLzvfLI3Vb58dO123"
        let regionalURL = "https://www.google.com.tw/interests/saved/list/Gik0oLzvfLI3Vb58dO123/Token999"
        let spoofedURL = "https://www.google.com.evil.test/collections/s/list/Gik0oLzvfLI3Vb58dO123"

        XCTAssertEqual(GoogleMapsPublicListLoader.collectionListID(in: collectionURL), "Gik0oLzvfLI3Vb58dO123")
        XCTAssertEqual(GoogleMapsPublicListLoader.collectionListID(in: regionalURL), "Gik0oLzvfLI3Vb58dO123")
        XCTAssertNil(GoogleMapsPublicListLoader.collectionListID(in: spoofedURL))

        XCTAssertTrue(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL(collectionURL))
        XCTAssertTrue(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL(regionalURL))
        XCTAssertTrue(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL("https://search.app/SavedCollection1"))
        XCTAssertFalse(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL(spoofedURL))

        XCTAssertTrue(GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: collectionURL,
            title: nil,
            text: nil,
            metadataTitle: nil,
            metadataDescription: nil
        ))
        XCTAssertFalse(GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: spoofedURL,
            title: nil,
            text: nil,
            metadataTitle: nil,
            metadataDescription: nil
        ))

        // When entitylist/getlist does not serve a Google Saved collection, loader returns nil
        // so Share Extension falls back to extracting embedded places from Collection HTML.
        let fallbackNil = await GoogleMapsPublicListLoader.load(sourceURL: collectionURL) { _ in
            Data("<html>Not an entitylist</html>".utf8)
        }
        XCTAssertNil(fallbackNil)
    }

    func testSaveMemoryVaultAppenderPreservesEveryExistingRecordField() throws {
        let richVault = """
        [
          {
            "id": "8F38B86F-46D8-4D09-A797-6D37AE4D0C2C",
            "state": "confirmed_place",
            "sourceURL": "https://example.com/source",
            "sourceText": "Original clue",
            "title": "Original title",
            "placeName": "Original place",
            "address": "123 Main Street",
            "evidence": ["Verified coordinates"],
            "evidenceDiagnostic": {
              "found": ["Google Places match"],
              "attempts": [],
              "missingFields": [],
              "nextBestClue": "None",
              "recoveryPlan": {"strategy": "keep"},
              "rejectedEvidence": ["guess"]
            },
            "placeHighlights": ["Window seat"],
            "recommendedItems": [{"name": "Toast", "price": "$12"}],
            "vibeTags": ["Cozy"],
            "accessNotes": ["Near transit"],
            "sourceHandle": "@original",
            "latitude": 25.033,
            "longitude": 121.5654,
            "category": "cafe",
            "status": "want_to_go",
            "rating": 4.8,
            "createdAt": "2026-08-12T12:00:00Z",
            "googlePlaceId": "place-123",
            "sourceImageUrl": "https://example.com/source.jpg",
            "businessPhotoUrls": ["https://example.com/business.jpg"]
          }
        ]
        """
        let existingData = try XCTUnwrap(richVault.data(using: .utf8))
        let appendedData = try SaveMemoryVaultAppender.appending(
            [
                "id": "6E2EC629-FF2E-487D-9289-0B8F957C0DE0",
                "state": "source_only",
                "title": "New source"
            ],
            to: existingData
        )

        let originalRecords = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: existingData) as? [[String: Any]]
        )
        let appendedRecords = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: appendedData) as? [[String: Any]]
        )
        XCTAssertEqual(appendedRecords.count, 2)
        XCTAssertEqual(appendedRecords.first?["state"] as? String, "source_only")

        let originalCanonical = try JSONSerialization.data(
            withJSONObject: try XCTUnwrap(originalRecords.first),
            options: [.sortedKeys]
        )
        let preservedCanonical = try JSONSerialization.data(
            withJSONObject: appendedRecords[1],
            options: [.sortedKeys]
        )
        XCTAssertEqual(preservedCanonical, originalCanonical)
    }

    func testSaveMemoryVaultAppenderRejectsUnexpectedRootWithoutReplacement() throws {
        let malformedRoot = try XCTUnwrap(#"{"state":"confirmed_place"}"#.data(using: .utf8))

        XCTAssertThrowsError(
            try SaveMemoryVaultAppender.appending(["state": "source_only"], to: malformedRoot)
        )
    }

    @MainActor
    func testGoogleTakeoutRetrySkipsPrefixPersistedBeforeLaterFailure() async throws {
        let drafts = [
            ImportedPlaceDraft(
                name: "First Cafe",
                address: "1 First Street",
                latitude: 34.01,
                longitude: -118.21,
                sourceURL: "https://maps.google.com/?cid=first",
                sourceFile: "Saved Places.json",
                sourceFormat: "json",
                reviewState: .readyToSave
            ),
            ImportedPlaceDraft(
                name: "Second Cafe",
                address: "2 Second Street",
                latitude: 34.02,
                longitude: -118.22,
                sourceURL: "https://maps.google.com/?cid=second",
                sourceFile: "Saved Places.json",
                sourceFormat: "json",
                reviewState: .readyToSave
            )
        ]
        var persisted: [Place] = []
        var attempts: [String] = []
        var attemptedIDs: [UUID] = []
        var failed = false

        do {
            _ = try await GoogleTakeoutBatchSaver.save(
                drafts,
                existingKeys: [],
                persist: { place in
                    attempts.append(place.name)
                    attemptedIDs.append(place.id)
                    if place.name == "Second Cafe" {
                        throw NSError(domain: "GoogleTakeoutBatchSaverTests", code: 1)
                    }
                },
                didPersist: { place in
                    persisted.insert(place, at: 0)
                }
            )
        } catch {
            failed = true
        }

        XCTAssertTrue(failed)
        XCTAssertEqual(persisted.map(\.name), ["First Cafe"])
        XCTAssertEqual(persisted.first?.id, drafts[0].id)

        let retry = try await GoogleTakeoutBatchSaver.save(
            drafts,
            existingKeys: Set(persisted.map(\.importDeduplicationKey)),
            persist: { place in
                attempts.append(place.name)
                attemptedIDs.append(place.id)
            },
            didPersist: { place in
                persisted.insert(place, at: 0)
            }
        )

        XCTAssertEqual(retry.saved, 1)
        XCTAssertEqual(retry.skippedDuplicates, 1)
        XCTAssertEqual(Set(persisted.map(\.name)), ["First Cafe", "Second Cafe"])
        XCTAssertEqual(attempts, ["First Cafe", "Second Cafe", "Second Cafe"])
        XCTAssertEqual(attemptedIDs[1], attemptedIDs[2])
    }

    @MainActor
    private func parseTakeoutFixture(_ contents: String, fileExtension: String) async throws -> GoogleTakeoutImportResult {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)
        let data = try XCTUnwrap(contents.data(using: .utf8))
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try await GoogleTakeoutImportService().parse(fileAt: url)
    }

    @MainActor
    private func parseTakeoutZipFixture(entryName: String, contents: String) async throws -> GoogleTakeoutImportResult {
        let data = try XCTUnwrap(contents.data(using: .utf8))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("zip")
        defer { try? FileManager.default.removeItem(at: url) }

        guard let archive = Archive(url: url, accessMode: .create) else {
            XCTFail("Could not create ZIP archive")
            throw GoogleTakeoutImportError.unreadableFile
        }

        try archive.addEntry(with: entryName, type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<Int(position) + size)
        }

        return try await GoogleTakeoutImportService().parse(fileAt: url)
    }

    @MainActor
    private func loadTikTokSourceFixture(_ name: String) throws -> TikTokSourceFixture {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-source", isDirectory: true)
            .appendingPathComponent(name)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(TikTokSourceFixture.self, from: data)
    }

    private var douyinFoodListFixture: String {
        """
        叫我Wendii 的图文作品：🇺🇸LA必吃美食！都是我的宝藏店！
        P2-P5 Brothers and cousins Taco
        P6-P7 Artisanal Goods 可颂很好吃
        P8-P9 Ruen Pair 泰国菜 在 Thai town
        P10-P11 小食代川菜
        P12-P13 马来西亚菜，Ipoh Kopitiam 怡保茶餐厅
        P14-P15 Läderach 巧克力 推荐草莓味
        P16 Potato Corner 已经开到上海咯
        #美国生活 #加州美食 #洛杉矶 #洛杉矶美食 #留学生
        https://v.douyin.com/buUywZoMiLw/
        """
    }

    @MainActor
    func testPlaceBearingSourceRunsPublicSearchAndPlacesMatchWithEvidenceReceipt() async throws {
        let places = StubGooglePlacesService()
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: places,
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            Talia on Instagram: "This is one of my absolutely favorite restaurants in LA.
            Save this for a slow dinner night."
            """,
            sourceURL: "https://www.instagram.com/reel/DW2ZpyADbZ6/"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "Quarter Sheets Pizza Club")
        XCTAssertEqual(candidate.address, "1305 Portia St, Los Angeles, CA 90026")
        XCTAssertEqual(candidate.latitude, 34.0779)
        XCTAssertEqual(candidate.longitude, -118.2543)
        XCTAssertEqual(candidate.reviewState, "map_match_ready")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertTrue(search.queries.contains { $0.contains("DW2ZpyADbZ6") })
        XCTAssertTrue(places.queries.contains { $0.contains("Quarter Sheets Pizza Club") && $0.contains("LA") })
        XCTAssertTrue(candidate.evidence.contains { $0.contains("Public web search result") && $0.contains("Quarter Sheets Pizza Club") })
        XCTAssertTrue(candidate.evidenceDiagnostic?.canSaveAsMapStamp == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains { $0.contains("Recovered venue candidate: Quarter Sheets Pizza Club") } == true)
    }

    @MainActor
    func testSocialPlaceEvidenceResolverReturnsMapStampReadyEvidenceBackedCandidate() async throws {
        let places = StubGooglePlacesService()
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: places,
            publicSourceSearchService: search
        )

        let result = await service.resolveEvidence(SocialPlaceEvidenceResolverInput(
            sourceURL: "https://www.instagram.com/reel/DW2ZpyADbZ6/",
            caption: """
            Talia on Instagram: "This is one of my absolutely favorite restaurants in LA.
            Save this for a slow dinner night."
            """,
            authorHandle: "taliaeats",
            visibleLocationTags: ["LA"],
            categoryClues: ["restaurant"]
        ))

        XCTAssertEqual(result.outcome, .mapStamp)
        XCTAssertEqual(result.rawSource.sourceURL, "https://www.instagram.com/reel/DW2ZpyADbZ6/")
        XCTAssertEqual(result.extracted.caption?.contains("favorite restaurants in LA"), true)
        XCTAssertEqual(result.extracted.authorHandle, "taliaeats")
        XCTAssertTrue(result.extracted.cityClues.contains("LA"))
        XCTAssertTrue(result.searchQueries.contains { $0.contains("DW2ZpyADbZ6") })
        XCTAssertEqual(result.candidate.candidateName, "Quarter Sheets Pizza Club")
        XCTAssertEqual(result.candidate.address, "1305 Portia St, Los Angeles, CA 90026")
        XCTAssertEqual(result.candidate.latitude, 34.0779)
        XCTAssertEqual(result.candidate.longitude, -118.2543)
        XCTAssertTrue(result.evidence.contains { $0.contains("Raw source saved") })
        XCTAssertTrue(result.evidence.contains { $0.contains("Caption captured") })
        XCTAssertTrue(result.evidence.contains { $0.contains("Confidence reason: Places resolver verified") })
    }

    @MainActor
    func testSocialPlaceEvidenceResolverKeepsHandleOnlyInstagramAsReviewCandidateWithoutCoordinates() async throws {
        let places = EmptyGooglePlacesService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: places,
            publicSourceSearchService: StubPublicSourceSearchService()
        )

        let result = await service.resolveEvidence(SocialPlaceEvidenceResolverInput(
            sourceURL: "https://www.instagram.com/reel/DXReviewOnly/",
            caption: #"Jess on Instagram: "Trying pastries at @hiddenmooncafe today. #LAcoffee""#,
            authorHandle: "jessfood",
            taggedHandles: ["hiddenmooncafe"],
            cityClues: ["LA"],
            categoryClues: ["cafe"]
        ))

        XCTAssertEqual(result.outcome, .reviewCandidate)
        XCTAssertFalse(result.candidate.isSourceOnly)
        XCTAssertNil(result.candidate.latitude)
        XCTAssertNil(result.candidate.longitude)
        XCTAssertTrue(result.missingFields.contains("Verified address"))
        XCTAssertTrue(result.missingFields.contains("Verified coordinates"))
        XCTAssertTrue(result.extracted.taggedHandles.contains("hiddenmooncafe"))
        XCTAssertTrue(result.evidence.contains { $0.contains("Tagged/venue handle: @hiddenmooncafe") })
        XCTAssertTrue(result.confidenceReason.contains("Review Candidate"))
    }

    @MainActor
    func testSocialPlaceEvidenceResolverKeepsBareInstagramURLSourceOnlyWithoutHallucinatingPlace() async throws {
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService()
        )

        let result = await service.resolveEvidence(SocialPlaceEvidenceResolverInput(
            sourceURL: "https://www.instagram.com/reel/DBareOnly/"
        ))

        XCTAssertEqual(result.outcome, .sourceOnly)
        XCTAssertTrue(result.candidate.isSourceOnly)
        XCTAssertNil(result.candidate.latitude)
        XCTAssertNil(result.candidate.longitude)
        XCTAssertEqual(result.candidate.address, "")
        XCTAssertTrue(result.searchQueries.contains { $0.contains("DBareOnly") && $0.contains("place") })
        XCTAssertTrue(result.missingFields.contains("Verified place name"))
        XCTAssertTrue(result.evidence.contains { $0.contains("Raw source saved") })
        XCTAssertTrue(result.confidenceReason.contains("no verified place identity"))
    }

    @MainActor
    func testInstagramReelThumbnailOCRFeedsPublicRecoveryAndPlacesResolver() async throws {
        let places = StubGooglePlacesService()
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: places,
            publicSourceSearchService: search
        )

        let result = await service.resolveEvidence(SocialPlaceEvidenceResolverInput(
            sourceURL: "https://www.instagram.com/reel/DHiddenOCR/",
            caption: "Foodie on Instagram: \"save this for later\"",
            authorHandle: "taipei_foodie",
            cityClues: ["台北"],
            categoryClues: ["冰店", "dessert"],
            ocrLines: [
                "推薦４間冰店",
                "台北夏天必吃",
                "清水茶香"
            ]
        ))

        XCTAssertEqual(result.outcome, .mapStamp)
        XCTAssertEqual(result.rawSource.ocrLines, ["推薦４間冰店", "台北夏天必吃", "清水茶香"])
        XCTAssertEqual(result.candidate.candidateName, "清水茶香 台北復興店")
        XCTAssertEqual(result.candidate.address, "台北市大安區復興南路一段100號")
        XCTAssertEqual(result.candidate.reviewState, "map_match_ready")
        XCTAssertTrue(result.searchQueries.contains { $0.contains("推薦４間冰店") || $0.contains("清水茶香") })
        XCTAssertTrue(search.queries.contains { $0.contains("推薦４間冰店") || $0.contains("清水茶香") })
        XCTAssertTrue(places.queries.contains { $0.contains("清水茶香") })
        XCTAssertTrue(result.evidence.contains { $0.contains("清水茶香") })
        XCTAssertTrue(result.candidate.evidenceDiagnostic?.attempts.contains { $0.contains("public metadata/caption/OCR") } == true)
    }

    @MainActor
    func testInstagramShilinSukiyakiCaptionStaysRecoveryScopedInsteadOfCreatorOnly() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DVqC21VkxPv/",
                resolvedURL: "https://www.instagram.com/jim.foodie.tw/reel/DVqC21VkxPv/",
                sharedTitle: nil,
                sharedText: """
                俊²的美食日記 📙台北美食 (@jim.foodie.tw) • Instagram Reel
                俊²的美食日記 📙台北美食在 Instagram: "士林📍日本人老闆開業8年的關西壽喜燒
                #台北美食 #台北餐廳 #士林美食 #壽喜燒 #漢堡排"
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.sourceIntent, .restaurantRecommendation)
        XCTAssertTrue(analysis.isPlaceBearing)
        XCTAssertTrue(analysis.placesFound.isEmpty)
        XCTAssertTrue(analysis.regionClues.contains("士林"))
        XCTAssertTrue(analysis.recoveryHints.contains { $0.queryFragment.contains("士林 日本人老闆開業8年的關西壽喜燒") })
        XCTAssertEqual(analysis.resolverDecision.kind, .pendingCandidate)
    }

    @MainActor
    func testInstagramShilinSukiyakiCaptionRunsPublicRecoveryAndPlacesMatch() async throws {
        let places = StubGooglePlacesService()
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: places,
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            俊²的美食日記 📙台北美食 (@jim.foodie.tw) • Instagram Reel
            俊²的美食日記 📙台北美食在 Instagram: "士林📍日本人老闆開業8年的關西壽喜燒
            #台北美食 #台北餐廳 #士林美食 #壽喜燒 #漢堡排"
            """,
            sourceURL: "https://www.instagram.com/reel/DVqC21VkxPv/?igsh=tracking"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "牛喜壽喜燒")
        XCTAssertEqual(candidate.address, "台北市士林區忠誠路二段200號3樓")
        XCTAssertEqual(candidate.reviewState, "map_match_ready")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertTrue(search.queries.contains { $0.contains("DVqC21VkxPv") })
        XCTAssertTrue(search.queries.contains { $0.contains("士林") && $0.contains("關西壽喜燒") })
        XCTAssertTrue(places.queries.contains { $0.contains("牛喜壽喜燒") && $0.contains("士林") })
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains { $0.contains("Recovered venue candidate: 牛喜壽喜燒") } == true)
    }

    @MainActor
    func testInstagramCityNameHandleCaptionRecoversOfficialAddressAsReviewCandidate() async throws {
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            KEKE帶我去旅行｜艾琳 on Instagram: "這次讓我念念不忘的
            是高雄的賀鴨郎
            從酥脆鴨皮到多層次的搭配吃法
            每一口都吃得出細節
            難怪很多人吃過一次，
            下次聚餐又默默訂回來🦆✨
            @houyacantoneserestaurant"
            """,
            sourceURL: "https://www.instagram.com/reel/DZSU9JsSkB1/"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "賀鴨郎")
        XCTAssertEqual(candidate.address, "高雄市前鎮區林森四路189號B1")
        XCTAssertEqual(candidate.reviewState, "source_recovered_candidate")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(search.queries.contains { $0.contains("賀鴨郎") && $0.contains("高雄") && $0.contains("地址") })
        XCTAssertTrue(search.queries.contains { $0.contains("houyacantoneserestaurant") && $0.contains("賀鴨郎") })
        XCTAssertTrue(search.queries.contains { $0.contains("賀鴨郎") && $0.contains("官方") && $0.contains("餐廳") })
        XCTAssertTrue(candidate.evidence.contains { $0.contains("Public web search URL: https://www.taiurbanresort.com.tw/restaurant-detail/HOU_YA/") })
        XCTAssertTrue(candidate.evidence.contains { $0.contains("Recovered address evidence: 高雄市前鎮區林森四路189號B1") })
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
        XCTAssertTrue(candidate.missingInfo.contains("User confirmation required"))
        XCTAssertTrue(candidate.evidenceDiagnostic?.missingFields.contains("Verified coordinates") == true)
    }

    @MainActor
    func testInstagramCityGenericPhraseCreatorHandleWithoutSearchConfirmationStaysSourceOnly() async throws {
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            旅人日記 on Instagram: "這次讓我念念不忘的是高雄的那間店
            氣氛很好，下次還想再去。
            @keke_travel"
            """,
            sourceURL: "https://www.instagram.com/reel/DGenericCityOnly/"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertTrue(candidate.isSourceOnly)
        XCTAssertEqual(candidate.candidateName, "Instagram reel")
        XCTAssertEqual(candidate.address, "")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertFalse(search.queries.contains { $0.contains("那間店") && $0.contains("地址") })
        XCTAssertTrue(candidate.evidenceDiagnostic?.missingFields.contains("Verified place name") == true)
    }

    private struct LSHotelFixture: Decodable {
        struct Result: Decodable {
            var title: String
            var url: String
            var snippet: String
        }
        var sourceUrl: String
        var shortcode: String
        var creatorHandle: String
        var thinEvidenceText: String
        var publicSearchResults: [Result]
    }

    @MainActor
    private func loadLSHotelFixture() throws -> LSHotelFixture {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-osint", isDirectory: true)
            .appendingPathComponent("DZHn7sKSwOE_jessmelu_ls_hotel_yangshuo.json")
        return try JSONDecoder().decode(LSHotelFixture.self, from: try Data(contentsOf: url))
    }

    /// Fixture-backed fake: returns the public-search snippets exactly as the
    /// user supplied them, but ONLY for queries built from the shortcode or the
    /// creator handle — proving recovery keyed off those thin-source signals.
    private final class LSHotelSearchFake: PublicSourceSearchServiceProtocol {
        let results: [PublicSourceSearchResult]
        let shortcode: String
        let handle: String
        var queries: [String] = []

        init(results: [PublicSourceSearchResult], shortcode: String, handle: String) {
            self.results = results
            self.shortcode = shortcode
            self.handle = handle
        }

        func search(query: String) async throws -> [PublicSourceSearchResult] {
            queries.append(query)
            if query.contains(shortcode) || query.localizedCaseInsensitiveContains(handle) {
                return results
            }
            return []
        }
    }

    /// STEP 1 repro + STEP 4 acceptance. Age-restricted Instagram reel: the IG
    /// page is login-walled and returns thin/empty metadata (only the creator
    /// handle is visible). Before the fix this degraded to source-only with NO
    /// public search ever running. Savvy must instead run public-search recovery
    /// off the shortcode + creator handle and recover the venue as a Review
    /// Candidate — never an auto Map Stamp (no provider place id / coordinate
    /// provenance yet).
    @MainActor
    func testAgeRestrictedInstagramReelRecoversHotelAsReviewCandidateFromShortcodeAndHandle() async throws {
        let fixture = try loadLSHotelFixture()
        let search = LSHotelSearchFake(
            results: fixture.publicSearchResults.map {
                PublicSourceSearchResult(title: $0.title, url: $0.url, snippet: $0.snippet)
            },
            shortcode: fixture.shortcode,
            handle: fixture.creatorHandle
        )
        // EmptyGooglePlacesService + no place resolver => no coordinates can be
        // fabricated; the candidate is forced to stay a Review Candidate.
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: fixture.thinEvidenceText,
            sourceURL: fixture.sourceUrl
        )

        let candidate = try XCTUnwrap(candidates.first)

        // NOT source-only (the bug): recovery ran and produced a real candidate.
        XCTAssertFalse(candidate.isSourceOnly,
                       "Thin/age-restricted IG metadata with a handle + shortcode must still recover via public search, not degrade to source-only")
        // Recovery keyed off the shortcode and/or creator handle.
        XCTAssertTrue(search.queries.contains { $0.contains(fixture.shortcode) || $0.localizedCaseInsensitiveContains(fixture.creatorHandle) },
                      "Recovery queries should be built from the shortcode and/or creator handle, got: \(search.queries)")

        // candidateName contains "LS Hotel" (or "Liangsu").
        XCTAssertTrue(candidate.candidateName.contains("LS Hotel") || candidate.candidateName.contains("Liangsu"),
                      "Expected recovered name to mention LS Hotel / Liangsu, got: \(candidate.candidateName)")
        // candidateNameLocal contains 桂林阳朔良宿 / 良宿 (preserved in name or evidence).
        let nameAndEvidence = "\(candidate.candidateName) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(nameAndEvidence.contains("桂林阳朔良宿") || nameAndEvidence.contains("良宿"),
                      "Expected local name 桂林阳朔良宿/良宿 to be preserved, got: \(candidate.candidateName)")
        // area mentions Yangshuo/Guilin.
        let areaText = "\(candidate.address) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(areaText.localizedCaseInsensitiveContains("Yangshuo") || areaText.localizedCaseInsensitiveContains("Guilin"),
                      "Expected area to mention Yangshuo/Guilin, got address=\(candidate.address)")
        // category hotel (canonical category for stays in this codebase is "stay").
        XCTAssertEqual(candidate.category, "stay",
                       "Hotel/stay should classify as the canonical stay category, got: \(candidate.category)")
        // possibleAddress recovered from the Trivago-style snippet.
        XCTAssertTrue(candidate.address.contains("Jiwodu") || candidate.address.contains("Yangshuo"),
                      "Expected possible address from snippet, got: \(candidate.address)")

        // GUARDRAIL: Review Candidate, NOT a Map Stamp. No fabricated coordinates.
        XCTAssertFalse(candidate.hasReliableCoordinates,
                       "No provider place id / coordinate provenance yet; must stay a Review Candidate, not a Map Stamp")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertNotEqual(candidate.reviewState, "map_match_ready",
                          "Must not be promoted to a map-ready Map Stamp without confirmed coordinates")
        XCTAssertFalse(candidate.missingInfo.isEmpty)
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"),
                      "missingInfo must flag coordinate provenance, got: \(candidate.missingInfo)")
        XCTAssertTrue(candidate.evidenceDiagnostic?.missingFields.contains("Verified coordinates") == true)
    }

    private struct UlamanFixture: Decodable {
        struct Result: Decodable {
            var title: String
            var url: String
            var snippet: String
        }
        var sourceUrl: String
        var shortcode: String
        var creatorHandle: String
        var captionEvidenceText: String
        var publicSearchResults: [Result]
    }

    @MainActor
    private func loadUlamanFixture() throws -> UlamanFixture {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-osint", isDirectory: true)
            .appendingPathComponent("DZh_Ch4A0w9_ulaman_bali.json")
        return try JSONDecoder().decode(UlamanFixture.self, from: try Data(contentsOf: url))
    }

    /// Fixture-backed fake mirroring the LS Hotel fake: the corroborating resort
    /// identity only surfaces through public web search. To prove recovery keys
    /// off the venue stem (`Ulaman`/`#ulaman`) + region (`Bali`) rather than the
    /// generic hashtags, results are returned ONLY for queries that mention the
    /// venue stem or the creator handle — a query built purely from `avatar`,
    /// `pandora`, or `beautiful destinations` returns nothing.
    private final class UlamanSearchFake: PublicSourceSearchServiceProtocol {
        let results: [PublicSourceSearchResult]
        let handle: String
        var queries: [String] = []

        init(results: [PublicSourceSearchResult], handle: String) {
            self.results = results
            self.handle = handle
        }

        func search(query: String) async throws -> [PublicSourceSearchResult] {
            queries.append(query)
            if query.localizedCaseInsensitiveContains("ulaman") || query.localizedCaseInsensitiveContains(handle) {
                return results
            }
            return []
        }
    }

    /// STEP 1 repro + STEP 4 acceptance. Instagram reel about Ulaman Eco Luxury
    /// Resort (Bali). The caption IS publicly available (unlike the age-restricted
    /// LS Hotel case): travel prose + hashtags + a place-bearing location marker
    /// `📍Ulaman, Bali, Indonesia`. Savvy must (1) treat the 📍 marker + #ulaman as
    /// place-bearing (NOT source-only), (2) rank the official resort name over
    /// generic labels (Bali / Avatar / Pandora / beautiful destinations), and
    /// (3) produce a Review Candidate — never an auto Map Stamp (no provider place
    /// id / coordinate provenance yet).
    @MainActor
    func testInstagramUlamanBaliReelRecoversResortAsReviewCandidateRankedOverGenericLabels() async throws {
        let fixture = try loadUlamanFixture()
        let search = UlamanSearchFake(
            results: fixture.publicSearchResults.map {
                PublicSourceSearchResult(title: $0.title, url: $0.url, snippet: $0.snippet)
            },
            handle: fixture.creatorHandle
        )
        // EmptyGooglePlacesService + no place resolver => no coordinates can be
        // fabricated; the candidate is forced to stay a Review Candidate.
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: fixture.captionEvidenceText,
            sourceURL: fixture.sourceUrl
        )

        let candidate = try XCTUnwrap(candidates.first)

        // (1) NOT source-only (the bug): the 📍 marker + #ulaman is place-bearing,
        // so recovery ran and produced a real candidate.
        XCTAssertFalse(candidate.isSourceOnly,
                       "📍Ulaman, Bali, Indonesia + #ulaman is place-bearing; must recover via public search, not degrade to source-only")
        // Recovery queries are built from the Ulaman venue stem (and region).
        XCTAssertTrue(search.queries.contains { $0.localizedCaseInsensitiveContains("ulaman") },
                      "Recovery queries should be built from the Ulaman venue stem, got: \(search.queries)")

        // (2) candidateName mentions Ulaman (ideally Resort/Eco), ranked above noise.
        XCTAssertTrue(candidate.candidateName.localizedCaseInsensitiveContains("Ulaman"),
                      "Expected recovered name to mention Ulaman, got: \(candidate.candidateName)")
        XCTAssertTrue(candidate.candidateName.localizedCaseInsensitiveContains("Resort")
                        || candidate.candidateName.localizedCaseInsensitiveContains("Eco"),
                      "Expected the official resort name, got: \(candidate.candidateName)")
        // (5) Generic labels must NOT become the candidate name.
        for rejected in ["Bali", "Avatar", "Pandora", "beautiful destinations", "jungle views"] {
            XCTAssertNotEqual(candidate.candidateName.lowercased(), rejected.lowercased(),
                              "Generic label \(rejected) must not become the candidate name")
        }
        // area mentions Bali/Indonesia.
        let areaText = "\(candidate.address) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(areaText.localizedCaseInsensitiveContains("Bali") || areaText.localizedCaseInsensitiveContains("Indonesia"),
                      "Expected area to mention Bali/Indonesia, got address=\(candidate.address)")
        // category = stay (canonical category for resorts/hotels).
        XCTAssertEqual(candidate.category, "stay",
                       "Eco resort / hotel should classify as the canonical stay category, got: \(candidate.category)")

        // (4) GUARDRAIL: Review Candidate, NOT a Map Stamp. No fabricated coords.
        XCTAssertFalse(candidate.hasReliableCoordinates,
                       "No provider place id / coordinate provenance yet; must stay a Review Candidate, not a Map Stamp")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertNotEqual(candidate.reviewState, "map_match_ready",
                          "Must not be promoted to a map-ready Map Stamp without confirmed coordinates")
        XCTAssertFalse(candidate.missingInfo.isEmpty)
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"),
                      "missingInfo must flag coordinate provenance, got: \(candidate.missingInfo)")
    }

    /// Guardrail: without the corroborating public search results, Savvy must not
    /// fabricate a resort. The 📍 marker keeps it place-bearing (so recovery runs),
    /// but with no usable search hit the candidate must NOT invent coordinates and
    /// must NOT promote a generic hashtag (avatar/pandora/bali) into a venue name.
    @MainActor
    func testInstagramUlamanBaliReelWithoutSearchConfirmationDoesNotFabricateResort() async throws {
        let fixture = try loadUlamanFixture()
        let emptySearch = StubPublicSourceSearchService() // returns [] for Ulaman queries
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: emptySearch
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: fixture.captionEvidenceText,
            sourceURL: fixture.sourceUrl
        )
        let candidate = try XCTUnwrap(candidates.first)

        // No fabricated coordinates / Map Stamp.
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertFalse(candidate.hasReliableCoordinates)
        XCTAssertNotEqual(candidate.reviewState, "map_match_ready")
        // Generic hashtags must never become the resolved venue name.
        for rejected in ["Bali", "Avatar", "Pandora", "beautiful destinations", "jungle views"] {
            XCTAssertNotEqual(candidate.candidateName.lowercased(), rejected.lowercased(),
                              "Generic label \(rejected) must not be fabricated as a venue name")
        }
    }

    @MainActor
    func testAmapRefinementPromotesChinaRestaurantCandidateToMapReady() async {
        let resolver = StubPlaceResolverService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: StubGooglePlacesService(),
            placeResolverService: resolver
        )
        let candidate = PendingReviewCandidate(
            candidateName: "蟹尊苑",
            address: "上海 黄浦",
            category: "food",
            latitude: nil,
            longitude: nil,
            sourceURL: "https://www.xiaohongshu.com/explore/china-crab",
            sourceText: "上海本帮菜 蟹尊苑 黄浦区",
            evidence: ["Evidence tier: likely"],
            confidence: 0.62,
            missingInfo: ["Confirm coordinates"],
            savedAt: Date()
        )

        let refined = await service.refineCandidate(candidate, evidenceText: "上海本帮菜 蟹尊苑 黄浦区")

        XCTAssertEqual(refined.reviewState, "map_match_ready")
        XCTAssertEqual(refined.candidateName, "蟹尊苑")
        XCTAssertEqual(refined.address, "上海市黄浦区广东路59号")
        XCTAssertEqual(refined.latitude, 31.2389)
        XCTAssertEqual(refined.longitude, 121.4962)
        XCTAssertTrue(resolver.queries.contains { $0.contains("蟹尊苑") && $0.contains("上海") })
        XCTAssertTrue(refined.evidence.contains("Apple Maps refined match: 蟹尊苑"))
        XCTAssertTrue(refined.evidence.contains("Apple Maps coordinates: 31.2389, 121.4962"))
        XCTAssertEqual(refined.evidenceDiagnostic?.nextBestClue, "Confirm this Apple Maps match before saving it as a Map Stamp.")
    }

    @MainActor
    func testBaiduMapDeepLinkPreservesBD09CoordinateProvenance() throws {
        let match = try XCTUnwrap(ChinaMapDeepLinkParser.match(
            from: "https://api.map.baidu.com/marker?location=31.2391,121.4964&title=%E8%9F%B9%E5%B0%8A%E8%8B%91&content=%E4%B8%8A%E6%B5%B7%E5%B8%82%E9%BB%84%E6%B5%A6%E5%8C%BA%E5%B9%BF%E4%B8%9C%E8%B7%AF59%E5%8F%B7&output=html"
        ))

        XCTAssertEqual(match.provider, .baidu)
        XCTAssertEqual(match.name, "蟹尊苑")
        XCTAssertEqual(match.address, "上海市黄浦区广东路59号")
        XCTAssertEqual(match.latitude, 31.2391)
        XCTAssertEqual(match.longitude, 121.4964)
        XCTAssertEqual(match.coordinateSystem, .bd09)
        XCTAssertEqual(match.coordinateEvidenceLabel, "Baidu Maps coordinates (BD-09)")
    }

    @MainActor
    func testAmapResolvedRegeoUsesSharedParserAndPreservesGCJ02() throws {
        let match = try XCTUnwrap(SharedChinaMapLinkParser.match(
            from: "https://ditu.amap.com/regeo?lng=121.4962&lat=31.2389&name=%E8%9F%B9%E5%B0%8A%E8%8B%91&src=save&lng=999"
        ))

        XCTAssertEqual(match.provider, .amap)
        XCTAssertEqual(match.name, "蟹尊苑")
        XCTAssertEqual(match.latitude, 31.2389)
        XCTAssertEqual(match.longitude, 121.4962)
        XCTAssertEqual(match.coordinateSystem, .gcj02)
    }

    @MainActor
    func testShareNormalizerKeepsAmapCustomSchemeAsPrimaryURL() {
        let bundle = SocialShareTextNormalizer.normalize(
            "高德地图 iosamap://viewMap?sourceApplication=Savvy&poiname=%E8%9F%B9%E5%B0%8A%E8%8B%91&lat=31.2389&lon=121.4962"
        )

        XCTAssertEqual(bundle.platform, .chinaMaps)
        XCTAssertEqual(
            bundle.primaryURLString,
            "iosamap://viewMap?sourceApplication=Savvy&poiname=%E8%9F%B9%E5%B0%8A%E8%8B%91&lat=31.2389&lon=121.4962"
        )
    }

    @MainActor
    func testChinaMapParserRejectsLookalikeHostsAndInvalidCoordinates() {
        XCTAssertNil(SharedChinaMapLinkParser.match(
            from: "https://uri.amap.com.evil.example/marker?position=121.4962,31.2389&name=%E8%9F%B9%E5%B0%8A%E8%8B%91"
        ))
        XCTAssertNil(SharedChinaMapLinkParser.match(
            from: "https://uri.amap.com/marker?position=181,31.2389&name=%E8%9F%B9%E5%B0%8A%E8%8B%91"
        ))
        XCTAssertNil(SharedChinaMapLinkParser.match(
            from: "https://uri.amap.com/marker?position=0,0&name=%E8%9F%B9%E5%B0%8A%E8%8B%91"
        ))
    }

    @MainActor
    func testDianpingCanonicalizerKeepsFeedIdentityAcrossLoginAndErrorShells() throws {
        let original = try XCTUnwrap(URL(string: "https://m.dianping.com/feeddetail/466776750"))
        let errorShell = try XCTUnwrap(URL(string: "https://m.dianping.com/shopinfo/error?title=content-unavailable"))
        XCTAssertEqual(
            SocialShareURLCanonicalizer.analysisURL(originalURL: original, resolvedURL: errorShell),
            original
        )

        let canonicalFeed = "https://www.dianping.com/feeddetail/466776750"
        var login = URLComponents(string: "https://account.dianping.com/pclogin")
        login?.queryItems = [URLQueryItem(name: "redir", value: canonicalFeed)]
        XCTAssertEqual(
            SocialShareURLCanonicalizer.analysisURL(
                originalURL: original,
                resolvedURL: try XCTUnwrap(login?.url)
            ).absoluteString,
            canonicalFeed
        )

        var untrustedLogin = URLComponents(string: "https://account.dianping.com/pclogin")
        untrustedLogin?.queryItems = [
            URLQueryItem(name: "redir", value: "https://dianping.com.evil.example/feeddetail/466776750")
        ]
        XCTAssertEqual(
            SocialShareURLCanonicalizer.analysisURL(
                originalURL: original,
                resolvedURL: try XCTUnwrap(untrustedLogin?.url)
            ),
            original
        )
    }

    @MainActor
    func testAmapMapDeepLinkRequiresAppleMapsMatchBeforeMapStamp() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "朋友分享高德地图 https://uri.amap.com/marker?position=121.4962,31.2389&name=%E8%9F%B9%E5%B0%8A%E8%8B%91&src=save",
            sourceURL: "https://uri.amap.com/marker?position=121.4962,31.2389&name=%E8%9F%B9%E5%B0%8A%E8%8B%91&src=save"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "蟹尊苑")
        XCTAssertEqual(candidate.reviewState, "review_candidate")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.evidence.contains("Amap reference coordinates (GCJ-02): 31.2389, 121.4962"))
        XCTAssertTrue(candidate.missingInfo.contains("Apple Maps match"))
        XCTAssertEqual(candidate.evidenceDiagnostic?.nextBestClue, "Confirm the Apple Maps match before saving this Amap clue as a Map Stamp.")
    }

    @MainActor
    func testChinaResolverUsesAppleMapsBeforeServerAndGoogleFallbacks() async throws {
        final class EmptyBackend: BackendPlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] { [] }
        }
        final class AppleOnly: AppleMapsPlaceSearchServiceProtocol {
            var queries: [String] = []

            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                queries.append(query)
                return [PlaceProviderMatch(
                    provider: .appleMaps,
                    id: "apple-xiezunyuan",
                    name: "蟹尊苑",
                    address: "上海市黄浦区广东路59号",
                    latitude: 31.2389,
                    longitude: 121.4962,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["美食"],
                    coordinateSystem: .wgs84
                )]
            }
        }
        final class EmptyGoogle: GooglePlacesServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
            func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails { throw GooglePlacesError.noResults }
            func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
        }

        let apple = AppleOnly()
        let resolver = PlaceResolverService(
            googlePlacesService: EmptyGoogle(),
            appleMapsPlaceSearchService: apple,
            backendPlaceResolverService: EmptyBackend()
        )

        let matches = try await resolver.searchPlace(query: "上海 蟹尊苑 黄浦", near: nil)

        XCTAssertEqual(apple.queries, ["上海 蟹尊苑 黄浦"])
        XCTAssertEqual(matches.first?.provider, .appleMaps)
        XCTAssertEqual(matches.first?.coordinateSystem, .wgs84)
        XCTAssertEqual(matches.first?.coordinateEvidenceLabel, "Apple Maps coordinates")
    }

    @MainActor
    func testAppleMissDoesNotPromoteBackendGCJ02CoordinatesToMapStamp() async {
        final class EmptyApple: AppleMapsPlaceSearchServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] { [] }
        }
        final class AmapBackend: BackendPlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [PlaceProviderMatch(
                    provider: .amap,
                    id: "amap-xiezunyuan",
                    name: "蟹尊苑",
                    address: "上海市黄浦区广东路59号",
                    latitude: 31.2389,
                    longitude: 121.4962,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["餐饮服务"],
                    coordinateSystem: .gcj02
                )]
            }
        }
        final class EmptyGoogle: GooglePlacesServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { [] }
            func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails { throw GooglePlacesError.noResults }
            func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
        }

        let resolver = PlaceResolverService(
            googlePlacesService: EmptyGoogle(),
            appleMapsPlaceSearchService: EmptyApple(),
            backendPlaceResolverService: AmapBackend()
        )
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGoogle(),
            placeResolverService: resolver
        )
        let candidate = PendingReviewCandidate(
            candidateName: "蟹尊苑",
            address: "上海市黄浦区广东路59号",
            category: "food",
            sourceURL: "https://m.dianping.com/feeddetail/466776750",
            sourceText: "上海 蟹尊苑",
            evidence: ["Dianping business clue: 蟹尊苑"],
            confidence: 0.62,
            missingInfo: ["Verified coordinates"],
            savedAt: Date()
        )

        let refined = await service.refineCandidate(candidate, evidenceText: "上海 蟹尊苑")

        XCTAssertNil(refined.latitude)
        XCTAssertNil(refined.longitude)
        XCTAssertNotEqual(refined.reviewState, "map_match_ready")
        XCTAssertFalse(refined.evidence.contains { $0.contains("Amap coordinates (GCJ-02)") })
    }

    @MainActor
    func testExactTwoCharacterChineseAppleMatchCanRefine() async {
        final class PalaceAppleResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [PlaceProviderMatch(
                    provider: .appleMaps,
                    id: "apple-gugong",
                    name: "故宫",
                    address: "北京市东城区景山前街4号",
                    latitude: 39.9163,
                    longitude: 116.3972,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["museum"],
                    coordinateSystem: .wgs84
                )]
            }
        }

        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            placeResolverService: PalaceAppleResolver()
        )
        let candidate = PendingReviewCandidate(
            candidateName: "故宫",
            address: "",
            category: "attraction",
            sourceURL: "https://example.com/beijing",
            sourceText: "北京 故宫",
            evidence: ["Venue name: 故宫"],
            confidence: 0.6,
            missingInfo: ["Verified coordinates"],
            savedAt: Date()
        )

        let refined = await service.refineCandidate(candidate, evidenceText: "北京 故宫")

        XCTAssertEqual(refined.reviewState, "map_match_ready")
        XCTAssertEqual(refined.latitude, 39.9163)
        XCTAssertEqual(refined.longitude, 116.3972)
        XCTAssertTrue(refined.evidence.contains("Apple Maps refined match: 故宫"))
    }

    @MainActor
    func testXiaohongshuAndDouyinLinksPreparePlatformSpecificRecoveryQueries() {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let xhs = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.xiaohongshu.com/explore/65abc123"
        ).first
        let douyin = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://v.douyin.com/buUywZoMiLw/"
        ).first

        XCTAssertEqual(xhs?.candidateName, "Xiaohongshu link")
        XCTAssertEqual(douyin?.candidateName, "Douyin link")
        XCTAssertTrue(xhs?.evidenceDiagnostic?.suggestedSearchQueries?.contains("xiaohongshu 65abc123 place") == true)
        XCTAssertTrue(douyin?.evidenceDiagnostic?.suggestedSearchQueries?.contains("douyin buUywZoMiLw place") == true)
    }

    @MainActor
    func testXiaohongshuURLOnlyUsesHermesStyleBlockedLinkAnalysis() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "小红书",
            sourceURL: "https://www.xiaohongshu.com/explore/65abc123?xsec_token=abc&utm_source=copy"
        ).first)
        let diagnostic = try XCTUnwrap(candidate.evidenceDiagnostic)

        XCTAssertEqual(candidate.candidateName, "Xiaohongshu link")
        XCTAssertTrue(candidate.isSourceOnly)
        XCTAssertTrue(diagnostic.found.contains("Xiaohongshu note id: 65abc123"))
        XCTAssertTrue(diagnostic.found.contains("Canonical Xiaohongshu URL: https://www.xiaohongshu.com/explore/65abc123"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: classified the shared URL/platform and canonical post id before trusting content"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: inspected readable metadata/caption/OCR for venue anchors, address pins, map links, and social handles"))
        XCTAssertTrue(diagnostic.attempts.contains("Resolved canonical Xiaohongshu URL and extracted the note id"))
        XCTAssertTrue(diagnostic.attempts.contains("Detected blocked or generic Xiaohongshu metadata shell instead of usable caption text"))
        XCTAssertTrue(diagnostic.found.contains("Readable metadata/caption/OCR: present but no verified address/map link"))
        XCTAssertTrue(diagnostic.missingFields.contains("Readable Xiaohongshu caption or screenshot OCR"))
        XCTAssertEqual(diagnostic.nextBestClue, "Share a Xiaohongshu screenshot/OCR frame, copied caption, or map link so Savvy can turn this source into a Review Candidate.")
        XCTAssertEqual(diagnostic.suggestedSearchQueries?.first, "xiaohongshu 65abc123 place")
        XCTAssertTrue(diagnostic.suggestedSearchQueries?.contains("\"https://www.xiaohongshu.com/explore/65abc123\"") == true)
    }

    @MainActor
    func testXiaohongshuShortLinkDoesNotPretendSlugIsNoteID() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "http://xhslink.com/o/3zvbJIowbqS"
        ).first)
        let diagnostic = try XCTUnwrap(candidate.evidenceDiagnostic)

        XCTAssertEqual(candidate.candidateName, "Xiaohongshu link")
        XCTAssertTrue(candidate.isSourceOnly)
        XCTAssertTrue(diagnostic.found.contains("Xiaohongshu short link code: 3zvbJIowbqS"))
        XCTAssertTrue(diagnostic.found.contains("Original Xiaohongshu short URL: http://xhslink.com/o/3zvbJIowbqS"))
        XCTAssertFalse(diagnostic.found.contains("Xiaohongshu note id: 3zvbJIowbqS"))
        XCTAssertTrue(diagnostic.attempts.contains("Detected Xiaohongshu short link but public redirect did not expose a canonical note id"))
        XCTAssertTrue(diagnostic.missingFields.contains("Readable Xiaohongshu caption or screenshot OCR"))
        XCTAssertEqual(diagnostic.nextBestClue, "Share a Xiaohongshu screenshot/OCR frame, copied caption, or map link so Savvy can turn this source into a Review Candidate.")
        XCTAssertEqual(diagnostic.suggestedSearchQueries?.first, "xiaohongshu short link 3zvbJIowbqS place")
        XCTAssertTrue(diagnostic.suggestedSearchQueries?.contains("\"http://xhslink.com/o/3zvbJIowbqS\"") == true)
    }

    @MainActor
    func testXiaohongshuBlocked404OriginalURLRecoversCanonicalNoteID() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "小红书",
            sourceURL: "https://www.xiaohongshu.com/404/sec_cixRFHQg?source=xhs_sec_server&originalUrl=http%3A%2F%2Fwww.xiaohongshu.com%2Fdiscovery%2Fitem%2F69c3ed88000000001d01c4c3%3Fapp_platform%3Dios%26xsec_source%3Dapp_share"
        ).first)
        let diagnostic = try XCTUnwrap(candidate.evidenceDiagnostic)

        XCTAssertEqual(candidate.candidateName, "Xiaohongshu link")
        XCTAssertTrue(candidate.isSourceOnly)
        XCTAssertTrue(diagnostic.found.contains("Xiaohongshu note id: 69c3ed88000000001d01c4c3"))
        XCTAssertTrue(diagnostic.found.contains("Canonical Xiaohongshu URL: http://www.xiaohongshu.com/discovery/item/69c3ed88000000001d01c4c3"))
        XCTAssertFalse(diagnostic.found.contains("Xiaohongshu note id: sec_cixRFHQg"))
        XCTAssertEqual(diagnostic.suggestedSearchQueries?.first, "xiaohongshu 69c3ed88000000001d01c4c3 place")
        XCTAssertTrue(diagnostic.suggestedSearchQueries?.contains("\"http://www.xiaohongshu.com/discovery/item/69c3ed88000000001d01c4c3\"") == true)
    }

    @MainActor
    func testXiaohongshuCaptionMetadataCanBecomeReviewCandidate() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            小红书：上海蟹尊苑真的太好吃
            📍蟹尊苑
            上海市黄浦区广东路59号
            """,
            sourceURL: "https://www.xiaohongshu.com/explore/65abc123"
        ).first)

        XCTAssertEqual(candidate.candidateName, "蟹尊苑")
        XCTAssertEqual(candidate.address, "上海市黄浦区广东路59号")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Xiaohongshu note id: 65abc123") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.attempts.contains("Used readable Xiaohongshu caption/metadata as place evidence") == true)
        XCTAssertTrue(candidate.missingInfo.contains("Confirm coordinates"))
    }

    @MainActor
    func testDianpingKeywordsCreateReviewCandidateWithoutFakeCoordinates() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            Title: 青岛崂山📍住到了人生酒店！
            Keywords: 奢海陌野民宿
            Description: 青岛崂山旅行住宿推荐，面朝大海的民宿体验。
            """,
            sourceURL: "http://dpurl.cn/IFoOLolz"
        ).first)
        let diagnostic = try XCTUnwrap(candidate.evidenceDiagnostic)

        XCTAssertEqual(candidate.candidateName, "奢海陌野民宿")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertEqual(candidate.reviewState, "review_candidate")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
        XCTAssertTrue(diagnostic.found.contains("Dianping feed id: IFoOLolz"))
        XCTAssertTrue(diagnostic.found.contains("Dianping business clue: 奢海陌野民宿"))
        XCTAssertTrue(diagnostic.attempts.contains("Preferred Dianping keywords/business field over generic feed title"))
    }

    @MainActor
    func testDianpingShopShareTextCreatesOneCleanReviewCandidate() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let sourceURL = "https://m.dianping.com/shopinfo/k31cCOw9ffiLDwzW?msource=Appshare2021&cityid=21"
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            柳州肥姨妈大骨螺蛳粉(青大店)
            ★★★★☆ 4.2
            ¥26/人
            青岛大学麦岛 米粉
            金家岭街道香港东路18号6号楼3号1层
            """,
            sourceURL: sourceURL
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidate.candidateName, "柳州肥姨妈大骨螺蛳粉(青大店)")
        XCTAssertEqual(candidate.address, "金家岭街道香港东路18号6号楼3号1层")
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Dianping feed id: k31cCOw9ffiLDwzW") == true)
    }

    @MainActor
    func testDianpingShopKeepsExactAmapFallbackWithoutUsingGCJ02AsMapKitCoordinates() async throws {
        final class QingdaoAmapResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [PlaceProviderMatch(
                    provider: .amap,
                    id: "B0FFFAKEQINGDAO",
                    name: "柳州肥姨妈大骨螺蛳粉(青大店)",
                    address: "金家岭街道香港东路18号6号楼3号1层",
                    latitude: 36.064812,
                    longitude: 120.421421,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["餐饮服务"],
                    coordinateSystem: .gcj02,
                    mapURL: "https://uri.amap.com/marker?position=120.421421,36.064812&name=%E6%9F%B3%E5%B7%9E%E8%82%A5%E5%A7%A8%E5%A6%88%E5%A4%A7%E9%AA%A8%E8%9E%BA%E8%9B%B3%E7%B2%89(%E9%9D%92%E5%A4%A7%E5%BA%97)&src=save"
                )]
            }
        }

        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            placeResolverService: QingdaoAmapResolver()
        )
        let sourceURL = "https://m.dianping.com/shopinfo/k31cCOw9ffiLDwzW"
        let initial = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            柳州肥姨妈大骨螺蛳粉(青大店)
            ★★★★☆ 4.2
            金家岭街道香港东路18号6号楼3号1层
            """,
            sourceURL: sourceURL
        ).first)

        let refined = await service.refineCandidate(initial)

        XCTAssertEqual(refined.reviewState, "provider_map_ready")
        XCTAssertEqual(refined.candidateName, "柳州肥姨妈大骨螺蛳粉(青大店)")
        XCTAssertEqual(refined.address, "金家岭街道香港东路18号6号楼3号1层")
        XCTAssertNil(refined.latitude)
        XCTAssertNil(refined.longitude)
        XCTAssertTrue(refined.evidence.contains("Amap POI id: B0FFFAKEQINGDAO"))
        XCTAssertTrue(refined.evidence.contains { $0.hasPrefix("Provider map URL: https://uri.amap.com/marker?") })
        XCTAssertEqual(refined.missingInfo, ["WGS84 coordinates for the unified Atlas map"])
        let reviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            workflowRunId: nil,
            name: refined.candidateName,
            address: refined.address,
            city: nil,
            latitude: refined.latitude,
            longitude: refined.longitude,
            evidence: refined.evidence,
            confidence: refined.confidence,
            missingInfo: refined.missingInfo,
            status: "pending",
            createdAt: Date()
        )
        XCTAssertTrue(reviewCandidate.hasSavableLocation)
        let place = Place.from(reviewCandidate)
        XCTAssertEqual(SavePlaceActionResolution(candidate: reviewCandidate).kind, .confirmMapStamp)
        XCTAssertEqual(place.coordinateSystem, .gcj02)
        XCTAssertEqual(place.locationProvider, .amap)
        XCTAssertEqual(place.providerPlaceId, "B0FFFAKEQINGDAO")
        XCTAssertEqual(place.latitude, 36.064812)
        XCTAssertEqual(place.longitude, 120.421421)
        XCTAssertTrue(place.isMapKitMappable)
        XCTAssertFalse(place.hasWGS84Coordinate)
        XCTAssertNotNil(place.providerMapDestinationURL)
    }

    @MainActor
    func testDomesticDianpingLatinNameRejectsOverseasMapMatchAndUsesAmapListing() async throws {
        final class CiaoResolver: PlaceResolverServiceProtocol {
            var queries: [String] = []

            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                queries.append(query)
                return [
                    PlaceProviderMatch(
                        provider: .appleMaps,
                        id: "wrong-hungary",
                        name: "Ciao! Grill, Gyros & Pizza Bar",
                        address: "Vámospércs, Debreceni u. 1/a, 4287 Hungary",
                        latitude: 47.5251,
                        longitude: 21.8976,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: ["restaurant"],
                        coordinateSystem: .wgs84
                    ),
                    PlaceProviderMatch(
                        provider: .amap,
                        id: "B0IUASZ83J",
                        name: "CIAO grill&pizza",
                        address: "漳州二路35号(麦凯乐西北门对面)",
                        latitude: 36.066718,
                        longitude: 120.402122,
                        rating: nil,
                        reviewCount: nil,
                        priceLevel: nil,
                        types: ["餐饮服务"],
                        coordinateSystem: .gcj02,
                        mapURL: "https://uri.amap.com/marker?position=120.402122,36.066718&name=CIAO%20grill%26pizza&src=save"
                    )
                ]
            }
        }

        let resolver = CiaoResolver()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            placeResolverService: resolver
        )
        let sourceURL = "https://m.dianping.com/shopinfo/l7QzNXEwpr2F1OeH?msource=Appshare2021&shoptype=10&shopcategoryid=116&cityid=21&isoversea=0"
        let initial = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "Ciao! Grill, Gyros & Pizza Bar",
            sourceURL: sourceURL
        ).first)

        let refined = await service.refineCandidate(initial)

        XCTAssertTrue(resolver.queries.contains { $0.contains("中国") })
        XCTAssertEqual(refined.reviewState, "provider_map_ready")
        XCTAssertEqual(refined.candidateName, "CIAO grill&pizza")
        XCTAssertEqual(refined.address, "漳州二路35号(麦凯乐西北门对面)")
        XCTAssertNil(refined.latitude)
        XCTAssertNil(refined.longitude)
        XCTAssertTrue(refined.evidence.contains("Amap POI id: B0IUASZ83J"))
        XCTAssertFalse(refined.evidence.contains { $0.contains("Vámospércs") })
    }

    @MainActor
    func testDomesticDianpingLatinNameDoesNotPromoteOverseasOnlyMatch() async throws {
        final class OverseasOnlyResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [PlaceProviderMatch(
                    provider: .appleMaps,
                    id: "wrong-hungary",
                    name: "Ciao! Grill, Gyros & Pizza Bar",
                    address: "Vámospércs, Debreceni u. 1/a, 4287 Hungary",
                    latitude: 47.5251,
                    longitude: 21.8976,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["restaurant"],
                    coordinateSystem: .wgs84
                )]
            }
        }

        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            placeResolverService: OverseasOnlyResolver()
        )
        let sourceURL = "https://m.dianping.com/shopinfo/l7QzNXEwpr2F1OeH?msource=Appshare2021&shoptype=10&shopcategoryid=116&cityid=21&isoversea=0"
        let initial = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "Ciao! Grill, Gyros & Pizza Bar",
            sourceURL: sourceURL
        ).first)

        let refined = await service.refineCandidate(initial)

        XCTAssertEqual(refined.reviewState, "review_candidate")
        XCTAssertEqual(refined.candidateName, "Ciao! Grill, Gyros & Pizza Bar")
        XCTAssertTrue(refined.address.isEmpty)
        XCTAssertNil(refined.latitude)
        XCTAssertNil(refined.longitude)
    }

    @MainActor
    func testDianpingKeywordOutranksGenericTitleAndRefinementUsesAppleMaps() async throws {
        let resolver = StubPlaceResolverService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: StubGooglePlacesService(),
            placeResolverService: resolver
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            Title: 青岛崂山📍住到了人生酒店！
            Keywords: 奢海陌野民宿
            Description: 青岛崂山旅行住宿推荐，面朝大海的民宿体验。
            """,
            sourceURL: "https://m.dianping.com/feeddetail/466776750"
        )
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertEqual(candidate.candidateName, "奢海陌野民宿")
        XCTAssertNotEqual(candidate.candidateName, "青岛崂山📍住到了人生酒店！")
        XCTAssertEqual(candidate.reviewState, "map_match_ready")
        XCTAssertEqual(candidate.address, "青岛市崂山区雕龙嘴村")
        XCTAssertEqual(candidate.latitude, 36.1689)
        XCTAssertEqual(candidate.longitude, 120.6651)
        XCTAssertTrue(resolver.queries.contains { $0.contains("奢海陌野民宿") })
        XCTAssertTrue(candidate.evidence.contains("Apple Maps coordinates: 36.1689, 120.6651"))
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Dianping feed id: 466776750") == true)
    }

    @MainActor
    func testMeituanMerchantMetadataCreatesReviewCandidateWithoutFakeCoordinates() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            Title: 喜茶（国贸商城店）- 美团外卖
            Description: 人气饮品门店
            📍北京市朝阳区建国门外大街1号国贸商城B1层
            """,
            sourceURL: "https://i.waimai.meituan.com/restaurant/123456789"
        ).first)

        XCTAssertEqual(candidate.candidateName, "喜茶（国贸商城店）")
        XCTAssertEqual(candidate.address, "北京市朝阳区建国门外大街1号国贸商城B1层")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.missingInfo.contains("Confirm coordinates"))
    }

    @MainActor
    func testTaobaoInstantCommerceMetadataCreatesReviewCandidateWithoutFakeCoordinates() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            Title: 奈雪的茶（上海静安嘉里中心店）- 淘宝闪购
            Description: 门店配送页面
            📍上海市静安区南京西路1515号静安嘉里中心B1层
            """,
            sourceURL: "https://h5.ele.me/shop/#id=987654321"
        ).first)

        XCTAssertEqual(candidate.candidateName, "奈雪的茶（上海静安嘉里中心店）")
        XCTAssertEqual(candidate.address, "上海市静安区南京西路1515号静安嘉里中心B1层")
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.missingInfo.contains("Confirm coordinates"))
    }

    @MainActor
    func testMainlandMerchantURLWithoutMerchantEvidenceStaysSourceOnly() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())

        let meituan = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://i.waimai.meituan.com/restaurant/opaque-id"
        ).first)
        let taobaoInstantCommerce = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "淘宝闪购",
            sourceURL: "https://h5.ele.me/shop/#id=opaque-id"
        ).first)

        XCTAssertEqual(meituan.candidateName, "Meituan link")
        XCTAssertTrue(meituan.isSourceOnly)
        XCTAssertEqual(taobaoInstantCommerce.candidateName, "Taobao Instant Commerce link")
        XCTAssertTrue(taobaoInstantCommerce.isSourceOnly)
    }

    @MainActor
    func testMainlandMerchantSourcePlatformsDoNotMisclassifyGenericTaobaoProductLinks() {
        XCTAssertEqual(
            SourcePlatform.from(urlString: "https://i.waimai.meituan.com/restaurant/123456789"),
            .meituan
        )
        XCTAssertEqual(
            SourcePlatform.from(urlString: "https://h5.ele.me/shop/#id=987654321"),
            .taobaoInstantCommerce
        )
        XCTAssertEqual(
            SourcePlatform.from(urlString: "https://m.tb.cn/h.exampleProduct"),
            .other
        )
        XCTAssertEqual(
            SourcePlatform.from(urlString: "https://map.baidu.com/poi/example"),
            .baidu
        )
        XCTAssertEqual(
            SourcePlatform.from(urlString: "https://meituan.com.evil.example/restaurant/123456789"),
            .other
        )
        XCTAssertEqual(
            SocialShareTextNormalizer.platform(forURLString: "https://ele.me.evil.example/shop/#id=987654321"),
            .generic
        )
    }

    @MainActor
    func testInstagramReelPublicMetadataExtractsVenueInsteadOfSourceOnly() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            Paseo at Downtown Disney District on Instagram: "Dinner spot at Downtown Disney.
            📍 Downtown Disney District, CA"
            """,
            sourceURL: "https://www.instagram.com/reel/DWkTzpIibh0/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "Paseo at Downtown Disney District")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
        XCTAssertTrue(candidates.first?.missingInfo.contains("Instagram metadata title; verify exact venue and address") == true)
    }

    @MainActor
    func testInstagramRestaurantCaptionUsesNamedVenueBeforeAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            瑞塔 Rita wu on Instagram: "台中·餐廳
            「吃得懂」
            元紀·台灣菜
            🏠臺中市西屯區安和東路5號
            """,
            sourceURL: "https://www.instagram.com/reel/DYoDyPWvDkr/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "元紀·台灣菜")
        XCTAssertEqual(candidates.first?.address, "🏠臺中市西屯區安和東路5號")
        XCTAssertFalse(candidates.contains { $0.candidateName == "吃得懂" })
        XCTAssertFalse(candidates.contains { $0.candidateName == "台中·餐廳" })
    }

    @MainActor
    func testInstagramTraditionalChineseBookTitleVenueBeforePinAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            🌸SaSa. Fingerlicking on Instagram: "🍜天母超浮誇牛肉麵
            厚切半筋半肉的牛肉塊給的份量超多

            《忠誠牛肉麵》
            📍台北市士林區德行東路80號

            #天母美食 #台北美食 #士林美食 #排隊美食 #牛肉麵"
            """,
            sourceURL: "https://www.instagram.com/reel/DXPR6RfAICu/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "忠誠牛肉麵")
        XCTAssertEqual(candidates.first?.address, "台北市士林區德行東路80號")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
        XCTAssertFalse(candidates.contains { $0.candidateName == "天母超浮誇牛肉麵" })
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("SaSa") })
    }

    @MainActor
    func testInstagramFoodEmojiVenueMarkerBeforePinAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            煮惑甜心 • 廚娘在 Instagram: "台北最強的便當店😋
            滷肉飯免費吃到飽，飲料喝到飽！！

            🍴食來運轉
            📍臺北市士林區仁勇里小東街31號
            🕛10：00～14：00、16：00～20：00

            #廚娘 #台北美食 #士林夜市 #吃到飽 #滷肉飯"
            """,
            sourceURL: "https://www.instagram.com/reel/DZM8vmZBuNM/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "食來運轉")
        XCTAssertEqual(candidates.first?.address, "臺北市士林區仁勇里小東街31號")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("煮惑甜心") })
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("台北最強的便當店") })
    }

    @MainActor
    func testInstagramGenericEmojiVenueMarkerBeforePinAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            台北新店分享 on Instagram: "這間最近很多人收藏

            🧋春水堂人文茶館
            📍臺北市信義區松壽路9號
            🕛11：00～22：00
            """,
            sourceURL: "https://www.instagram.com/reel/DGenericEmoji/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "春水堂人文茶館")
        XCTAssertEqual(candidates.first?.address, "臺北市信義區松壽路9號")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("台北新店分享") })
    }

    @MainActor
    func testInstagramGenericEmojiMarkerRejectsMarketingHeadlineBeforeAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            煮惑甜心 • 廚娘在 Instagram: "
            😋台北最強的便當店
            滷肉飯免費吃到飽，飲料喝到飽！！

            🍴食來運轉
            📍臺北市士林區仁勇里小東街31號
            """,
            sourceURL: "https://www.instagram.com/reel/DZM8vmZBuNM/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "食來運轉")
        XCTAssertEqual(candidates.first?.address, "臺北市士林區仁勇里小東街31號")
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("台北最強的便當店") })
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("滷肉飯免費吃到飽") })
    }

    @MainActor
    func testInstagramStandaloneChineseVenueLineBeforePinAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            foodies__eric.sharon on Instagram: "內湖好吃到我連吃兩碗的超濃郁蟹黃麵
            隱身瑞光路上生意超好的麵食館！
            餐點份量很夠，服務也很親切🫶🏻

            常客幾乎都點香麻帶勁的紅油燃麵
            鮮蝦抄手&麵條緊緊扒附醬汁超好吃！
            重頭戲絕對是鮮到不行的蟹黃拌麵🦀
            滿滿蟹肉蟹黃裹滿麵條，鮮味爆擊太銷魂了～～

            墨竹亭 燃麵本家 內湖瑞光店
            📍臺北市內湖區港墘里瑞光路289號
            ⏰ 11:00-15:00 / 17:00-20:30
            """,
            sourceURL: "https://www.instagram.com/reel/DY9UL8JTb5p/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "墨竹亭 燃麵本家 內湖瑞光店")
        XCTAssertEqual(candidates.first?.address, "臺北市內湖區港墘里瑞光路289號")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("foodies__eric") })
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("蟹黃麵") && $0.candidateName != "墨竹亭 燃麵本家 內湖瑞光店" })
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("隱身瑞光路") })
        let diagnostic = try XCTUnwrap(candidates.first?.evidenceDiagnostic)
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: pairs venue-looking lines with nearby strong evidence such as a pinned/street address before creating a Review Candidate"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: accepts explicit venue anchors including labels, quotes/brackets, generic emoji/symbol markers, and standalone CJK/Latin venue lines before an address"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: rejects creator profiles, hashtags, marketing headlines, menu/price items, operating hours, transit/access lines, review metrics, and generic social shells as venue names"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: falls back to source-only when readable metadata is missing/blocked, only a creator handle exists, only OCR/headline text exists, only menu/items exist, multiple list places need selection, or no address/map-provider match is available"))
    }

    @MainActor
    func testInstagramStandaloneLowercaseLatinVenueLineBeforePinAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            coffee notes on Instagram: "saved this one for a slow morning

            blue bottle coffee
            📍300 Webster St, Oakland
            """,
            sourceURL: "https://www.instagram.com/reel/DLowercaseVenue/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "blue bottle coffee")
        XCTAssertEqual(candidates.first?.address, "300 Webster St, Oakland")
        XCTAssertFalse(candidates.first?.isSourceOnly == true)
    }

    @MainActor
    func testInstagramTraditionalChineseBookTitleDiagnosticExplainsAnalysisMethod() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            🌸SaSa. Fingerlicking on Instagram: "🍜天母超浮誇牛肉麵
            厚切半筋半肉的牛肉塊給的份量超多

            《忠誠牛肉麵》
            📍台北市士林區德行東路80號

            #天母美食 #台北美食 #士林美食 #排隊美食 #牛肉麵"
            """,
            sourceURL: "https://www.instagram.com/reel/DXPR6RfAICu/"
        ).first)
        let diagnostic = try XCTUnwrap(candidate.evidenceDiagnostic)

        XCTAssertEqual(candidate.candidateName, "忠誠牛肉麵")
        XCTAssertEqual(candidate.address, "台北市士林區德行東路80號")
        XCTAssertTrue(diagnostic.found.contains("Readable metadata/caption/OCR: present with location clues"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: classified the shared URL/platform and canonical post id before trusting content"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: inspected readable metadata/caption/OCR for venue anchors, address pins, map links, and social handles"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: requires a place name plus address or map-provider match before saving directly; otherwise keeps it in Review"))
        XCTAssertTrue(diagnostic.attempts.contains("Analysis method: records unresolved details internally so Savvy can keep trying instead of guessing"))
    }

    @MainActor
    func testInstagramPinVenueLineUsesNextLineHighwayAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            Lorna: OC Insider 在 Instagram: "📍 The Porch at The Ranch at Laguna Beach @theranchlb
            31106 Coast Hwy, Laguna Beach
            Tucked inside Aliso Canyon, this open-air patio has live music on weekends, fire tables, and a full menu with wine, cocktails, and coffee. Valet is complimentary.

            Follow @thescenesouthoc for more hidden gems like this!
            #lagunabeach #orangecounty #happyhour"
            """,
            sourceURL: "https://www.instagram.com/reel/DWmzyodgbuv/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "The Porch at The Ranch at Laguna Beach")
        XCTAssertEqual(candidates.first?.address, "31106 Coast Hwy, Laguna Beach")
        XCTAssertFalse(candidates.contains { $0.candidateName == "Lorna" })
        XCTAssertFalse(candidates.contains { $0.candidateName == "OC Insider" })
    }

    @MainActor
    func testInstagramPinnedVenueLineWithZipAddressBeatsOCRText() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            Teresa | LA & OC Lifestyle • Travel Creator on Instagram: "Mediterranean escape in Los Angeles that feels like a mini trip to Greece 🇬🇷
            Now serving weekend brunch for the summer, it’s the perfect daytime spot to slow down and enjoy the vibe.
            From fresh oysters and warm pita to Greek salad, seared octopus, lamb chops, and lobster orzo, everything is packed with flavor.

            📍 Alisa Wine & Friends @alisa_wine_friends
            1009 Abbot Kinney Blvd, Venice, CA 90291

            #losangeles #thingstodoinla #abbotkinney #restaurant #wheretoeat"
            """,
            sourceURL: "https://www.instagram.com/reel/DYmsoN0hxdv/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "Alisa Wine & Friends")
        XCTAssertEqual(candidates.first?.address, "1009 Abbot Kinney Blvd, Venice, CA 90291")
        XCTAssertFalse(candidates.contains { $0.candidateName == "to slow down and enjoy the vibe" })
        XCTAssertFalse(candidates.contains { $0.candidateName == "MEDITERRANEAN" })
    }

    @MainActor
    func testInstagramMenuItemPinLineDoesNotOutrankVenueNamedBeforeAddress() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            俊²的美食日記 📙台北美食 on Instagram: "大安📍IG很少人介紹過的正統義大利餐廳
            這間位於通化夜市巷弄裡低調的十年老店
            「Divino Taipei」我已經回訪三次了
            不但由待過米其林二星的義大利人老闆掌廚

            用餐餐點：

            📌炙烤牛舌｜甜玉米
            📌豬頰肉｜佩可利諾起司｜水管麵
            📌紅蝦塔塔｜濃蝦醬｜粗直麵

            Divino Taipei
            📍：台北大安區安和路二段71巷15號
            🕒：18:00-21:30 （週日、一公休）
            ☎️：02-2732-2552
            #台北美食 #義式餐廳 #台北餐廳 #義大利麵 #大安區美食"
            """,
            sourceURL: "https://www.instagram.com/reel/DWQp2adE9rB/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "Divino Taipei")
        XCTAssertEqual(candidates.first?.address, "台北大安區安和路二段71巷15號")
        XCTAssertFalse(candidates.contains { $0.candidateName == "炙烤牛舌｜甜玉米" })
    }

    @MainActor
    func testInstagramLocatedHandleBeatsGenericOCRTitle() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DXI_znYBvKV/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: nil,
                metadataTitle: """
                Samantha Jacksich | San Diego Foodie on Instagram: "The most iconic dinner spot by the beach in San Diego✨

                @themarineroom is located in La Jolla and known for their stunning ocean views and waves crashing into the windows.

                Located at 📍 1950 Spindrift Dr if you want to check it out 🤩
                """,
                metadataDescription: nil,
                ocrLines: ["LA JOLLA'S MOST ICONIC RESTAURANT"]
            )
        )

        XCTAssertEqual(analysis.placesFound.first?.displayName, "The Marine Room")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "1950 Spindrift Dr")
        XCTAssertTrue(analysis.placesFound.first?.venueHandles.contains("themarineroom") == true)
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "LA JOLLA'S MOST ICONIC RESTAURANT" })
        XCTAssertFalse(analysis.placesFound.first?.evidenceChips.contains { $0.contains("@https://") } == true)
    }

    @MainActor
    func testInstagramWildWondersVenueHandleBeatsGenericOCRHeading() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/wildwonders/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                San Diego weekend idea: @wildwonderssd in Bonsall offers wildlife animal encounters and sanctuary tours.
                📍5712 Via Montellano, Bonsall, CA 92003
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: ["Things to know", "animal encounter experience"]
            )
        )

        XCTAssertEqual(analysis.placesFound.first?.displayName, "Wild Wonders")
        XCTAssertEqual(analysis.placesFound.first?.category, "attraction")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "5712 Via Montellano, Bonsall, CA 92003")
        XCTAssertTrue(analysis.placesFound.first?.venueHandles.contains("wildwonderssd") == true)
        XCTAssertTrue(analysis.regionClues.contains("San Diego"))
        XCTAssertTrue(analysis.regionClues.contains("Bonsall"))
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.localizedCaseInsensitiveContains("Things to know") })
    }

    @MainActor
    func testAddressOnlyHighConfidencePlacesMatchOverridesGenericOCRHeading() async throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            Things to know
            Wildlife animal encounter experience near San Diego.
            📍5712 Via Montellano, Bonsall, CA 92003
            """,
            sourceURL: "https://www.instagram.com/reel/wildwonders-address/"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "Wild Wonders")
        XCTAssertEqual(candidate.address, "5712 Via Montellano, Bonsall, CA 92003")
        XCTAssertEqual(candidate.category, "attraction")
        XCTAssertEqual(candidate.reviewState, "map_match_ready")
        XCTAssertEqual(candidate.hasReliableCoordinates, true)
        XCTAssertFalse(candidates.contains { $0.candidateName.localizedCaseInsensitiveContains("Things to know") })
        XCTAssertTrue(candidate.evidence.contains("Google Places refined match: Wild Wonders"))
    }

    @MainActor
    func testTransitExitClueDoesNotBecomeAddressOnlyPlaceCandidate() {
        let evidence = """
        蘆洲美食 on Instagram: "下班後想吃點甜的
        🚇捷運蘆洲站(2號出口)
        #蘆洲美食 #台北甜點 #reels"
        """
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DY6Kbg6PS3N/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: evidence,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: evidence,
            sourceURL: "https://www.instagram.com/reel/DY6Kbg6PS3N/"
        )

        XCTAssertFalse(SocialPlaceEvidenceScorer.looksLikeAddressLine("🚇捷運蘆洲站(2號出口)"))
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "Address-only place clue" })
        XCTAssertFalse(candidates.contains { $0.candidateName == "Address-only place clue" })
        XCTAssertFalse(candidates.contains { $0.address.contains("捷運蘆洲站") })
    }

    @MainActor
    func testAgentParserMergesNumberedPlaceEvidence() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/spyglass/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                1. The Spectacular Spyglass Treehouse (@artistree_treehouse)
                📍 Occidental, California

                2. The Sonoma Spyglass (@sonomaspyglass)
                📍 Sebastopol, California
                airbnb.com/h/sweet-sonoma-spyglass
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.placesFound.map(\.displayName), [
            "The Spectacular Spyglass Treehouse",
            "The Sonoma Spyglass"
        ])
        XCTAssertEqual(analysis.placesFound.first?.category, "stay")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "Occidental, California")
        XCTAssertTrue(analysis.placesFound.first?.venueHandles.contains("artistree_treehouse") == true)
        XCTAssertTrue(analysis.placesFound[1].venueHandles.contains("sonomaspyglass"))
        XCTAssertTrue(analysis.placesFound[1].bookingLinks.contains("airbnb.com/h/sweet-sonoma-spyglass"))
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.contains("@") })
    }

    @MainActor
    func testAgentParserRejectsCreatorHandleForJWMarriottStay() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/jw/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                Please follow @elisolanooo for more hidden gems.
                This is the JW Marriott Desert Springs in the Coachella Valley Area.
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.placesFound.count, 1)
        XCTAssertEqual(analysis.placesFound.first?.displayName, "JW Marriott Desert Springs")
        XCTAssertEqual(analysis.placesFound.first?.category, "stay")
        XCTAssertEqual(analysis.placesFound.first?.locationClues.first, "Coachella Valley Area")
        XCTAssertTrue(analysis.discardedCandidates.contains { $0.value == "Elisolanooo" && $0.reason.contains("creator handle") })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "Elisolanooo" })
        XCTAssertFalse(analysis.placesFound.first?.venueHandles.contains("elisolanooo") == true)
        XCTAssertTrue(analysis.placesFound.first?.missingInfo.contains("Confirm coordinates") == true)
    }

    @MainActor
    func testCreatorOnlySocialLinkDoesNotBecomePlace() {
        let candidates = SocialPlaceParser().parse(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/creator-only/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                Please follow @travelcreator for daily hidden gems.
                Here are my favorite cozy stays this winter.
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertTrue(candidates.isEmpty)
    }

    @MainActor
    func testInstagramReelCaptionVenueMarkerBeatsSourceAccountProfile() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            城市記憶 LESTER | TANG, CHIH-CHUN (@citiesmemory) • Instagram reel
            citiesmemory on May 21, 2026: "跑了好幾次才終於吃到了這間法式吐司！
            -
            跑了幾次Jo & Dawson的延南洞店，不是號碼牌發完了就是當天賣完了，這次剛好發現了光化門附近的新分店，早早的跑過去，不用等太久終於可以順利吃到。
            -
            👉🏻Jo & Dawson 光化門店
            🍽️07:30-20:00
            📍首爾特別市 鐘路區 淸進洞 70
            -
            #韓國美食 #首爾美食 #法式吐司 #seoul #seoulfood".
            """,
            sourceURL: "https://www.instagram.com/reel/DYmFHrizV3E/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "Jo & Dawson 光化門店")
        XCTAssertEqual(candidates.first?.address, "首爾特別市 鐘路區 淸進洞 70")
        XCTAssertEqual(candidates.first?.category, "food")
        XCTAssertNotEqual(candidates.first?.candidateName, "TANG, CHIH-CHUN")
        XCTAssertFalse(candidates.contains { $0.evidence.joined(separator: " ").contains("Venue handle: @citiesmemory") })
    }

    @MainActor
    func testInstagramReelCaptionWithKoreanAddressCreatesReviewCandidate() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            城市記憶 LESTER | TANG, CHIH-CHUN on Instagram: "吃了四五次以上的超強韓牛！！
            -
            之前朋友說想吃韓牛的時候，我們總是會約在明洞的一片里脊，想不到弘大也有分店而且店內氣氛還更好。
            -
            👉🏻一片里脊 弘大店
            📍首爾特別市 麻浦區 東橋洞 164-23
            🚇弘益大學入口地鐵站
            -
            #韓國美食 #首爾美食 #弘大美食 #韓牛".
            """,
            sourceURL: "https://www.instagram.com/reel/DYJuEzgTy79/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "一片里脊 弘大店")
        XCTAssertEqual(candidates.first?.address, "首爾特別市 麻浦區 東橋洞 164-23")
        XCTAssertEqual(candidates.first?.category, "food")
        XCTAssertNotEqual(candidates.first?.candidateName, "TANG, CHIH-CHUN")
    }

    // MARK: - Instagram reel Thai venue caption (mixed CJK + Thai script)

    /// The exact og:description Instagram returns for
    /// https://www.instagram.com/reel/DZXG6QJTifN/ — a Bangkok 豬雜湯 spot
    /// whose venue name mixes CJK + Thai script and whose 📍 address line is
    /// Thai script ending in "Bangkok 10110泰國". Earlier this degraded to a
    /// whole-caption "unresolved place candidate" with no address because the
    /// inline 👉🏻/📍 markers were not split into lines and the Thai-script
    /// address was not recognized. Stored as a fixture so the exact bytes are
    /// inspectable. See fixtures/social-osint/DZXG6QJTifN_citiesmemory_bangkok.txt
    @MainActor
    private func loadOSINTCaptionFixture(_ name: String) throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-osint", isDirectory: true)
            .appendingPathComponent(name)
        return try String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    func testInstagramReelThaiVenueCaptionExtractsVenueNotSourceOnly() throws {
        let caption = try loadOSINTCaptionFixture("DZXG6QJTifN_citiesmemory_bangkok.txt")
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: caption,
            sourceURL: "https://www.instagram.com/reel/DZXG6QJTifN/"
        )

        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertFalse(candidate.isSourceOnly,
                       "Caption carries a 👉🏻 venue marker + 📍 address; must not degrade to source-only")
        XCTAssertTrue(candidate.candidateName.contains("鄭良明"),
                      "Expected venue name to contain 鄭良明, got: \(candidate.candidateName)")
        XCTAssertFalse(candidate.candidateName.contains("曼谷的夜生活"),
                       "Venue name must be the 👉🏻 marker line, not the whole caption blob")
        let addressText = "\(candidate.address) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(addressText.contains("Ekkamai") || addressText.contains("295") || addressText.contains("Bangkok"),
                      "Expected address evidence to mention Ekkamai/295/Bangkok, got: \(candidate.address)")
        XCTAssertFalse(candidate.address.hasSuffix("-\""),
                       "Address must not keep the trailing caption separator artifact, got: \(candidate.address)")
    }

    @MainActor
    func testVenueMarkerStripsStoreNamePrefixBeforeScoring() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            店名：Jo & Dawson 光化門店
            📍首爾特別市 鐘路區 淸進洞 70
            """,
            sourceURL: "https://www.instagram.com/reel/DYmFHrizV3E/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "Jo & Dawson 光化門店")
        XCTAssertFalse(candidates.first?.candidateName.contains("店名") == true)
    }

    @MainActor
    func testSourceAccountCandidateRejectsInstagramSuffixLookalikeHost() {
        let candidates = SocialPlaceParser().parse(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://notinstagram.com/newcafe.tw/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                新咖啡實驗室 (@newcafe.tw) • Instagram photos and videos
                台北 coffee lab
                @newcafe.tw
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertTrue(candidates.isEmpty)
    }

    @MainActor
    func testProfileResolverUsesMetadataDisplayNameBeforeRawHandle() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            新咖啡實驗室 (@newcafe.tw) • Instagram photos and videos
            台北 coffee lab
            @newcafe.tw
            """,
            sourceURL: "https://www.instagram.com/newcafe.tw/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "新咖啡實驗室")
        XCTAssertTrue(candidates.first?.evidence.joined(separator: " ").contains("Resolved public profile metadata") == true)
    }

    @MainActor
    func testHandleOnlySocialCandidateStaysReviewOnlyWithoutFakeCoordinates() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidates(
            fromEvidenceText: """
            staying at @ulamanbali
            bamboo resort in Bali
            """,
            sourceURL: "https://www.instagram.com/reel/example/"
        )

        let candidate = candidates.first
        XCTAssertEqual(candidate?.candidateName, "Ulaman Bali")
        XCTAssertNil(candidate?.latitude)
        XCTAssertNil(candidate?.longitude)
        XCTAssertEqual(candidate?.hasReliableCoordinates, false)
        XCTAssertTrue(candidate?.missingInfo.contains("Confirm coordinates") == true)
        XCTAssertTrue(candidate?.evidence.joined(separator: " ").contains("Evidence tier: weakCandidate") == true)
    }

    @MainActor
    func testInstagramCoffeeShopListTreatsHandlesAsPlaceCluesNotCaptionLabels() {
        let service = SocialLinkReviewCandidateService()
        let evidenceText = """
        Teresa | LA & OC Lifestyle • Travel Creator on Instagram: "The coffee shops in Los Angeles County I always end up returning to ☕️

        @theboyandthebearco @stereoscopecoffee @musocoffeela
        → best for coffee quality

        @elorea @archives.ofus
        → unique coffee experiences

        @fasttimescoffee @est.today.cafe
        → atmosphere & aesthetic

        @moducafe
        → desserts worth it

        Which one would you go to first?

        #losangeles #hiddengem #coffeeshop #coffeeislife #lacoffee".
        """

        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: evidenceText,
            sourceURL: "https://www.instagram.com/reel/DYsbskQyclc/"
        )

        let names = candidates.map(\.candidateName)
        XCTAssertTrue(names.contains("Fasttimescoffee"))
        XCTAssertTrue(names.contains("Theboyandthebearco"))
        XCTAssertTrue(names.contains("Stereoscopecoffee"))
        XCTAssertTrue(names.contains("Musocoffee La"))
        XCTAssertTrue(names.contains("Elorea"))
        XCTAssertTrue(names.contains("Archives Ofus"))
        XCTAssertTrue(names.contains("Est Today Cafe"))
        XCTAssertTrue(names.contains("Moducafe"))
        XCTAssertFalse(names.contains("unique coffee experiences"))
        XCTAssertFalse(names.contains("MY FAVORITE"))
        XCTAssertFalse(names.contains("Teresa"))
        XCTAssertTrue(candidates.allSatisfy { $0.latitude == nil && $0.longitude == nil })
        XCTAssertTrue(candidates.first { $0.candidateName == "Fasttimescoffee" }?.evidence.joined(separator: " ").contains("Venue handle: @fasttimescoffee") == true)
    }

    @MainActor
    func testInstagramCoffeeShopListProducesSourceLevelUnderstanding() {
        let evidenceText = """
        Teresa | LA & OC Lifestyle • Travel Creator on Instagram: "The coffee shops in Los Angeles County I always end up returning to ☕️

        @theboyandthebearco @stereoscopecoffee @musocoffeela
        → best for coffee quality

        @elorea @archives.ofus
        → unique coffee experiences

        @fasttimescoffee @est.today.cafe
        → atmosphere & aesthetic

        @moducafe
        → desserts worth it

        Which one would you go to first?

        #losangeles #hiddengem #coffeeshop #coffeeislife #lacoffee".
        """

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DYsbskQyclc/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: evidenceText,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.sourceType, .multiPlaceList)
        XCTAssertEqual(analysis.sourceIntent, .multiPlaceList)
        XCTAssertTrue(analysis.isPlaceBearing)
        XCTAssertEqual(analysis.topic, "coffee shops in Los Angeles County")
        XCTAssertTrue(analysis.sourceSummary.contains("multi-place list"))
        XCTAssertTrue(analysis.regionClues.contains("Los Angeles County"))
        XCTAssertEqual(analysis.groups.map(\.label), [
            "best for coffee quality",
            "unique coffee experiences",
            "atmosphere & aesthetic",
            "desserts worth it"
        ])
        XCTAssertEqual(analysis.groups[0].venueHandles, ["theboyandthebearco", "stereoscopecoffee", "musocoffeela"])
        XCTAssertEqual(analysis.groups[1].venueHandles, ["elorea", "archives.ofus"])
        XCTAssertEqual(analysis.groups[2].venueHandles, ["fasttimescoffee", "est.today.cafe"])
        XCTAssertEqual(analysis.groups[3].venueHandles, ["moducafe"])
        XCTAssertEqual(analysis.placesFound.count, 8)
        XCTAssertTrue(analysis.placesFound.allSatisfy { $0.locationClues.isEmpty })
        XCTAssertTrue(analysis.placesFound.first { $0.displayName == "Fasttimescoffee" }?.evidenceChips.contains("Category clue: Source group: atmosphere & aesthetic") == true)
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "unique coffee experiences" })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "MY FAVORITE" })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "Teresa" })
        XCTAssertTrue(analysis.nextBestAction.contains("enrich selected venue clues"))
    }

    @MainActor
    func testTikTokSourceAdapterTreatsListOcrAsBoundedRecoveryContract() throws {
        let fixture = try loadTikTokSourceFixture("tiktok-tainan-ice-list.json")
        let result = TikTokSourceAdapter().analyze(fixture.input)

        XCTAssertEqual(result.sourceIntent, fixture.expected.sourceIntent)
        XCTAssertEqual(result.region, fixture.expected.region)
        XCTAssertEqual(result.topic, fixture.expected.topic)
        XCTAssertEqual(result.placesFound, fixture.expected.placesFound)
        XCTAssertEqual(result.needsRecovery, fixture.expected.needsRecovery)
        XCTAssertEqual(result.resolverDecision, fixture.expected.resolverDecision)
        XCTAssertTrue(result.recoveryStrategies.contains(.listMode))
        XCTAssertTrue(result.recoveryStrategies.contains(.ocrExtraction))
        XCTAssertTrue(result.recoveryStrategies.contains(.publicSearchRecovery))
    }

    @MainActor
    func testDouyinFoodListProducesMultiPlaceSourceUnderstanding() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://v.douyin.com/buUywZoMiLw/",
                resolvedURL: "https://www.iesdouyin.com/share/video/buUywZoMiLw/",
                sharedTitle: nil,
                sharedText: douyinFoodListFixture,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        let names = analysis.placesFound.map(\.displayName)
        XCTAssertEqual(analysis.sourceType, .multiPlaceList)
        XCTAssertEqual(analysis.sourceIntent, .multiPlaceList)
        XCTAssertTrue(analysis.isPlaceBearing)
        XCTAssertTrue(names.contains("Brothers and Cousins Tacos"))
        XCTAssertTrue(names.contains("Artisanal Goods"))
        XCTAssertTrue(names.contains("Ruen Pair"))
        XCTAssertTrue(names.contains("小食代川菜"))
        XCTAssertTrue(names.contains("Ipoh Kopitiam 怡保茶餐厅"))
        XCTAssertTrue(names.contains("Läderach"))
        XCTAssertTrue(names.contains("Potato Corner"))
        XCTAssertTrue(analysis.regionClues.contains("LA"))
        XCTAssertTrue(analysis.regionClues.contains("洛杉矶"))
        XCTAssertTrue(analysis.regionClues.contains { $0.localizedCaseInsensitiveContains("Thai Town") })
    }

    @MainActor
    func testDouyinFoodListCreatesReviewCandidatesWithoutFakeCoordinates() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: douyinFoodListFixture,
            sourceURL: "https://v.douyin.com/buUywZoMiLw/"
        )

        let names = candidates.map(\.candidateName)
        XCTAssertGreaterThan(candidates.count, 1)
        XCTAssertFalse(candidates.contains { $0.isSourceOnly })
        XCTAssertTrue(names.contains("Brothers and Cousins Tacos"))
        XCTAssertTrue(names.contains("Artisanal Goods"))
        XCTAssertTrue(names.contains("Ruen Pair"))
        XCTAssertTrue(names.contains("小食代川菜"))
        XCTAssertTrue(names.contains("Ipoh Kopitiam 怡保茶餐厅"))
        XCTAssertTrue(names.contains("Läderach"))
        XCTAssertTrue(names.contains("Potato Corner"))
        XCTAssertTrue(candidates.allSatisfy { $0.latitude == nil && $0.longitude == nil })
        XCTAssertTrue(candidates.allSatisfy { $0.address.isEmpty })
        XCTAssertTrue(candidates.allSatisfy { !$0.hasReliableCoordinates })
        XCTAssertFalse(names.contains("可颂很好吃"))
        XCTAssertFalse(names.contains("巧克力 推荐草莓味"))
        XCTAssertFalse(names.contains("已经开到上海咯"))
    }

    @MainActor
    func testDouyinNoisyAggregateShareStaysMultiPlaceSourceOnly() {
        let noisyShareText = """
        9.41 复制打开抖音，看看【金贵七七（环游中国版）的作品】五一大家不要放过武汉！三刷武汉后从20+家美食里筛...
        https://v.douyin.com/1GiTQ8dM5U8/
        05/20 JIi:/ f@o.Qk :9pm
        """
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://v.douyin.com/1GiTQ8dM5U8/",
                resolvedURL: "https://www.iesdouyin.com/share/video/7628919504407399680/",
                sharedTitle: nil,
                sharedText: noisyShareText,
                metadataTitle: "抖音",
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.sourceType, .multiPlaceList)
        XCTAssertEqual(analysis.sourceIntent, .multiPlaceList)
        XCTAssertEqual(analysis.resolverDecision.kind, .multiPlaceList)
        XCTAssertTrue(analysis.isPlaceBearing)
        XCTAssertTrue(analysis.placesFound.isEmpty)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.listMode))
        XCTAssertTrue(analysis.regionClues.contains("武汉") || analysis.regionClues.contains("武漢"))
    }

    @MainActor
    func testDouyinNoisyAggregateShareDoesNotInventRestaurantCoordinates() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            9.41 复制打开抖音，看看【金贵七七（环游中国版）的作品】五一大家不要放过武汉！三刷武汉后从20+家美食里筛...
            https://v.douyin.com/1GiTQ8dM5U8/
            05/20 JIi:/ f@o.Qk :9pm
            """,
            sourceURL: "https://v.douyin.com/1GiTQ8dM5U8/"
        )

        let candidate = try! XCTUnwrap(candidates.first)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidate.reviewState, "unresolved_place_candidate")
        XCTAssertEqual(candidate.latitude, nil)
        XCTAssertEqual(candidate.longitude, nil)
        XCTAssertTrue(candidate.address.isEmpty)
        XCTAssertFalse(candidate.hasReliableCoordinates)
        XCTAssertTrue(candidate.missingInfo.contains("Verified address"))
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.decision == .multiPlaceList)
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.requiredEvidence.contains("Map/place match") == true)
    }

    @MainActor
    func testInstagramCarouselWithPMarkersDoesNotTriggerDouyinListParser() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/not-douyin/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                MY FAVORITE LA food carousel
                P1 best for coffee quality
                P2 atmosphere and aesthetic
                P3 desserts worth it
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        let names = analysis.placesFound.map(\.displayName)
        XCTAssertFalse(names.contains("best for coffee quality"))
        XCTAssertFalse(names.contains("atmosphere and aesthetic"))
        XCTAssertFalse(names.contains("desserts worth it"))
        XCTAssertFalse(names.contains("MY FAVORITE LA food carousel"))
    }

    @MainActor
    func testDouyinCuisinePrefixKeepsFollowingVenueName() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.iesdouyin.com/share/note/example/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: """
                抖音图文：LA food list
                P2 泰国菜 Palms Thai 在 Thai Town
                P3 可颂很好吃
                """,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        let names = analysis.placesFound.map(\.displayName)
        XCTAssertTrue(names.contains("Palms Thai"))
        XCTAssertFalse(names.contains("泰国菜"))
        XCTAssertFalse(names.contains("可颂很好吃"))
    }

    @MainActor
    func testRestaurantRecommendationWithoutVenueBecomesPlaceBearingIntent() {
        let evidenceText = """
        Talia on Instagram: "This is one of my absolutely favorite restaurants in LA.
        Save this for a slow dinner night."
        """

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DW2ZpyADbZ6/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: evidenceText,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.sourceType, .sourceOnly)
        XCTAssertEqual(analysis.sourceIntent, .restaurantRecommendation)
        XCTAssertTrue(analysis.isPlaceBearing)
        XCTAssertTrue(analysis.placesFound.isEmpty)
        XCTAssertEqual(analysis.topic, "restaurants in LA")
        XCTAssertTrue(analysis.regionClues.contains("LA"))
        XCTAssertEqual(analysis.understanding.sourceType, .singlePlaceRecommendation)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.publicSearchRecovery))
        XCTAssertFalse(analysis.recoveryStrategies.contains(.directParse))
        XCTAssertEqual(analysis.resolverDecision.kind, .pendingCandidate)
        XCTAssertTrue(analysis.resolverDecision.shouldRunPublicSearch)
        XCTAssertFalse(analysis.resolverDecision.allowsDirectSave)
        XCTAssertTrue(analysis.resolverDecision.requiredEvidence.contains("Public corroboration"))
        XCTAssertTrue(analysis.nextBestAction.contains("source recovery search"))
    }

    @MainActor
    func testMultiHandleListUnderstandingUsesListModeAndHandleResolver() {
        let evidenceText = """
        @theboyandthebearco @stereoscopecoffee @musocoffeela
        → best for coffee quality

        @elorea @archives.ofus
        → unique coffee experiences
        """

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DYsbskQyclc/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: evidenceText,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.understanding.sourceType, .multiPlaceList)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.listMode))
        XCTAssertTrue(analysis.recoveryStrategies.contains(.handleResolver))
        XCTAssertTrue(analysis.recoveryStrategies.contains(.publicSearchRecovery))
        XCTAssertEqual(analysis.resolverDecision.kind, .multiPlaceList)
        XCTAssertTrue(analysis.resolverDecision.shouldRunPublicSearch)
        XCTAssertFalse(analysis.resolverDecision.allowsDirectSave)
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "best for coffee quality" })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName == "unique coffee experiences" })
    }

    @MainActor
    func testVagueLifestyleCaptionAsksForEvidenceAndSourceReceipt() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/vague/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: "slow down and enjoy the vibe",
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.understanding.sourceType, .vagueLifestyleCaption)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.askForMoreEvidence))
        XCTAssertEqual(analysis.understanding.evidenceTier, .sourceOnly)
        XCTAssertEqual(analysis.resolverDecision.kind, .reject)
        XCTAssertFalse(analysis.resolverDecision.shouldRunPublicSearch)
        XCTAssertTrue(analysis.placesFound.isEmpty)
    }

    @MainActor
    func testMapShareUnderstandingRoutesToMapResolution() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://maps.app.goo.gl/abc123",
                resolvedURL: nil,
                sharedTitle: "Google Maps",
                sharedText: nil,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.understanding.sourceType, .mapShare)
        XCTAssertEqual(analysis.primaryRecoveryStrategy, .mapLinkResolution)
        XCTAssertEqual(analysis.resolverDecision.kind, .pendingCandidate)
        XCTAssertFalse(analysis.resolverDecision.allowsDirectSave)
        XCTAssertTrue(analysis.resolverDecision.requiredEvidence.contains("Structured map resolution"))
        XCTAssertFalse(analysis.recoveryStrategies.contains(.publicSearchRecovery))
    }

    @MainActor
    func testBookingLinkUnderstandingRoutesToBookingResolution() {
        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.opentable.com/r/example-restaurant",
                resolvedURL: nil,
                sharedTitle: "Reserve Example Restaurant",
                sharedText: "Book a table for dinner",
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.understanding.sourceType, .bookingOrReservation)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.bookingLinkResolution))
        XCTAssertEqual(analysis.resolverDecision.kind, .pendingCandidate)
        XCTAssertTrue(analysis.resolverDecision.requiredEvidence.contains("Map/place match"))
        XCTAssertTrue(analysis.recoveryStrategies.contains(.publicSearchRecovery))
    }

    @MainActor
    func testCreatorOnlyHandleDoesNotBecomePlaceBearingSource() {
        let evidenceText = "Please follow @travelcreator for daily hidden gems."

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/creator-only/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: evidenceText,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertEqual(analysis.sourceIntent, .creatorOnly)
        XCTAssertEqual(analysis.understanding.sourceType, .creatorSourceOnly)
        XCTAssertTrue(analysis.recoveryStrategies.contains(.sourceOnlyReceipt))
        XCTAssertFalse(analysis.recoveryStrategies.contains(.handleResolver))
        XCTAssertFalse(analysis.isPlaceBearing)
        XCTAssertEqual(analysis.resolverDecision.kind, .sourceOnly)
        XCTAssertFalse(analysis.resolverDecision.shouldRunPublicSearch)
        XCTAssertTrue(analysis.placesFound.isEmpty)
    }

    @MainActor
    func testOCRRejectsGenericCoffeeListLabelsAndFavoriteHeader() {
        let candidates = SocialPlaceParser().parse(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://www.instagram.com/reel/DYsbskQyclc/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: nil,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: ["MY FAVORITE", "unique coffee experiences"]
            )
        )

        XCTAssertTrue(candidates.isEmpty)
    }

    @MainActor
    func testInstagramActivityVenueMarkerWithNextLineAddressCreatesReviewCandidate() {
        let service = SocialLinkReviewCandidateService()
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            Bitter Root Pottery on Instagram: "📍Bitter Root Pottery Baroque Location
            7461 Beverly Blvd (Penthouse) LA, CA 90036

            For bookings ➡️ www.bitterrootpottery.com"
            """,
            sourceURL: "https://www.instagram.com/reel/DXxN8ENyfIe/"
        )

        let candidate = candidates.first
        XCTAssertEqual(candidate?.candidateName, "Bitter Root Pottery Baroque Location")
        XCTAssertEqual(candidate?.address, "7461 Beverly Blvd (Penthouse) LA, CA 90036")
        XCTAssertEqual(candidate?.category, "attraction")
        XCTAssertEqual(candidate?.isSourceOnly, false)
        XCTAssertNil(candidate?.latitude)
        XCTAssertNil(candidate?.longitude)
        XCTAssertTrue(candidate?.evidence.joined(separator: " ").contains("Booking link: www.bitterrootpottery.com") == true)
        XCTAssertFalse(candidates.contains { $0.candidateName == "Bitter Root Pottery" })
    }

    @MainActor
    func testInstagramShopAndLocationMarkersCreateReviewCandidate() {
        let service = SocialLinkReviewCandidateService()
        let sourceURL = "https://www.instagram.com/reel/DYMZ575zYYQ/"
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            辰辰🌱卉卉🤤台北｜新北｜ 美食分享🍗Jun Chen Ye (@b.p.food_) • Instagram reel
            b.p.food_ on May 11, 2026: "🔥在台北終於吃到好吃到升天的的雞肉飯了
            🔸雞肉飯$65 都是用整塊的無骨雞下去製作
            鮮嫩又多汁一定要半熟蛋
            🏡店名：上好雞肉
            📮地點：新北市中和區民治街8巷1號
            ⏱️時間：11:00-14:00 16:30-18:30（六日公休）"
            """,
            sourceURL: sourceURL
        )

        XCTAssertEqual(candidates.count, 1)
        let candidate = candidates[0]
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertEqual(candidate.candidateName, "上好雞肉")
        XCTAssertEqual(candidate.address, "新北市中和區民治街8巷1號")
        XCTAssertTrue(candidate.evidence.joined(separator: " ").contains("Source URL: \(sourceURL)"))
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
    }

    @MainActor
    func testURLOnlyInstagramReelProducesSourceOnlyEvidenceDebugCandidate() {
        let service = SocialLinkReviewCandidateService()
        let sourceURL = "https://www.instagram.com/reel/DYsourceOnly/"

        let candidates = service.reviewCandidatesOrSourceOnly(fromEvidenceText: "", sourceURL: sourceURL)

        XCTAssertEqual(candidates.count, 1)
        let candidate = candidates[0]
        XCTAssertTrue(candidate.isSourceOnly)
        XCTAssertEqual(candidate.candidateName, "Instagram reel")
        XCTAssertEqual(candidate.sourceURL, sourceURL)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Source URL: \(sourceURL)") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.attempts.contains("Checked public metadata/caption text for explicit place names") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.attempts.contains("Did not use logged-in social scraping") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.attempts.contains("Prepared public web search fallback queries for source-only recovery") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.missingFields.contains("Verified place name") == true)
        XCTAssertEqual(candidate.evidenceDiagnostic?.suggestedSearchQueries?.first, "instagram reel DYsourceOnly place")
        XCTAssertTrue(candidate.evidence.contains("Suggested public search: instagram reel DYsourceOnly place"))
        XCTAssertEqual(candidate.evidenceDiagnostic?.nextBestClue, "Run the suggested public searches, or share a caption, screenshot/OCR frame, map link, or visible venue handle.")
        XCTAssertTrue(candidate.missingInfo.contains("Verified place name"))
        XCTAssertEqual(candidate.evidenceDiagnostic?.recoveryPlan?.decision, .sourceOnly)
        XCTAssertEqual(candidate.evidenceDiagnostic?.recoveryPlan?.allowsDirectSave, false)
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.evidenceAtoms.contains("readable_text: none") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.queriesToTry.contains("instagram reel DYsourceOnly place") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.rejectedEvidence?.contains { $0.reason.contains("not promoted to venue") } == true)
    }

    @MainActor
    func testPlausiblePlaceNameInSearchQueryBecomesUnresolvedCandidate() {
        let service = SocialLinkReviewCandidateService()
        let sourceURL = "https://www.instagram.com/reel/DYtokyoPasta/"

        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "東京家庭義大利麵 士林店 台北 Taipei 士林站",
            sourceURL: sourceURL
        )

        XCTAssertEqual(candidates.count, 1)
        let candidate = candidates[0]
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertEqual(candidate.reviewState, "unresolved_place_candidate")
        XCTAssertEqual(candidate.candidateName, "東京家庭義大利麵 士林店")
        XCTAssertEqual(candidate.address, "")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.missingInfo.contains("Verified address"))
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
        XCTAssertFalse(candidate.missingInfo.contains("Verified place name"))
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Candidate place name: 東京家庭義大利麵 士林店") == true)
        XCTAssertEqual(candidate.evidenceDiagnostic?.statusLabel, "Review candidate")
    }

    @MainActor
    func testPlaceBearingInstagramMetadataCreatesWeakReviewCandidateInsteadOfSourceOnly() {
        let service = SocialLinkReviewCandidateService()
        let sourceURL = "https://www.instagram.com/reel/DW2ZpyADbZ6/?igsh=tracking"
        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            Talia on Instagram: "This is one of my absolutely favorite restaurants in LA.
            Save this for a slow dinner night."
            """,
            sourceURL: sourceURL
        )

        XCTAssertEqual(candidates.count, 1)
        let candidate = candidates[0]
        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertEqual(candidate.reviewState, "place_bearing_source")
        XCTAssertEqual(candidate.candidateName, "LA restaurant recommendation clue")
        XCTAssertEqual(candidate.category, "food")
        XCTAssertEqual(candidate.confidence, 0.35)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertTrue(candidate.missingInfo.contains("Exact restaurant name"))
        XCTAssertTrue(candidate.missingInfo.contains("Verified address"))
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains(where: { $0.contains("Place-bearing source") }) == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Source intent: restaurantRecommendation") == true)
        XCTAssertEqual(candidate.evidenceDiagnostic?.statusLabel, "Possible place")
        XCTAssertEqual(candidate.evidenceDiagnostic?.primaryActionLabel, "Review options")
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains("Resolver decision: pendingCandidate") == true)
        XCTAssertEqual(candidate.evidenceDiagnostic?.suggestedSearchQueries?.first, "\"DW2ZpyADbZ6\" restaurant LA")
        XCTAssertFalse(candidate.evidenceDiagnostic?.suggestedSearchQueries?.joined(separator: " ").contains("igsh") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.nextBestClue.contains("source recovery search") == true)
        XCTAssertEqual(candidate.evidenceDiagnostic?.recoveryPlan?.decision, .pendingCandidate)
        XCTAssertEqual(candidate.evidenceDiagnostic?.recoveryPlan?.allowsDirectSave, false)
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.requiredEvidence.contains("Public corroboration") == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.recoveryPlan?.blockedResultHints.contains { $0.contains("creator profile") } == true)
        XCTAssertTrue(candidate.evidenceDiagnostic?.rejectedEvidence?.contains { $0.value.contains("tracking") } == true)
    }

    @MainActor
    func testURLOnlyInstagramReelSearchPlanRemovesTrackingQuery() {
        let service = SocialLinkReviewCandidateService()
        let sourceURL = "https://www.instagram.com/reel/DWmzyodgbuv/?igsh=tracking"

        let candidate = service.reviewCandidatesOrSourceOnly(fromEvidenceText: "", sourceURL: sourceURL)[0]

        XCTAssertEqual(candidate.evidenceDiagnostic?.suggestedSearchQueries, [
            "instagram reel DWmzyodgbuv place",
            "DWmzyodgbuv restaurant venue",
            "\"https://www.instagram.com/reel/DWmzyodgbuv/\""
        ])
    }

    @MainActor
    func testURLOnlyInstagramPostRunsPublicRecoveryLikeShareExtension() async throws {
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search,
            captionVenueExtractor: nil
        )
        let sourceURL = "https://www.instagram.com/p/DZw2oh1AYZy/"

        let candidates = try await service.recoverReviewCandidates(fromEvidenceText: "", sourceURL: sourceURL)
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertTrue(search.queries.contains { $0.contains("DZw2oh1AYZy") },
                      "URL-only app imports should run recovery from the Instagram shortcode, got: \(search.queries)")
        XCTAssertFalse(candidate.isSourceOnly,
                       "A URL-only Instagram post with public mirrored evidence should become a Review Candidate, matching the richer iMessage/share-extension path")
        XCTAssertEqual(candidate.candidateName, "最近冰品店都陸續推出 真的愛慘 🍑")
        XCTAssertEqual(candidate.address, "台北市大安區麗水街7巷11號")
        XCTAssertEqual(candidate.sourceURL, sourceURL)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertEqual(candidate.reviewState, "source_recovered_candidate")
        XCTAssertTrue(candidate.evidenceDiagnostic?.found.contains { $0.contains("Recovered venue candidate") } == true)
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
    }

    @MainActor
    func testCaptionVenueWithoutVerifiedAddressStaysReviewCandidateWithoutCoordinates() {
        let service = SocialLinkReviewCandidateService()

        let candidates = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: """
            New brunch spot: Garden Table Cafe
            Save this cozy patio for next weekend.
            """,
            sourceURL: "https://www.instagram.com/reel/venue-no-address/"
        )

        let candidate = candidates.first
        XCTAssertEqual(candidate?.candidateName, "Garden Table Cafe")
        XCTAssertEqual(candidate?.address, "")
        XCTAssertNil(candidate?.latitude)
        XCTAssertNil(candidate?.longitude)
        XCTAssertEqual(candidate?.isSourceOnly, false)
        XCTAssertTrue(candidate?.missingInfo.contains("Confirm address") == true)
        XCTAssertTrue(candidate?.missingInfo.contains("Confirm coordinates") == true)
        XCTAssertTrue(candidate?.evidenceDiagnostic?.found.contains("Candidate place name: Garden Table Cafe") == true)
        XCTAssertTrue(candidate?.evidenceDiagnostic?.missingFields.contains("Verified address") == true)
    }

    @MainActor
    func testSaveMemoryRecordPreservesEvidenceDiagnosticForSourceOnlyClues() throws {
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: ["Source URL: https://www.instagram.com/reel/DYsourceOnly/"],
            attempts: ["Checked public metadata/caption text for explicit place names"],
            missingFields: ["Verified place name", "Verified address", "Verified coordinates"],
            nextBestClue: "Share a caption, screenshot/OCR frame, map link, or visible venue handle for this Reel."
        )
        let record = SaveMemoryRecord(
            state: .sourceOnly,
            sourceURL: "https://www.instagram.com/reel/DYsourceOnly/",
            title: "Instagram reel",
            evidence: diagnostic.found + diagnostic.attempts,
            evidenceDiagnostic: diagnostic
        )

        let encoded = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(SaveMemoryRecord.self, from: encoded)

        XCTAssertEqual(decoded.state, .sourceOnly)
        XCTAssertEqual(decoded.evidenceDiagnostic?.found.first, diagnostic.found.first)
        XCTAssertEqual(decoded.evidenceDiagnostic?.missingFields, diagnostic.missingFields)
        XCTAssertEqual(decoded.evidenceDiagnostic?.nextBestClue, diagnostic.nextBestClue)
    }

    @MainActor
    func testSaveCardPlaceDecodesOldRecordsWithoutStructuredHighlights() throws {
        let json = """
        {
          "name": "Garden Table Cafe",
          "address": "Taipei",
          "status": "review_candidate",
          "confidence": 0.7,
          "proofLevel": "source_link",
          "evidence": ["Source URL: https://www.instagram.com/reel/old/"],
          "missingInfo": ["Confirm coordinates"]
        }
        """.data(using: .utf8)!

        let place = try JSONDecoder().decode(SaveCardPlace.self, from: json)

        XCTAssertEqual(place.name, "Garden Table Cafe")
        XCTAssertTrue(place.placeHighlights.isEmpty)
        XCTAssertTrue(place.recommendedItems.isEmpty)
        XCTAssertTrue(place.vibeTags.isEmpty)
        XCTAssertTrue(place.accessNotes.isEmpty)
        XCTAssertNil(place.sourceHandle)
    }

    @MainActor
    func testEvidenceDiagnosticDecodesOldRecordsWithoutSearchQueries() throws {
        let json = """
        {
          "found": ["Source URL: https://www.instagram.com/reel/old/"],
          "attempts": ["Checked public metadata/caption text for explicit place names"],
          "missingFields": ["Verified place name"],
          "nextBestClue": "Share a caption"
        }
        """.data(using: .utf8)!

        let diagnostic = try JSONDecoder().decode(SocialPlaceEvidenceDiagnostic.self, from: json)

        XCTAssertNil(diagnostic.suggestedSearchQueries)
        XCTAssertNil(diagnostic.recoveryPlan)
        XCTAssertNil(diagnostic.rejectedEvidence)
        XCTAssertEqual(diagnostic.found.first, "Source URL: https://www.instagram.com/reel/old/")
    }

    @MainActor
    func testSaveSourceOnlyCreatesEvidenceDiagnosticInsteadOfBareBookmark() throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("save-memory-records.json")
        let service = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let record = try service.saveSourceOnly(
            url: URL(string: "https://www.instagram.com/reel/DYfallback/")!,
            note: "Creator post saved before parser evidence arrived"
        )

        XCTAssertEqual(record.state, .sourceOnly)
        XCTAssertEqual(record.title, "Instagram reel")
        XCTAssertTrue(record.evidenceDiagnostic?.found.contains("Source URL: https://www.instagram.com/reel/DYfallback/") == true)
        XCTAssertTrue(record.evidenceDiagnostic?.found.contains("Shared text/caption was present but did not contain a verified place candidate") == true)
        XCTAssertTrue(record.evidenceDiagnostic?.missingFields.contains("Verified place name") == true)
        XCTAssertEqual(record.evidenceDiagnostic?.suggestedSearchQueries?.first, "instagram reel DYfallback place")
        XCTAssertEqual(record.evidenceDiagnostic?.nextBestClue, "Run the suggested public searches, or share a caption, screenshot/OCR frame, map link, or visible venue handle.")
        XCTAssertEqual(record.evidenceDiagnostic?.statusLabel, "Saved for later")
        XCTAssertEqual(record.evidenceDiagnostic?.primaryActionLabel, "Add details")
        XCTAssertEqual(record.evidenceDiagnostic?.canSaveAsMapStamp, false)
        XCTAssertEqual(record.evidenceDiagnostic?.recoveryPlan?.decision, .sourceOnly)
        XCTAssertEqual(record.evidenceDiagnostic?.recoveryPlan?.allowsDirectSave, false)
        XCTAssertTrue(record.evidenceDiagnostic?.recoveryPlan?.evidenceAtoms.contains("shared_note: present") == true)
        XCTAssertTrue(record.evidenceDiagnostic?.rejectedEvidence?.contains { $0.value == "source-only link" } == true)
    }

    @MainActor
    func testSaveLocalVaultRestoresConfirmedPlaceWithMapMetadata() throws {
        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("save-memory-records.json")
        let service = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let place = Place(
            id: UUID(),
            name: "Utopia Euro Caffe",
            address: "2489 Park Ave, Tustin, CA",
            latitude: 33.7032,
            longitude: -117.8271,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: 4.7,
            note: "Saved before backend sync finished.",
            sourceUrl: "https://maps.app.goo.gl/example",
            sourcePlatform: .googleMaps,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        _ = try service.saveConfirmedPlace(place)
        let restored = try service.confirmedPlaces()

        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.name, "Utopia Euro Caffe")
        XCTAssertEqual(restored.first?.category, .cafe)
        XCTAssertEqual(restored.first?.latitude, 33.7032)
        XCTAssertEqual(restored.first?.longitude, -117.8271)
        XCTAssertEqual(restored.first?.rating, 4.7)
    }

    @MainActor
    func testSaveLocalVaultIgnoresLegacyConfirmedRecordsWithoutCoordinates() throws {
        let vaultDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: vaultDirectory, withIntermediateDirectories: true)
        let vaultURL = vaultDirectory.appendingPathComponent("save-memory-records.json")
        let legacyJSON = """
        [{
          "id": "00000000-0000-0000-0000-000000000001",
          "state": "confirmed_place",
          "title": "Legacy Cafe",
          "placeName": "Legacy Cafe",
          "address": "123 Main St",
          "evidence": [],
          "placeHighlights": [],
          "recommendedItems": [],
          "vibeTags": [],
          "accessNotes": [],
          "createdAt": "2026-05-31T00:00:00Z"
        }]
        """.data(using: .utf8)!
        try legacyJSON.write(to: vaultURL)
        let service = SaveLocalVaultService(overrideVaultURL: vaultURL)

        XCTAssertEqual(try service.recentRecords().count, 1)
        XCTAssertEqual(try service.confirmedPlaces(), [])
    }

    @MainActor
    func testEvidenceDiagnosticPromotesToMapMatchReadyAfterRefinement() async {
        let google = StubGooglePlacesService()
        let service = SocialLinkReviewCandidateService(googlePlacesService: google)
        let candidate = PendingReviewCandidate(
            candidateName: "Known Cafe",
            address: "",
            category: "cafe",
            sourceURL: "https://example.com/known-cafe",
            sourceText: "Known Cafe",
            evidence: ["Evidence tier: likely"],
            confidence: 0.6,
            missingInfo: [],
            savedAt: Date(),
            evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                found: ["Source URL: https://example.com/known-cafe", "Candidate place name: Known Cafe"],
                attempts: ["Checked public metadata/caption text for explicit place names"],
                missingFields: ["Verified coordinates"],
                nextBestClue: "Confirm coordinates or choose a Google Places match before saving this as a Map Stamp."
            )
        )

        let refined = await service.refineCandidate(candidate)

        XCTAssertEqual(refined.evidenceDiagnostic?.statusLabel, "Ready to save")
        XCTAssertEqual(refined.evidenceDiagnostic?.primaryActionLabel, "Save place")
        XCTAssertEqual(refined.evidenceDiagnostic?.canSaveAsMapStamp, true)
    }

    @MainActor
    func testPlacesRefineRanksAcceptableMatchInsteadOfFirstResult() async {
        let google = StubGooglePlacesService()
        let service = SocialLinkReviewCandidateService(googlePlacesService: google)
        let candidate = PendingReviewCandidate(
            candidateName: "Known Cafe",
            address: "123 Known Street",
            category: "cafe",
            latitude: nil,
            longitude: nil,
            sourceURL: "https://example.com/known-cafe",
            sourceText: "Known Cafe at 123 Known Street",
            evidence: ["Evidence tier: likely"],
            confidence: 0.6,
            missingInfo: [],
            savedAt: Date(),
            evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                found: ["Source URL: https://example.com/known-cafe", "Candidate place name: Known Cafe"],
                attempts: ["Checked public metadata/caption text for explicit place names"],
                missingFields: ["Verified coordinates"],
                nextBestClue: "Confirm coordinates or choose a Google Places match before saving this as a Map Stamp."
            )
        )
        let refined = await service.refineCandidate(candidate)

        XCTAssertEqual(refined.candidateName, "Known Cafe")
        XCTAssertEqual(refined.address, "123 Known Street")
        XCTAssertEqual(refined.latitude, 24.2)
        XCTAssertEqual(refined.longitude, 120.7)
        XCTAssertTrue(refined.evidence.contains("Google Places refined match: Known Cafe"))
        XCTAssertTrue(refined.evidenceDiagnostic?.found.contains("Google Places match: Known Cafe") == true)
        XCTAssertTrue(refined.evidenceDiagnostic?.found.contains("Verified coordinates: 24.2, 120.7") == true)
        XCTAssertFalse(refined.evidenceDiagnostic?.missingFields.contains("Verified coordinates") == true)
        XCTAssertEqual(refined.evidenceDiagnostic?.nextBestClue, "Confirm this Google Places match before saving it as a Map Stamp.")
    }

    @MainActor
    func testPlacesRefinementQueriesSkipCreatorHandles() async {
        let google = StubGooglePlacesService()
        let service = SocialLinkReviewCandidateService(googlePlacesService: google)
        let evidence = """
        Please follow @elisolanooo for more hidden gems.
        This is the JW Marriott Desert Springs in the Coachella Valley Area.
        """
        let candidate = PendingReviewCandidate(
            candidateName: "JW Marriott Desert Springs",
            address: "Coachella Valley Area",
            category: "stay",
            latitude: nil,
            longitude: nil,
            sourceURL: "https://www.instagram.com/reel/jw/",
            sourceText: evidence,
            evidence: ["Venue name: JW Marriott Desert Springs", "Creator handle: @elisolanooo"],
            confidence: 0.64,
            missingInfo: ["Confirm coordinates"],
            savedAt: Date()
        )

        _ = await service.refineCandidate(candidate, evidenceText: evidence)

        XCTAssertFalse(google.queries.contains { $0.localizedCaseInsensitiveContains("elisolanooo") })
        XCTAssertFalse(google.queries.contains { $0.localizedCaseInsensitiveContains("Eli Solanooo") })
        XCTAssertTrue(google.queries.contains { $0.localizedCaseInsensitiveContains("JW Marriott Desert Springs") })
    }

    @MainActor
    func testExactMapCandidateSearchUsesRecoveredPlaceNameAndAddress() async {
        final class EmptyChinaResolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                []
            }
        }

        let google = StubGooglePlacesService()
        let service = MapCandidateSearchService(
            googlePlacesService: google,
            placeResolverService: EmptyChinaResolver()
        )

        let candidates = await service.searchCandidates(
            matching: "A Cheng Goose No. 105號 Jilin Rd Zhongshan District",
            near: nil,
            span: nil,
            excluding: []
        )

        XCTAssertEqual(google.queries, ["A Cheng Goose No. 105號 Jilin Rd Zhongshan District"])
        let result = candidates.first
        XCTAssertEqual(result?.title, "A Cheng Goose")
        XCTAssertEqual(result?.subtitle, "No. 105, Jilin Rd, Zhongshan District, Taipei City")
        XCTAssertEqual(result?.latitude, 25.0562)
        XCTAssertEqual(result?.longitude, 121.5301)
        XCTAssertNil(result?.distanceMeters)
        XCTAssertTrue(result?.evidence.contains("Google Places result") == true)
    }

    @MainActor
    func testExactChinaMapSearchUsesAmapWGS84ResultOnUnifiedMap() async {
        final class QingdaoWGS84Resolver: PlaceResolverServiceProtocol {
            func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
                [PlaceProviderMatch(
                    provider: .amap,
                    id: "B0FFFAKEQINGDAO",
                    name: "柳州肥姨妈大骨螺蛳粉(青大店)",
                    address: "金家岭街道香港东路18号6号楼3号1层",
                    latitude: 36.064812,
                    longitude: 120.421421,
                    rating: nil,
                    reviewCount: nil,
                    priceLevel: nil,
                    types: ["餐饮服务"],
                    coordinateSystem: .wgs84,
                    mapURL: "https://uri.amap.com/marker?position=120.421421,36.064812&name=qingdao&src=save"
                )]
            }
        }
        let service = MapCandidateSearchService(
            googlePlacesService: EmptyGooglePlacesService(),
            placeResolverService: QingdaoWGS84Resolver()
        )

        let candidates = await service.searchCandidates(
            matching: "柳州肥姨妈大骨螺蛳粉(青大店) 金家岭街道香港东路18号6号楼3号1层",
            near: nil,
            span: nil,
            excluding: []
        )

        let result = candidates.first
        XCTAssertEqual(result?.id, "amap:B0FFFAKEQINGDAO")
        XCTAssertEqual(result?.sourcePlatform, .amap)
        XCTAssertEqual(result?.latitude, 36.064812)
        XCTAssertEqual(result?.longitude, 120.421421)
        XCTAssertTrue(result?.evidence.contains("Coordinate system: WGS84") == true)
    }

    @MainActor
    func testOCRFramePairsBrandWithNearbyDescriptor() {
        let result = SocialOCRCandidateHeuristics.candidate(from: [
            "台南爆漿巴斯克",
            "TULA COFFEE",
            "Tula Basque",
            "不要說你吃過巴斯克蛋糕"
        ])

        XCTAssertEqual(result?.name, "TULA COFFEE")
        XCTAssertGreaterThanOrEqual(result?.confidence ?? 0, 0.5)
        XCTAssertTrue(result?.supportingLines.contains("Tula Basque") == true)
    }

    @MainActor
    func testOCRFrameFindsCJKHotelVenueFromThumbnailText() {
        let fixtures = [
            (
                expectedName: "高雄洲際酒店",
                expectedSupportingLine: "高雄洲際酒店",
                lines: [
                    "高雄洲際酒店",
                    "早餐吃到下午 2:30",
                    "高空無邊際泳池",
                    "亞灣海景"
                ]
            ),
            (
                expectedName: "箱根ゲストハウス",
                expectedSupportingLine: "箱根ゲストハウス",
                lines: [
                    "箱根ゲストハウス",
                    "温泉まで徒歩5分",
                    "Hakone travel notes"
                ]
            ),
            (
                expectedName: "부산 호텔 라온",
                expectedSupportingLine: "부산 호텔 라온",
                lines: [
                    "부산 호텔 라온",
                    "해운대 근처",
                    "rooftop view"
                ]
            )
        ]

        for fixture in fixtures {
            let result = SocialOCRCandidateHeuristics.candidate(from: fixture.lines)

            XCTAssertEqual(result?.name, fixture.expectedName)
            XCTAssertGreaterThanOrEqual(result?.confidence ?? 0, 0.45)
            XCTAssertTrue(result?.supportingLines.contains(fixture.expectedSupportingLine) == true)
        }
    }

    @MainActor
    func testSocialPipelineRegressionCasesStayStable() {
        let service = SocialLinkReviewCandidateService()

        let niuYu = service.reviewCandidates(
            fromEvidenceText: """
            4foodie Victoria & Ava 還有她們的夥伴們 on Instagram: "當熱炒在吃的火鍋店😂😂
            📍Taipei, Taiwan
            牛寓 / 以下餐點及價位
            泡椒辣炒脆牛心 $320
            美味程度：🌕🌕🌕🌕🌕
            💡補充💡我的第一名！不敢吃牛心的人也會愛！點就對了，請先打電話預訂！中辣～

            自家醃製酸高麗炒牛肉 $350
            美味程度：🌕🌕🌕🌕🌖
            整體
            環境衛生：🌕🌕🌕🌕🌑
            服務態度：🌕🌕🌕🌕🌑
            再訪意願：🌕🌕🌕🌕🌖
            🗺台北市松山區民權東路三段106巷3弄51號
            "
            """,
            sourceURL: "https://www.instagram.com/reel/DYZqnVMxt_0/"
        )
        XCTAssertEqual(niuYu.first?.candidateName, "牛寓")
        XCTAssertNotEqual(niuYu.first?.candidateName, "整體")
        XCTAssertNotEqual(niuYu.first?.candidateName, "自家醃製酸高麗炒牛肉 $350")
        XCTAssertTrue(niuYu.first?.evidence.contains(where: { $0.contains("Analysis pipeline") }) == true)

        let yakiniku = service.reviewCandidates(
            fromEvidenceText: """
            4foodie Victoria & Ava 還有她們的夥伴們 on Instagram: "📍Tokyo, Japan
            YAKINIKU 37west NY / 吟コース / ¥24000(税込)
            美味程度：🌕🌕🌕🌕🌗
            環境衛生：🌕🌕🌕🌕🌗
            服務態度：🌕🌕🌕🌕🌕
            再訪意願：🌕🌕🌕🌕🌗
            🗺東京都港区新橋2-11-10 HULIC & New Shinbashi 2F
            "
            """,
            sourceURL: "https://www.instagram.com/reel/DYKRzPixTGd/"
        )
        XCTAssertEqual(yakiniku.first?.candidateName, "YAKINIKU 37west NY")
        XCTAssertNotEqual(yakiniku.first?.candidateName, "再訪意願：🌕🌕🌕🌕🌗")
        XCTAssertTrue(yakiniku.first?.evidence.contains(where: { $0.contains("Analysis pipeline") }) == true)

        let mikan = service.reviewCandidates(
            fromEvidenceText: """
            @mikantaichung
            #台中美食 #壽喜燒
            勤美附近
            棉花糖壽喜燒
            關西、關東兩種風格
            """,
            sourceURL: "https://www.instagram.com/p/DX_cUWNmNxH/"
        )
        XCTAssertEqual(mikan.first?.candidateName, "蜜柑 關西風壽喜燒")
        XCTAssertNotEqual(mikan.first?.candidateName, "Mikantaichung")
        XCTAssertNotEqual(mikan.first?.candidateName, "勤美附近")
        XCTAssertNotEqual(mikan.first?.candidateName, "棉花糖壽喜燒")
        XCTAssertTrue(mikan.first?.evidence.contains(where: { $0.contains("Analysis pipeline") }) == true)

        let ushigoro = service.reviewCandidates(
            fromEvidenceText: """
            #GIRLSTALK美食
            來自東京的頂級燒肉名店「USHIGORO S.」 @ushigoro.s.tw 正式插旗台北‼️💥
            主打少見的「和牛燒肉割烹」形式。
            📍中山區樂群三路299號2樓
            📅 5/8正式開放inline訂位
            """,
            sourceURL: "https://www.instagram.com/reel/DYG2S_4n3_e/"
        )
        XCTAssertEqual(ushigoro.first?.candidateName, "USHIGORO S")
        XCTAssertNotEqual(
            ushigoro.first?.candidateName,
            "來自東京的頂級燒肉名店「USHIGORO S.」 @ushigoro.s.tw 正式插旗台北‼️💥"
        )
        XCTAssertEqual(ushigoro.first?.address, "中山區樂群三路299號2樓")
        XCTAssertEqual(ushigoro.first?.category, "food")

        let addressOnly = service.reviewCandidates(
            fromEvidenceText: """
            11:00-21:30
            營業時間：週一至週日
            🗺台北市大安區信義路三段1號
            """,
            sourceURL: "https://www.instagram.com/reel/address-only/"
        )
        XCTAssertTrue(addressOnly.isEmpty)

        let phoneLabelAddressOnly = service.reviewCandidates(
            fromEvidenceText: """
            #GIRLSTALK美食 日本超人氣漢堡排名店
            電話：02-2321-2111
            臺北市中正區南福里羅斯福路二段66巷10號
            """,
            sourceURL: "https://www.instagram.com/reel/DZpGkJ-tK5n/"
        )
        XCTAssertFalse(phoneLabelAddressOnly.contains { $0.candidateName.contains("電話") })
        XCTAssertFalse(phoneLabelAddressOnly.contains { $0.candidateName.contains("02-") })
        XCTAssertTrue(
            phoneLabelAddressOnly.isEmpty || phoneLabelAddressOnly.allSatisfy { $0.isSourceOnly },
            "Phone/address-only evidence must not become a confirmable place candidate"
        )
    }

    @MainActor
    func testPhoneContactLinesAreNeverPlaceNames() {
        XCTAssertFalse(SocialPlaceEvidenceScorer.isUsableCandidateName("電話：02-2321-2111"))
        XCTAssertFalse(SocialPlaceEvidenceScorer.isLikelyCaptionPlaceName("電話：02-2321-2111"))
        XCTAssertTrue(SocialPlaceEvidenceScorer.looksLikeContactLine("電話：02-2321-2111"))

        let ocrResult = SocialOCRCandidateHeuristics.candidate(from: [
            "電話：02-2321-2111",
            "臺北市中正區南福里羅斯福路二段66巷10號"
        ])
        XCTAssertNil(ocrResult)
    }

    @MainActor
    func testInstagramReelCaptionKeepsVenueMarkerBeforeAddress() {
        let caption = """
        真蓁 挖寶美食💅 on Instagram: "這是我此生吃過最扯的吃到飽…….
        竟然是帝王蟹吃到飽啊啊啊啊😍～～～～～～
        台北店 $3588
        桃園店／竹北店 $3888
        新竹金山店 $4888
        台中店 $4588
        ‼️每間分店餐點有所不同，反應在價格上，這次在台中吃的

        🏠孫太太。山海。惠中行館
        📍臺中市西屯區惠中六街15號1樓

        #台中美食 #台中吃到飽 #帝王蟹吃到飽 #台中火鍋 #台中必吃"
        """

        let candidates = SocialLinkReviewCandidateService.shared.reviewCandidates(
            fromEvidenceText: caption,
            sourceURL: "https://www.instagram.com/reel/DWiJELtk08-/"
        )

        XCTAssertEqual(candidates.first?.candidateName, "孫太太。山海。惠中行館")
        XCTAssertEqual(candidates.first?.address, "臺中市西屯區惠中六街15號1樓")
        XCTAssertEqual(candidates.first?.category, "food")
        XCTAssertFalse(candidates.contains { $0.candidateName == "Address-only place clue" })
    }

    @MainActor
    func testSavedPlaceMemorySummaryFiltersMapDistanceDebugLines() {
        let place = Place(
            id: UUID(),
            name: "Utopia Euro Caffe",
            address: "Selected on map",
            latitude: 33.684,
            longitude: -117.826,
            category: .cafe,
            status: .wantToGo,
            note: SavvyGeneratedLine.marking("Distance: 852m away"),
            sourcePlatform: .googleMaps,
            priceRange: "$$",
            googleRating: 4.6,
            createdAt: Date(),
            visibility: .privateMemory,
            socialSignal: nil
        )

        XCTAssertNil(place.cleanMemoryNote)
        XCTAssertEqual(place.memorySummary(language: .traditionalChinese), "已存成想找時間去的地點。")

        var userDistance = Place.mock
        userDistance.name = "Utopia Euro Caffe"
        userDistance.address = "Selected on map"
        userDistance.note = "Distance: 852m away"
        XCTAssertEqual(userDistance.cleanMemoryNote, "Distance: 852m away")
    }

    @MainActor
    func testSavedPlaceMemorySummaryKeepsUserAuthoredPrefixedNotes() {
        for note in [
            "Highlight: the bun was amazing",
            "Vibe: casual counter seats",
            "Access: walk up and wait",
            "Evidence: keep this as my memory",
            "Creator handle: @me.and.the.bun",
            "source: a friend told me",
            "address: use the side street",
            "rating: better than the reviews",
            "Recommender: Alice suggested the curry",
            "Analysis method: I asked the barista",
            "Source handle: @me.and.the.bun",
        ] {
            var place = Place.mock
            place.note = note
            XCTAssertEqual(place.cleanMemoryNote, note)
            XCTAssertEqual(place.memorySummary(language: .english), note)
        }
    }

    // MARK: - Share-text normalization (messy real-world pastes)

    private struct ShareTextFixture: Decodable {
        struct Expected: Decodable {
            var primaryURLString: String
            var platform: SocialSharePlatform
            var creatorName: String?
            var captionContains: [String]
            var captionExcludes: [String]
        }

        var rawShareText: String
        var expected: Expected
    }

    @MainActor
    private func loadShareTextFixture(_ name: String) throws -> ShareTextFixture {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-source", isDirectory: true)
            .appendingPathComponent(name)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ShareTextFixture.self, from: data)
    }

    @MainActor
    private func assertShareTextFixtureNormalizes(_ name: String) throws {
        let fixture = try loadShareTextFixture(name)
        let bundle = SocialShareTextNormalizer.normalize(fixture.rawShareText)

        XCTAssertEqual(bundle.primaryURLString, fixture.expected.primaryURLString, name)
        XCTAssertEqual(bundle.platform, fixture.expected.platform, name)
        XCTAssertEqual(bundle.creatorName, fixture.expected.creatorName, name)
        XCTAssertEqual(bundle.rawShareText, fixture.rawShareText, "\(name): raw paste must be preserved")
        for clue in fixture.expected.captionContains {
            XCTAssertTrue(bundle.captionEvidence.contains(clue), "\(name): caption should keep clue \(clue)")
        }
        for noise in fixture.expected.captionExcludes {
            XCTAssertFalse(bundle.captionEvidence.contains(noise), "\(name): caption should strip noise \(noise)")
        }
    }

    @MainActor
    func testDouyinNoisyShareTextNormalizesToSourceBundle() throws {
        try assertShareTextFixtureNormalizes("douyin-noisy-share-wuhan.json")
    }

    @MainActor
    func testXiaohongshuShareBoilerplateNormalizesToSourceBundle() throws {
        try assertShareTextFixtureNormalizes("xhs-share-boilerplate.json")
    }

    @MainActor
    func testMeituanMerchantShareTextNormalizesToSourceBundle() throws {
        try assertShareTextFixtureNormalizes("meituan-merchant-share.json")
    }

    @MainActor
    func testTaobaoInstantCommerceShareTextNormalizesToSourceBundle() throws {
        try assertShareTextFixtureNormalizes("taobao-instant-commerce-share.json")
    }

    @MainActor
    func testGenericTaobaoProductShareDoesNotBecomeMainlandMerchantSource() throws {
        try assertShareTextFixtureNormalizes("taobao-product-not-place.json")

        let fixture = try loadShareTextFixture("taobao-product-not-place.json")
        let bundle = SocialShareTextNormalizer.normalize(fixture.rawShareText)
        let service = SocialLinkReviewCandidateService(googlePlacesService: StubGooglePlacesService())
        let candidate = try XCTUnwrap(service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: bundle.captionEvidence,
            sourceURL: try XCTUnwrap(bundle.primaryURLString)
        ).first)

        XCTAssertTrue(candidate.isSourceOnly)
    }

    @MainActor
    func testShareTextNormalizerPrefersStructuredMapLinkAcrossMultipleURLs() {
        let bundle = SocialShareTextNormalizer.normalize(
            """
            看看這個 https://www.instagram.com/reel/DW2ZpyADbZ6/
            還有地圖 https://maps.app.goo.gl/AbCdEf123
            """
        )

        XCTAssertEqual(bundle.embeddedURLStrings.count, 2)
        XCTAssertEqual(bundle.primaryURLString, "https://maps.app.goo.gl/AbCdEf123")
        XCTAssertEqual(bundle.platform, .googleMaps)
        XCTAssertTrue(bundle.captionEvidence.contains("看看這個"))
        XCTAssertEqual(bundle.privacyScopedAnalysisInput, "https://maps.app.goo.gl/AbCdEf123")
    }

    @MainActor
    func testGenericURLAnalysisDropsIncidentalPrivateClipboardText() throws {
        let marker = "PRIVATE_NOTE_do_not_send"
        let bundle = SocialShareTextNormalizer.normalize(
            "\(marker) https://example.com/places/coffee"
        )

        XCTAssertEqual(bundle.platform, .generic)
        XCTAssertEqual(bundle.privacyScopedAnalysisInput, "https://example.com/places/coffee")
        XCTAssertFalse(try XCTUnwrap(bundle.privacyScopedAnalysisInput).contains(marker))
    }

    @MainActor
    func testSupportedSocialAnalysisKeepsOnlyCleanCaptionAndPrimaryURL() throws {
        let bundle = SocialShareTextNormalizer.normalize(
            "東京咖啡散步 https://www.instagram.com/reel/ABC123/"
        )
        let analysisInput = try XCTUnwrap(bundle.privacyScopedAnalysisInput)

        XCTAssertEqual(bundle.platform, .instagram)
        XCTAssertTrue(analysisInput.contains("東京咖啡散步"))
        XCTAssertTrue(analysisInput.contains("https://www.instagram.com/reel/ABC123/"))
        let expectedInput = [bundle.captionEvidence, bundle.primaryURLString ?? ""]
            .joined(separator: "\n")
        XCTAssertEqual(analysisInput, expectedInput)
    }

    @MainActor
    func testShareTextNormalizerKeepsBareShortLinkAndURLLessPastes() {
        let bare = SocialShareTextNormalizer.normalize("http://xhslink.com/o/7FgwQfDuTc4")
        XCTAssertEqual(bare.primaryURLString, "http://xhslink.com/o/7FgwQfDuTc4")
        XCTAssertEqual(bare.platform, .xiaohongshu)
        XCTAssertTrue(bare.captionEvidence.isEmpty)

        let urlless = SocialShareTextNormalizer.normalize("今天天氣很好，沒有連結")
        XCTAssertNil(urlless.primaryURLString)
        XCTAssertFalse(urlless.hasResolvableURL)
        XCTAssertEqual(urlless.captionEvidence, "今天天氣很好，沒有連結")
    }

    @MainActor
    func testCreatorWorkBracketTitleNeverBecomesVenueCandidate() {
        XCTAssertTrue(SocialPlaceEvidenceScorer.isRejectedTitle("金贵七七（环游中国版）的作品"))
        XCTAssertTrue(SocialPlaceEvidenceScorer.looksLikeShareBoilerplateText("9.41 复制打开抖音，看看"))
        XCTAssertFalse(SocialPlaceEvidenceScorer.isRejectedTitle("奢海陌野民宿"))

        let analysis = SocialPlaceParser().analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "https://v.douyin.com/abc123XYZ/",
                resolvedURL: nil,
                sharedTitle: nil,
                sharedText: "7.89 复制打开抖音，看看【小张美食日记的作品】这家咖啡店环境太好了 https://v.douyin.com/abc123XYZ/",
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: []
            )
        )

        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.hasSuffix("的作品") })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.contains("复制打开") })
        XCTAssertFalse(analysis.placesFound.contains { $0.displayName.contains("http") })
        XCTAssertFalse(analysis.resolverDecision.allowsDirectSave)
    }

    @MainActor
    func testSharedTextEntryWithoutURLNeverHardFails() async throws {
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService()
        )

        let clueCandidates = await service.reviewCandidates(
            fromSharedText: """
            店名：牛喜壽喜燒
            地址：台北市士林區忠誠路二段200號3樓
            """
        )
        XCTAssertTrue(clueCandidates.contains { candidate in
            candidate.candidateName == "牛喜壽喜燒" && candidate.address.contains("台北市士林區忠誠路二段200號")
        })
        XCTAssertTrue(clueCandidates.allSatisfy { $0.latitude == nil && $0.longitude == nil })

        let vagueCandidates = await service.reviewCandidates(fromSharedText: "今天天氣很好，沒有連結")
        let vague = try XCTUnwrap(vagueCandidates.first)
        XCTAssertFalse(vague.hasReliableCoordinates)
        XCTAssertNil(vague.latitude)
        XCTAssertFalse(vague.candidateName.isEmpty)
        XCTAssertFalse(vague.evidenceDiagnostic?.nextBestClue.isEmpty ?? true)
    }

    @MainActor
    func testGoogleMapsPlaceLinkBecomesMapMatchReadyCandidateWithURLCoordinates() {
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService())

        let google = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.google.com/maps/place/Quarter+Sheets+Pizza+Club/@34.0779,-118.2543,17z/data=!3m1"
        )
        XCTAssertEqual(google.count, 1)
        XCTAssertEqual(google.first?.candidateName, "Quarter Sheets Pizza Club")
        XCTAssertEqual(google.first?.latitude, 34.0779)
        XCTAssertEqual(google.first?.longitude, -118.2543)
        XCTAssertEqual(google.first?.reviewState, "map_match_ready")
        XCTAssertEqual(google.first?.missingInfo, ["User confirmation required"])

        let apple = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://maps.apple.com/?q=Courage%20Bagels&ll=34.105,-118.287"
        )
        XCTAssertEqual(apple.first?.candidateName, "Courage Bagels")
        XCTAssertEqual(apple.first?.latitude, 34.105)
        XCTAssertEqual(apple.first?.longitude, -118.287)
        XCTAssertEqual(apple.first?.reviewState, "map_match_ready")
    }

    @MainActor
    func testGoogleMapsQueryLinkBecomesReviewCandidateWithDecodedNameAndAddress() {
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService())

        let shared = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.google.com/maps?q=Bi%E1%BB%83n+H%E1%BA%B9n+Seafood+%26+L%E1%BA%A9u,+14092+Magnolia+St,+Westminster,+CA+92683%E7%BE%8E%E5%9C%8B&ftid=0x80dd262cd56de8e7:0x1420cfe57a67973c&entry=gps"
        )

        XCTAssertEqual(shared.count, 1)
        XCTAssertEqual(shared.first?.candidateName, "Biển Hẹn Seafood & Lẩu")
        XCTAssertEqual(shared.first?.address, "14092 Magnolia St, Westminster, CA 92683")
        XCTAssertEqual(shared.first?.reviewState, "map_query_ready")
        XCTAssertTrue(shared.first?.missingInfo.contains("Verified coordinates") == true)
    }

    @MainActor
    func testWesternMapLinkRejectsInvalidCoordinatesAndLookalikeHosts() {
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService())

        let nanApple = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://maps.apple.com/?q=Fake%20Spot&ll=nan,nan"
        )
        XCTAssertNotEqual(nanApple.first?.reviewState, "map_match_ready")
        XCTAssertNil(nanApple.first?.latitude)

        let outOfRangeApple = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://maps.apple.com/?q=Fake%20Spot&ll=95.0,200.0"
        )
        XCTAssertNotEqual(outOfRangeApple.first?.reviewState, "map_match_ready")
        XCTAssertNil(outOfRangeApple.first?.latitude)

        let outOfRangeGoogle = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.google.com/maps/place/Fake+Spot/@999.0779,-118.2543,17z"
        )
        XCTAssertNotEqual(outOfRangeGoogle.first?.reviewState, "map_match_ready")

        let lookalikeHost = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://maps.google.evil.com/maps/place/Fake+Spot/@34.0779,-118.2543,17z"
        )
        XCTAssertNotEqual(lookalikeHost.first?.reviewState, "map_match_ready")
        XCTAssertNil(lookalikeHost.first?.latitude)
    }

    @MainActor
    func testTikTokAndInstagramPostVariantsKeepDescriptorBackedSourceReceipts() {
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService())

        let tiktokVideo = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.tiktok.com/@foodie/video/7301234567890123456"
        )
        XCTAssertEqual(tiktokVideo.first?.candidateName, "TikTok link")
        XCTAssertTrue(tiktokVideo.first?.isSourceOnly == true)
        XCTAssertTrue(tiktokVideo.first?.evidenceDiagnostic?.suggestedSearchQueries?.contains { $0.contains("7301234567890123456") } == true)

        let tiktokShort = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://vt.tiktok.com/ZS8abcdEf/"
        )
        XCTAssertEqual(tiktokShort.first?.candidateName, "TikTok link")
        XCTAssertTrue(tiktokShort.first?.isSourceOnly == true)

        let instagramPost = service.reviewCandidatesOrSourceOnly(
            fromEvidenceText: "",
            sourceURL: "https://www.instagram.com/p/DW2ZpyADbZ6/"
        )
        XCTAssertEqual(instagramPost.first?.candidateName, "Instagram link")
        XCTAssertTrue(instagramPost.first?.evidenceDiagnostic?.suggestedSearchQueries?.contains { $0.contains("DW2ZpyADbZ6") } == true)
    }

    @MainActor
    func testGeminiTransportRetriesTransientUpstreamErrorBeforeFailingLinkParse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubGeminiURLProtocol.self]
        StubGeminiURLProtocol.responses = [
            (statusCode: 429, body: "{}"),
            (statusCode: 200, body: #"{"candidates":[{"content":{"parts":[{"text":"ok"}]}}]}"#)
        ]
        StubGeminiURLProtocol.requestCount = 0

        var transport = SAVEGeminiTransport(
            modelFallbacks: ["gemini-test"],
            session: URLSession(configuration: config),
            accessTokenProvider: nil,
            directAPIKey: "test-key"
        )
        transport.transientRetryDelayNanoseconds = 0

        let json = try await transport.generateContent(body: ["contents": []])
        XCTAssertEqual(StubGeminiURLProtocol.requestCount, 2)
        XCTAssertNotNil(json["candidates"])
    }

    // MARK: - LLM caption -> venue extraction fallback (prose-only long tail)

    @MainActor
    func testSharedCaptionVenueExtractionPolicyMatchesSendblueContract() throws {
        let caption = """
        1000CC • 台北探店 on Instagram: "台北中正區最近很紅的希臘左巴-古亭店，記得先訂位。#台北美食"
        """
        let extraction = try XCTUnwrap(SocialCaptionVenueExtractionPolicy.parseExtraction(from: """
        Here is JSON:
        {"name":"希臘左巴-古亭店","area":"台北市","category":"food","confidence":0.82}
        """))

        XCTAssertEqual(extraction.name, "希臘左巴-古亭店")
        XCTAssertEqual(extraction.area, "台北市")
        XCTAssertEqual(extraction.category, "food")
        XCTAssertEqual(extraction.confidence, 0.82)
        XCTAssertTrue(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName(extraction.name, in: caption))

        XCTAssertFalse(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName("@foodie_taipei", in: caption))
        XCTAssertFalse(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName("Blue Bottle Coffee", in: caption))
        XCTAssertFalse(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName("電話：02-2321-2111", in: "電話：02-2321-2111\n台北市中正區羅斯福路二段66巷10號"))
    }

    private struct CaptionVenueFixture: Decodable {
        var sourceUrl: String
        var captionEvidenceText: String
        var expectedName: String
        var expectedArea: String?
        var expectedCategory: String?
        var expectedConfidence: Double
    }

    @MainActor
    private func loadCaptionVenueFixture(_ fileName: String) throws -> CaptionVenueFixture {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot
            .appendingPathComponent("fixtures/social-osint", isDirectory: true)
            .appendingPathComponent(fileName)
        return try JSONDecoder().decode(CaptionVenueFixture.self, from: try Data(contentsOf: url))
    }

    /// Fake LLM extractor (no network). Returns a fixed `ExtractedVenue` only
    /// when the caption contains the matching trigger substring; otherwise nil —
    /// mirroring "the LLM named no venue".
    private final class FakeCaptionVenueExtractor: SocialCaptionVenueExtractor {
        let trigger: String
        let venue: ExtractedVenue?
        private(set) var captions: [String] = []

        init(trigger: String, venue: ExtractedVenue?) {
            self.trigger = trigger
            self.venue = venue
        }

        func extractVenue(caption: String, sourceURL: String) async -> ExtractedVenue? {
            captions.append(caption)
            guard caption.localizedCaseInsensitiveContains(trigger) else { return nil }
            return venue
        }
    }

    /// FIXTURE 1: English prose caption naming "Aquarela Coffee" with no 📍/👉
    /// marker. The deterministic marker parser rejects prose, so without the LLM
    /// fallback this stays source-only. With the fake extractor it must produce a
    /// Review Candidate (NOT source-only, NO coordinates, NOT a Map Stamp).
    @MainActor
    func testLLMCaptionFallbackRecoversAquarelaCoffeeAsReviewCandidate() async throws {
        let fixture = try loadCaptionVenueFixture("DXzN9wsBFRw_aquarela_coffee_la.json")
        let extractor = FakeCaptionVenueExtractor(
            trigger: "Aquarela Coffee",
            venue: ExtractedVenue(
                name: fixture.expectedName,
                area: fixture.expectedArea,
                category: fixture.expectedCategory,
                confidence: fixture.expectedConfidence
            )
        )
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService(),
            captionVenueExtractor: extractor
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: fixture.captionEvidenceText,
            sourceURL: fixture.sourceUrl
        )
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertFalse(candidate.isSourceOnly,
                       "Prose caption naming a venue must become a Review Candidate, not source-only")
        XCTAssertTrue(candidate.candidateName.localizedCaseInsensitiveContains("Aquarela Coffee"),
                      "Expected the LLM-extracted name, got: \(candidate.candidateName)")
        let areaText = "\(candidate.address) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(areaText.localizedCaseInsensitiveContains("Los Angeles") || areaText.localizedCaseInsensitiveContains("LA"),
                      "Expected area to mention LA, got: \(areaText)")
        XCTAssertEqual(candidate.category, "cafe")
        XCTAssertTrue(candidate.evidence.contains { $0.contains("Extracted by Savvy from caption") },
                      "Evidence must carry the caption-extraction provenance chip")

        // GUARDRAIL: Review Candidate only — no coords, no Map Stamp.
        XCTAssertFalse(candidate.hasReliableCoordinates)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertNotEqual(candidate.reviewState, "map_match_ready")
        XCTAssertFalse(candidate.missingInfo.isEmpty)
        XCTAssertTrue(candidate.missingInfo.contains("Verified coordinates"))
    }

    /// FIXTURE 2: Spanish prose caption naming "Tec de Monterrey" (a mirador).
    /// Proves the multilingual path — the deterministic parser finds no marker,
    /// the (fake) LLM reads the Spanish prose natively and returns the venue.
    @MainActor
    func testLLMCaptionFallbackRecoversSpanishTecMonterreyAsReviewCandidate() async throws {
        let fixture = try loadCaptionVenueFixture("DYaCPkAxxip_tec_monterrey.json")
        let extractor = FakeCaptionVenueExtractor(
            trigger: "Tec de Monterrey",
            venue: ExtractedVenue(
                name: fixture.expectedName,
                area: fixture.expectedArea,
                category: fixture.expectedCategory,
                confidence: fixture.expectedConfidence
            )
        )
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService(),
            captionVenueExtractor: extractor
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: fixture.captionEvidenceText,
            sourceURL: fixture.sourceUrl
        )
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertFalse(candidate.isSourceOnly)
        XCTAssertTrue(candidate.candidateName.localizedCaseInsensitiveContains("Tec de Monterrey"),
                      "Expected the LLM-extracted name, got: \(candidate.candidateName)")
        let areaText = "\(candidate.address) \(candidate.evidence.joined(separator: " "))"
        XCTAssertTrue(areaText.localizedCaseInsensitiveContains("Monterrey"),
                      "Expected area to mention Monterrey, got: \(areaText)")
        XCTAssertEqual(candidate.category, "attraction")
        XCTAssertFalse(candidate.hasReliableCoordinates)
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
        XCTAssertNotEqual(candidate.reviewState, "map_match_ready")
    }

    /// HALLUCINATION GUARD: the fake extractor returns a name that is NOT present
    /// in the caption. The anti-hallucination guardrail must discard it and the
    /// pipeline must stay source-only — no fabricated candidate.
    @MainActor
    func testLLMCaptionFallbackDiscardsHallucinatedNameNotInCaption() async throws {
        // Generic prose with no marker/structured venue the deterministic parser
        // can latch onto. The (fake) LLM "hallucinates" a specific venue name that
        // does NOT appear anywhere in this caption.
        let caption = "Such a magical little spot, the cozy vibes here are unmatched and the views are unreal ✨ #weekendvibes #hiddengems"
        let extractor = FakeCaptionVenueExtractor(
            trigger: "magical",
            venue: ExtractedVenue(name: "Blue Bottle Coffee", area: "Los Angeles", category: "cafe", confidence: 0.9)
        )
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService(),
            captionVenueExtractor: extractor
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: caption,
            sourceURL: "https://www.instagram.com/reel/DHallucination/"
        )
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertTrue(candidate.isSourceOnly,
                      "A name not present in the caption must be discarded, leaving a source-only receipt")
        XCTAssertFalse(candidate.candidateName.localizedCaseInsensitiveContains("Blue Bottle"),
                       "Hallucinated venue name must never become the candidate")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
    }

    /// NO-VENUE GUARD: a caption with only generic vibes/hashtags and a fake
    /// extractor that returns nil (the LLM named no venue) must stay source-only.
    @MainActor
    func testLLMCaptionFallbackStaysSourceOnlyWhenNoVenueNamed() async throws {
        let caption = "Living my best life this weekend ✨ such good vibes #weekendmood #blessed #views"
        let extractor = FakeCaptionVenueExtractor(trigger: "Aquarela", venue: nil) // never triggers -> nil
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: StubPublicSourceSearchService(),
            captionVenueExtractor: extractor
        )

        let candidates = try await service.recoverReviewCandidates(
            fromEvidenceText: caption,
            sourceURL: "https://www.instagram.com/reel/DNoVenue/"
        )
        let candidate = try XCTUnwrap(candidates.first)

        XCTAssertTrue(candidate.isSourceOnly,
                      "Generic vibes/hashtags with no named venue must stay source-only")
        XCTAssertNil(candidate.latitude)
        XCTAssertNil(candidate.longitude)
    }

    /// DETERMINISTIC-FIRST GUARD: when the deterministic parser already extracts a
    /// venue (marker-driven), the LLM extractor must NOT be consulted — no cost on
    /// the easy/structured cases and no regression to the existing IG recovery.
    @MainActor
    func testLLMCaptionFallbackNotCalledWhenDeterministicParserFindsVenue() async throws {
        let extractor = FakeCaptionVenueExtractor(
            trigger: "anything",
            venue: ExtractedVenue(name: "Should Not Appear", area: nil, category: nil, confidence: 0.9)
        )
        let search = StubPublicSourceSearchService()
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: StubGooglePlacesService(),
            publicSourceSearchService: search,
            captionVenueExtractor: extractor
        )

        // The Shilin sukiyaki caption is deterministically recoverable (📍 marker
        // + public search), so the LLM fallback must never run.
        _ = try await service.recoverReviewCandidates(
            fromEvidenceText: """
            俊²的美食日記 📙台北美食 (@jim.foodie.tw) • Instagram Reel
            俊²的美食日記 📙台北美食在 Instagram: "士林📍日本人老闆開業8年的關西壽喜燒
            #台北美食 #台北餐廳 #士林美食 #壽喜燒 #漢堡排"
            """,
            sourceURL: "https://www.instagram.com/reel/DVqC21VkxPv/?igsh=tracking"
        )

        XCTAssertTrue(extractor.captions.isEmpty,
                      "Deterministic recovery succeeded; the LLM caption extractor must not be called")
    }

    @MainActor
    func testEmbeddedSocialCaptionRequiresMatchingPostIdentity() throws {
        let service = SocialLinkReviewCandidateService()
        let caption = "前文\n" + String(repeating: "完整上下文。", count: 500) + "\n初泰Pikul 信義象山門市"
        func item(_ id: String, _ text: String) -> [String: Any] { ["shortcode": id, "caption": ["text": text]] }
        func html(_ objects: [[String: Any]]) throws -> String {
            "<script>" + String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self) + "</script>"
        }
        let document = try html([item("other", "Unrelated venue"), item("target", caption)])
        XCTAssertEqual(service.embeddedSocialCaption(in: document, sourceURL: URL(string: "https://instagram.com/p/target/")!), caption)
        XCTAssertNil(service.embeddedSocialCaption(in: document, sourceURL: URL(string: "https://example.com/p/target/")!))
        XCTAssertNil(service.embeddedSocialCaption(in: document, sourceURL: URL(string: "https://instagram.com/p/missing/")!))
        XCTAssertNil(service.embeddedSocialCaption(in: try html([item("target", caption), item("target", "Conflicting")]), sourceURL: URL(string: "https://instagram.com/p/target/")!))
        XCTAssertNil(service.embeddedSocialCaption(in: "<script>{\"caption\":{\"text\":\"Unbound venue\"}}</script>", sourceURL: URL(string: "https://instagram.com/p/target/")!))
    }

    @MainActor
    func testUnreadableSemanticSourceStaysPendingUntilTextOrOCRIsAvailable() async throws {
        let url = "https://instagram.com/p/unavailable/"
        let analyzer = SemanticAnalyzerStub { _, _ in .init(status: "no_place_evidence", venues: []) }
        let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: analyzer)
        for text in ["", " \n ", url] {
            let results = await service.reviewCandidates(fromEvidenceText: text, sourceURL: url) { [] }
            XCTAssertEqual(results.first?.reviewState, "analysis_pending")
            XCTAssertTrue(results.first?.shouldRecoverSourceOnServer == true)
        }
        XCTAssertTrue(analyzer.calls.isEmpty, "unreadable source must not send an empty semantic request")
        let failed = await service.reviewCandidates(fromEvidenceText: "Login shell", sourceURL: url, sourceReadFailed: true) { [] }
        XCTAssertEqual(failed.first?.reviewState, "analysis_pending")
        let readable = await service.reviewCandidates(fromEvidenceText: "A quiet walk", sourceURL: url) { [] }
        XCTAssertEqual(readable.first?.reviewState, "source_only")
        let ocr = await service.reviewCandidates(fromEvidenceText: "", sourceURL: url, sourceReadFailed: true) { ["A quiet walk"] }
        XCTAssertEqual(ocr.first?.reviewState, "source_only", "successful OCR can establish that readable source has no venue")
    }

    @MainActor
    func testThreadsPreservesCaptionAndUsesSemanticPendingState() async {
        for host in ["www.threads.net", "www.threads.com"] {
            let url = "https://\(host)/@savvy/post/fixture"
            let text = "商業午餐\n火山排骨\n初泰Pikul"
            let bundle = SocialShareTextNormalizer.normalize(text + "\n" + url)
            XCTAssertTrue(bundle.platform.includesCaptionInAnalysis)
            XCTAssertTrue(bundle.captionEvidence.contains(text))
            let analyzer = SemanticAnalyzerStub { _, _ in .pending }
            let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: analyzer)
            let results = await service.reviewCandidates(fromEvidenceText: text, sourceURL: url) { XCTFail("No OCR on outage"); return [] }
            XCTAssertTrue(results.first?.isSourceOnly == true)
            XCTAssertEqual(results.first?.reviewState, "analysis_pending")
        }
    }

    @MainActor
    func testSocialCaptionKeepsParagraphsWithoutOpaqueShareTokens() async throws {
        let original = "初泰Pikul  信義象山門市\n\n  臺北市信義區信義路五段122號  \nAb1:/ Q9@ \n\n商業午餐與火山排骨\nhttps://instagram.com/p/token/"
        let bundle = SocialShareTextNormalizer.normalize(original)
        XCTAssertEqual(bundle.rawShareText, original)
        XCTAssertTrue(bundle.captionEvidence.contains("初泰Pikul 信義象山門市\n\n臺北市信義區信義路五段122號"))
        XCTAssertTrue(bundle.captionEvidence.contains("商業午餐與火山排骨"))
        XCTAssertFalse(bundle.captionEvidence.contains("Ab1:/"))
        XCTAssertFalse(try XCTUnwrap(bundle.privacyScopedAnalysisInput).contains("Q9@"))
    }

    @MainActor
    func testGluedCJKZeroWidthShortlinksAndUsernameScopedInstagramCanonicalizationProperty() throws {
        let gluedCases: [(raw: String, expectedURL: String, expectedVenue: String)] = [
            ("https://xhslink.com/a/AbCdEf12上海人和館肇嘉浜路店必點蟹粉撈飯", "https://xhslink.com/a/AbCdEf12", "上海人和館肇嘉浜路店必點蟹粉撈飯"),
            ("https://xhslink.com/a/AbCdEf12\u{200B}南京金陵覆興園", "https://xhslink.com/a/AbCdEf12", "南京金陵覆興園"),
            ("7.41 https://v.douyin.com/iY8aBcD/\u{FEFF}武漢糧道街趙師傅油餅包燒麥", "https://v.douyin.com/iY8aBcD/", "武漢糧道街趙師傅油餅包燒麥"),
            ("http://dpurl.cn/m/9xYz12長沙笨蘿蔔瀏陽菜館", "http://dpurl.cn/m/9xYz12", "長沙笨蘿蔔瀏陽菜館"),
        ]
        for tc in gluedCases {
            let bundle = SocialShareTextNormalizer.normalize(tc.raw)
            XCTAssertEqual(bundle.primaryURLString, tc.expectedURL, "Glued URL mismatch for \(tc.raw)")
            XCTAssertTrue(bundle.hasResolvableURL)
            XCTAssertTrue(bundle.captionEvidence.contains(tc.expectedVenue), "Missing '\(tc.expectedVenue)' in '\(bundle.captionEvidence)'")
        }

        let amap = SocialShareTextNormalizer.normalize("https://uri.amap.com/marker?position=121.456,31.199&name=人和馆")
        XCTAssertEqual(amap.primaryURLString, "https://uri.amap.com/marker?position=121.456,31.199&name=人和馆")
        let gmapsPlace = "https://www.google.com/maps/place/台北101/@25.0339,121.5645,17z"
        XCTAssertEqual(SocialShareTextNormalizer.normalize(gmapsPlace).primaryURLString, gmapsPlace)
        let douyinSearch = "https://www.douyin.com/search/武漢熱乾麵"
        XCTAssertEqual(SocialShareTextNormalizer.normalize(douyinSearch).primaryURLString, douyinSearch)

        for kind in ["p", "reel", "reels", "tv"] {
            let original = try XCTUnwrap(URL(string: "https://www.instagram.com/savvysave_/\(kind)/C9xYz123/"))
            let loginWall = try XCTUnwrap(URL(string: "https://www.instagram.com/accounts/login/?next=%2Fsavvysave_%2F\(kind)%2FC9xYz123%2F"))
            let canonical = try XCTUnwrap(URL(string: "https://www.instagram.com/\(kind)/C9xYz123/"))
            XCTAssertEqual(SocialShareURLCanonicalizer.analysisURL(originalURL: original, resolvedURL: loginWall), original)
            XCTAssertEqual(SocialShareURLCanonicalizer.analysisURL(originalURL: original, resolvedURL: canonical), canonical)
        }
    }

    private final class SemanticAnalyzerStub: SocialSemanticAnalyzing {
        var calls: [(String, String?)] = []
        var response: (String, String?) -> SocialSemanticResult
        init(_ response: @escaping (String, String?) -> SocialSemanticResult) { self.response = response }
        func analyze(caption: String, ocrText: String?) async -> SocialSemanticResult {
            calls.append((caption, ocrText)); return response(caption, ocrText)
        }
    }

    private var pikulCaption: String {
        "商業午餐\n火山排骨\n📍初泰Pikul  信義象山門市\n📍臺北市信義區信義路五段122號\n (近捷運象山站2號出口)"
    }
    private func pikulResult(source: String = "caption", matches: [SocialSemanticMapPlace] = [], mapStatus: String = "unverified") -> SocialSemanticResult {
        func field(_ value: String) -> SocialSemanticField { .init(value: value, quote: value, source: source) }
        return .init(status: "ready", venues: [.init(name: field("初泰Pikul"), branch: field("信義象山門市"), address: field("臺北市信義區信義路五段122號"), transport: field("近捷運象山站2號出口"), mapStatus: mapStatus, matches: matches)])
    }
    @MainActor
    func testLinkAnalysisUsesFullSemanticCaptionBeforeOCR() async throws {
        let full = String(repeating: "上下文。", count: 650) + "\n" + pikulCaption + "\n結尾"
        let result = pikulResult(); let analyzer = SemanticAnalyzerStub { _, _ in result }
        let search = CountingAnalysisSearch()
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), publicSourceSearchService: search, captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        var loads = 0
        let candidates = await service.reviewCandidates(fromEvidenceText: full, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { loads += 1; return [] })
        XCTAssertEqual(analyzer.calls.count, 1); XCTAssertEqual(analyzer.calls.first?.0, full)
        XCTAssertEqual(loads, 0); XCTAssertTrue(search.queries.isEmpty)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.candidateName, "初泰Pikul 信義象山門市")
        XCTAssertEqual(candidate.address, "臺北市信義區信義路五段122號")
        XCTAssertEqual(candidate.accessNotes, ["近捷運象山站2號出口"])
        XCTAssertEqual(candidate.sourceText, full); XCTAssertFalse(candidate.hasReliableCoordinates)
        XCTAssertTrue(candidate.missingInfo.contains("Map identity not verified"))
    }
    @MainActor
    func testSemanticSourceLinkSurvivesCandidateReloadAndQuotedUnrelatedURL() async throws {
        let source = "https://instagram.com/p/semantic/"
        let text = pikulCaption + "\nhttps://unrelated.example/menu"
        var result = pikulResult()
        result.venues[0].name.quote = text
        let analyzer = SemanticAnalyzerStub { _, _ in result }
        let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: text, sourceURL: source, thumbnailText: { [] })
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.evidence.first, "Source URL: \(source)")
        // A prior source quote can precede newly merged explicit provenance.
        let review = PlaceReviewCandidate(id: UUID(), captureId: UUID(), name: candidate.candidateName, address: candidate.address,
            city: nil, latitude: nil, longitude: nil,
            evidence: ["Source caption quote: https://unrelated.example/menu"] + candidate.evidence,
            confidence: candidate.confidence, missingInfo: candidate.missingInfo, status: "review", createdAt: Date())
        let reloaded = try JSONDecoder().decode(PlaceReviewCandidate.self, from: JSONEncoder().encode(review))
        XCTAssertEqual(Place.from(reloaded).sourceUrl, source)
        let pending = service.pendingSemanticSource(caption: text, sourceURL: source)
        XCTAssertEqual(pending.evidence.first, "Source URL: \(source)")
        XCTAssertEqual(Place.from(reloaded).note, source)
    }

    @MainActor
    func testLinkAnalysisUnavailablePreservesSourceWithoutRegexOrOCR() async throws {
        let analyzer = SemanticAnalyzerStub { _, _ in .pending }
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        var loads = 0
        let candidates = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { loads += 1; return ["fake"] })
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertTrue(candidate.isSourceOnly); XCTAssertEqual(candidate.reviewState, "analysis_pending")
        XCTAssertEqual(candidate.sourceText, pikulCaption); XCTAssertNil(candidate.latitude); XCTAssertEqual(loads, 0)
        XCTAssertFalse(candidate.shouldRecoverSourceOnServer, "model outage cannot trigger immediate duplicate analysis")
    }
    @MainActor
    func testLinkAnalysisInsufficientTextUsesOCRThroughSameSemanticService() async throws {
        let result = pikulResult(source: "ocr")
        let analyzer = SemanticAnalyzerStub { _, ocr in ocr == nil ? .init(status: "no_place_evidence", venues: []) : result }
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: "", sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [self.pikulCaption] })
        XCTAssertEqual(analyzer.calls.count, 1); XCTAssertEqual(analyzer.calls.last?.1, pikulCaption)
        XCTAssertEqual(candidates.first?.candidateName, "初泰Pikul 信義象山門市"); XCTAssertFalse(candidates.first?.hasReliableCoordinates ?? true)
    }
    @MainActor
    func testLinkAnalysisOCRCannotEraseGroundedCaptionVenue() async throws {
        var partial = pikulResult(); partial.venues[0].address = nil
        for next in [SocialSemanticResult(status: "no_place_evidence", venues: []), .init(status: "ready", venues: []), .pending, pikulResult()] {
            let analyzer = SemanticAnalyzerStub { _, ocr in ocr == nil ? partial : next }
            let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
            let candidates = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [self.pikulCaption] })
            XCTAssertEqual(analyzer.calls.count, 2)
            let candidate = try XCTUnwrap(candidates.first)
            XCTAssertEqual(candidate.candidateName, "初泰Pikul 信義象山門市")
            XCTAssertFalse(candidate.isSourceOnly); XCTAssertFalse(candidate.hasReliableCoordinates)
            if next == pikulResult() { XCTAssertEqual(candidate.address, "臺北市信義區信義路五段122號") }
        }
    }

    @MainActor
    func testLinkAnalysisOCRFailureWithoutCaptionVenueRemainsPending() async throws {
        let analyzer = SemanticAnalyzerStub { _, ocr in ocr == nil ? .init(status: "no_place_evidence", venues: []) : .pending }
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: "", sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [self.pikulCaption] })
        XCTAssertEqual(analyzer.calls.count, 1)
        XCTAssertEqual(candidates.first?.reviewState, "analysis_pending")
        XCTAssertTrue(candidates.first?.isSourceOnly ?? false)
    }

    @MainActor
    func testSemanticSupplementPreservesEveryVenueAndStrongerMapEvidence() {
        let map = SocialSemanticMapPlace(id: "pikul", name: "初泰Pikul", address: "臺北市信義區信義路五段122號", latitude: 25, longitude: 121)
        let original = pikulResult(matches: [map], mapStatus: "matched")
        XCTAssertEqual(original.supplemented(by: pikulResult()), original)
        var multiple = original
        var other = original.venues[0]; other.name.value = "Other venue"; other.name.quote = "Other venue"
        multiple.venues.append(other)
        XCTAssertEqual(multiple.supplemented(by: original), multiple)
        var partial = pikulResult(); partial.venues[0].address = nil
        XCTAssertEqual(partial.supplemented(by: original), original)
        XCTAssertEqual(original.supplemented(by: .init(status: "cancelled", venues: [])).status, "cancelled")
    }

    @MainActor
    func testLinkAnalysisAmbiguousMapsKeepsChoicesAndConfirmation() async throws {
        let maps = ["a", "b"].map { SocialSemanticMapPlace(id: $0, name: "初泰Pikul \($0)", address: "地址\($0)", latitude: 25, longitude: 121) }
        let result = pikulResult(matches: maps, mapStatus: "ambiguous"); let analyzer = SemanticAnalyzerStub { _, _ in result }
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [] })
        XCTAssertEqual(candidates.map(\.candidateName), ["初泰Pikul a", "初泰Pikul b"])
        XCTAssertTrue(candidates.allSatisfy { $0.missingInfo.contains("Choose the correct map candidate") })
    }
    @MainActor
    func testNameOnlyAmbiguousMapsRemainsUnresolved() async throws {
        let maps = ["a", "b"].map { SocialSemanticMapPlace(id: $0, name: "初泰Pikul", address: "地址\($0)", latitude: 25, longitude: 121) }
        var result = pikulResult(matches: maps, mapStatus: "ambiguous")
        result.venues[0].address = nil
        let analyzer = SemanticAnalyzerStub { _, _ in result }
        let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [] })
        XCTAssertEqual(candidates.count, 1)
        let clue = try XCTUnwrap(candidates.first)
        XCTAssertFalse(clue.hasReliableCoordinates); XCTAssertNil(clue.googlePlaceId)
        XCTAssertEqual(clue.address, ""); XCTAssertEqual(clue.reviewState, "unresolved_place_candidate")
        XCTAssertEqual(clue.evidence.filter { $0.hasPrefix("Conflicting map alternative:") }.count, 2)
    }

    @MainActor
    func testSemanticProviderIdentityAndCategorySurviveLocalVaultReload() async throws {
        for (name, type, category) in [("Walmart", "department_store", PlaceCategory.shopping), ("Ritz-Carlton", "lodging", .stay)] {
            let caption = "\(name)\n1 Main Street"
            let match = SocialSemanticMapPlace(id: "provider-\(name)", name: name, address: "1 Main Street", latitude: 25, longitude: 121, types: [type])
            let result = SocialSemanticResult(status: "ready", venues: [.init(
                name: .init(value: name, quote: name, source: "caption"), branch: nil,
                address: .init(value: "1 Main Street", quote: "1 Main Street", source: "caption"), transport: nil,
                mapStatus: "matched", matches: [match])])
            let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: SemanticAnalyzerStub { _, _ in result })
            let results = await service.reviewCandidates(fromEvidenceText: caption, sourceURL: "https://instagram.com/p/provider/", thumbnailText: { [] })
            let pending = try XCTUnwrap(results.first)
            XCTAssertEqual(pending.googlePlaceId, match.id)
            XCTAssertEqual(pending.googleTypes, [type])
            XCTAssertEqual(pending.category, category.rawValue)
            let queued = try JSONDecoder().decode(PendingReviewCandidate.self, from: JSONEncoder().encode(pending))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("vault.json")
            _ = try SaveLocalVaultService(overrideVaultURL: url).saveReviewCandidate(queued)
            let reloaded = try XCTUnwrap(SaveLocalVaultService(overrideVaultURL: url).reviewCandidates().first)
            let codable = try JSONDecoder().decode(PlaceReviewCandidate.self, from: JSONEncoder().encode(reloaded))
            let place = Place.from(codable)
            XCTAssertEqual(place.googlePlaceId, match.id)
            XCTAssertEqual(place.category, category)
            var otherEntity = queued
            otherEntity.googlePlaceId = "different-provider"
            XCTAssertFalse(reloaded.matchesImport(otherEntity))
            _ = try SaveLocalVaultService(overrideVaultURL: url).saveReviewCandidate(otherEntity)
            XCTAssertEqual(try SaveLocalVaultService(overrideVaultURL: url).reviewCandidates().count, 2)
            _ = try SaveLocalVaultService(overrideVaultURL: url).saveReviewCandidate(queued)
            XCTAssertEqual(try SaveLocalVaultService(overrideVaultURL: url).reviewCandidates().count, 2, "same provider repeat reuses its candidate")
        }
    }

    @MainActor
    func testCanonicalSemanticVerificationReusesTheGroundedUnresolvedCandidate() async throws {
        let analyzer = SemanticAnalyzerStub { _, _ in self.pikulResult() }
        let service = SocialLinkReviewCandidateService(socialSemanticAnalyzer: analyzer)
        let initial = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/canonical/", thumbnailText: { [] })
        let unresolved = try XCTUnwrap(initial.first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("vault.json")
        _ = try SaveLocalVaultService(overrideVaultURL: url).saveReviewCandidate(unresolved)
        let old = try XCTUnwrap(SaveLocalVaultService(overrideVaultURL: url).reviewCandidates().first)
        let match = SocialSemanticMapPlace(id: "canonical-pikul", name: "初泰Pikul 信義象山門市", address: "臺北市信義區信義路五段122號, Taiwan", latitude: 25, longitude: 121)
        analyzer.response = { _, _ in self.pikulResult(matches: [match], mapStatus: "matched") }
        let results = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/canonical/", thumbnailText: { [] })
        let verified = try XCTUnwrap(results.first)
        XCTAssertTrue(old.matchesImport(verified))
        var unrelated = verified
        unrelated.semanticSource?.branch = "不同門市"
        XCTAssertFalse(old.matchesImport(unrelated))
        _ = try SaveLocalVaultService(overrideVaultURL: url).saveReviewCandidate(verified)
        let reloaded = try SaveLocalVaultService(overrideVaultURL: url).reviewCandidates()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.id, old.id)
        XCTAssertEqual(reloaded.first?.address, match.address)
        XCTAssertEqual(reloaded.first?.googlePlaceId, match.id)
        XCTAssertTrue(reloaded.first?.hasReliableCoordinates == true)
    }

    @MainActor
    func testLinkAnalysisRejectsUngroundedBackendQuote() async throws {
        var result = pikulResult(); result.venues[0].name.quote = "not in source"
        let analyzer = SemanticAnalyzerStub { _, _ in result }
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(), captionVenueExtractor: nil, socialSemanticAnalyzer: analyzer)
        let candidates = await service.reviewCandidates(fromEvidenceText: pikulCaption, sourceURL: "https://instagram.com/p/semantic/", thumbnailText: { [] })
        XCTAssertTrue(candidates.first?.isSourceOnly ?? false); XCTAssertNil(candidates.first?.latitude)
    }

    @MainActor
    func testBoundedCaptionPreservesLongCaptionVenueAtEndWithoutExpandingBudget() {
        let caption = "A weekend in town.\n" + String(repeating: "The walk was lovely. ", count: 100)
            + "\n📍Aquarela Coffee\nLos Angeles"
        let bounded = SocialCaptionVenueExtractionPolicy.boundedCaption(caption)
        XCTAssertLessThanOrEqual(bounded.count, 1_200)
        XCTAssertTrue(bounded.hasPrefix("A weekend in town."))
        XCTAssertTrue(bounded.hasSuffix("📍Aquarela Coffee\nLos Angeles"))
        XCTAssertTrue(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName("Aquarela Coffee", in: caption))
        XCTAssertFalse(SocialCaptionVenueExtractionPolicy.isAcceptedVenueName("Blue Bottle Coffee", in: caption))
    }

    @MainActor
    func testBoundedCaptionPreservesShortAndUnicodeEvidence() {
        for caption in ["", "📍百年土種參雞湯\n台北市中華路88號", "Café de la Plaza, México"] {
            XCTAssertEqual(SocialCaptionVenueExtractionPolicy.boundedCaption(caption), caption)
        }
        let caption = String(repeating: "一家人👨‍👩‍👧‍👦散步。", count: 300) + "\n📍百年土種參雞湯\n台北市中華路88號"
        let bounded = SocialCaptionVenueExtractionPolicy.boundedCaption(caption)
        XCTAssertEqual(bounded.count, 1_200)
        XCTAssertTrue(bounded.hasSuffix("📍百年土種參雞湯\n台北市中華路88號"))
    }

    // MARK: - Analysis-scoped search recovery and request accounting

    private final class CountingAnalysisResolver: PlaceResolverServiceProtocol {
        var queries: [String] = []
        var diagnostics: [SocialLinkReviewCandidateService.AnalysisSearchDiagnostics] = []
        let answer: (String, Int) throws -> [PlaceProviderMatch]

        init(answer: @escaping (String, Int) throws -> [PlaceProviderMatch]) { self.answer = answer }

        func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceProviderMatch] {
            queries.append(query)
            return try answer(query, queries.count)
        }
    }

    private final class CountingAnalysisSearch: PublicSourceSearchServiceProtocol {
        var queries: [String] = []
        let answer: (String, Int) throws -> [PublicSourceSearchResult]

        init(answer: @escaping (String, Int) throws -> [PublicSourceSearchResult] = { _, _ in [] }) {
            self.answer = answer
        }

        func search(query: String) async throws -> [PublicSourceSearchResult] {
            queries.append(query)
            return try answer(query, queries.count)
        }
    }

    @MainActor
    private func analysisCandidate(address: String = "12 Test Street") -> PendingReviewCandidate {
        PendingReviewCandidate(candidateName: "Juniper Coffee", address: address, category: "food",
            sourceURL: "https://www.instagram.com/reel/fixture/", sourceText: "Coffee venue",
            evidence: ["Venue named in source"], confidence: 0.6, missingInfo: ["Verified coordinates"], savedAt: Date())
    }

    private func analysisMatch(id: String = "venue-1", address: String = "12 Test Street") -> PlaceProviderMatch {
        PlaceProviderMatch(provider: .googlePlaces, id: id, name: "Juniper Coffee", address: address,
            latitude: 47.61, longitude: -122.33, rating: nil, reviewCount: nil, priceLevel: nil,
            types: ["cafe"], coordinateSystem: .wgs84)
    }

    @MainActor
    private func analysisService(resolver: CountingAnalysisResolver, search: CountingAnalysisSearch = CountingAnalysisSearch()) -> SocialLinkReviewCandidateService {
        SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: search, placeResolverService: resolver, captionVenueExtractor: nil,
            analysisDiagnosticsObserver: { resolver.diagnostics.append($0) })
    }

    @MainActor
    private func analysisCounts(_ resolver: CountingAnalysisResolver) -> [String: String] {
        guard let counts = resolver.diagnostics.last else {
            XCTFail("Analysis should report one internal completion snapshot")
            return [:]
        }
        return [
            "analysis_id": counts.analysisID.uuidString,
            "resolver_attempts": String(counts.resolverAttempts),
            "resolver_errors": String(counts.resolverErrors),
            "resolver_cache_hits": String(counts.resolverCacheHits),
            "public_attempts": String(counts.publicAttempts),
            "public_errors": String(counts.publicErrors),
            "public_cache_hits": String(counts.publicCacheHits)
        ]
    }

    @MainActor
    func testAnalysisResolverPreservesEarlierSuccessAfterLaterQueryFailure() async {
        let match = analysisMatch(address: "14 Test Street") // Similar, but not an exact early stop.
        let resolver = CountingAnalysisResolver { _, attempt in
            if attempt == 2 { throw URLError(.timedOut) }
            return attempt == 1 ? [match] : []
        }
        let result = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        XCTAssertEqual(result.reviewState, "map_match_ready")
        XCTAssertEqual(result.address, match.address)
        XCTAssertEqual(resolver.queries.count, 3)
        XCTAssertEqual(analysisCounts(resolver)["resolver_errors"], "1")
        XCTAssertEqual(analysisCounts(resolver)["resolver_attempts"], "3")
    }

    @MainActor
    func testAnalysisResolverContinuesAfterFirstFailureToLaterSuccess() async {
        let match = analysisMatch(address: "14 Test Street")
        let resolver = CountingAnalysisResolver { _, attempt in
            if attempt == 1 { throw URLError(.timedOut) }
            return attempt == 2 ? [match] : []
        }
        let result = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        XCTAssertEqual(result.reviewState, "map_match_ready")
        XCTAssertEqual(result.latitude, match.latitude)
        XCTAssertEqual(resolver.queries.count, 3)
        XCTAssertEqual(analysisCounts(resolver)["resolver_errors"], "1")
    }

    @MainActor
    func testAnalysisResolverAllFailuresAndEmptyResultsStayUnresolved() async {
        for fails in [true, false] {
            let resolver = CountingAnalysisResolver { _, _ in
                if fails { throw URLError(.cannotFindHost) }
                return []
            }
            let result = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
            XCTAssertFalse(result.hasReliableCoordinates)
            XCTAssertNil(result.latitude)
            XCTAssertEqual(resolver.queries.count, 3)
            XCTAssertEqual(analysisCounts(resolver)["resolver_errors"], fails ? "3" : "0")
        }
    }

    @MainActor
    func testAnalysisResolverExactUniqueStreetMatchStopsAfterOneQuery() async {
        var match = analysisMatch()
        match.name = "JÚNIPER coffee"
        match.address = "  12   Test Street  "
        let resolver = CountingAnalysisResolver { _, _ in [match] }
        let result = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        XCTAssertTrue(result.hasReliableCoordinates)
        XCTAssertEqual(resolver.queries.count, 1)
        XCTAssertEqual(analysisCounts(resolver)["resolver_attempts"], "1")
    }

    @MainActor
    func testAnalysisResolverAmbiguousBranchesDoNotStopEarly() async {
        let matches = [analysisMatch(), analysisMatch(id: "other-branch", address: "14 Test Street")]
        let resolver = CountingAnalysisResolver { _, _ in matches }
        _ = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        XCTAssertEqual(resolver.queries.count, 3)
    }

    @MainActor
    func testAnalysisResolverVagueDifferentAndPunctuatedAddressesDoNotStopEarly() async {
        for (address, providerAddress) in [
            ("", "12 Test Street"), ("Seattle", "Seattle"),
            ("12 Test Street", "14 Test Street"),
            ("12 Test Street, Unit 1-2", "12 Test Street, Unit 1/2")
        ] {
            let match = analysisMatch(address: providerAddress)
            let resolver = CountingAnalysisResolver { _, _ in [match] }
            _ = await analysisService(resolver: resolver).refineCandidate(analysisCandidate(address: address))
            XCTAssertGreaterThan(resolver.queries.count, 1, "Must keep searching for \(address)")
        }
    }

    @MainActor
    func testAnalysisResolverExactAddressWithDifferentNameDoesNotStopEarly() async {
        var match = analysisMatch()
        match.name = "Juniper Coffee Annex"
        let resolver = CountingAnalysisResolver { _, _ in [match] }
        _ = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        XCTAssertEqual(resolver.queries.count, 3)
    }

    @MainActor
    func testAnalysisResolverChinaGuardRejectsExactForeignAndGCJ02MatchesBeforeStopping() async {
        var candidate = analysisCandidate(address: "上海市黄浦区广东路59号")
        candidate.sourceURL = "https://www.dianping.com/shop/fixture?isoversea=0"
        let foreign = analysisMatch(id: "foreign", address: candidate.address)
        var gcj = analysisMatch(id: "gcj", address: candidate.address)
        gcj.latitude = 31.23
        gcj.longitude = 121.49
        gcj.coordinateSystem = .gcj02
        var correct = analysisMatch(id: "correct", address: candidate.address)
        correct.latitude = gcj.latitude
        correct.longitude = gcj.longitude
        let responses = [[foreign], [gcj], [correct]]
        let resolver = CountingAnalysisResolver { _, attempt in responses[min(attempt - 1, 2)] }
        let result = await analysisService(resolver: resolver).refineCandidate(candidate)
        XCTAssertEqual(resolver.queries.count, 3)
        XCTAssertEqual(result.latitude, correct.latitude)
        XCTAssertTrue(result.hasReliableCoordinates)
    }

    @MainActor
    func testAnalysisResolverCancellationStopsRemainingQueries() async {
        for cancellation in [CancellationError() as Error, URLError(.cancelled) as Error] {
            let resolver = CountingAnalysisResolver { _, _ in throw cancellation }
            let result = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
            XCTAssertFalse(result.hasReliableCoordinates)
            XCTAssertEqual(resolver.queries.count, 1)
            XCTAssertEqual(analysisCounts(resolver)["resolver_errors"], "0")
        }
    }

    @MainActor
    func testAnalysisTaskCancellationStopsEvenWhenProviderReturnsNormally() async {
        let resolver = CountingAnalysisResolver { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return []
        }
        let service = analysisService(resolver: resolver)
        let candidate = analysisCandidate()
        let result = await Task { await service.refineCandidate(candidate) }.value
        XCTAssertFalse(result.hasReliableCoordinates)
        XCTAssertEqual(resolver.queries.count, 1)
    }

    @MainActor
    func testAnalysisPublicSearchCancellationStopsRecovery() async {
        let search = CountingAnalysisSearch { _, _ in throw URLError(.cancelled) }
        let resolver = CountingAnalysisResolver { _, _ in XCTFail("No provider work after cancellation"); return [] }
        do {
            _ = try await analysisService(resolver: resolver, search: search).recoverReviewCandidates(
                fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/CancellationFixture/")
            XCTFail("Recovery must propagate cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(search.queries.count, 1)
        XCTAssertTrue(resolver.queries.isEmpty)
        XCTAssertEqual(resolver.diagnostics.count, 1, "Cancellation still completes internal reporting")
    }

    @MainActor
    func testAnalysisCachesDuplicateCandidateQueriesWithoutCrossAnalysisLeakage() async throws {
        let publicResults = ["a", "b"].map {
            PublicSourceSearchResult(title: "Juniper Coffee", url: "https://example.com/\($0)", snippet: "Independent coffee venue")
        }
        let search = CountingAnalysisSearch { _, _ in publicResults }
        let match = analysisMatch()
        let resolver = CountingAnalysisResolver { _, _ in [match] }
        let service = analysisService(resolver: resolver, search: search)
        let first = try await service.recoverReviewCandidates(fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/CacheFixture/")
        let candidate = try XCTUnwrap(first.first)
        XCTAssertTrue(candidate.hasReliableCoordinates)
        let counts = analysisCounts(resolver)
        XCTAssertEqual(resolver.diagnostics.count, 1)
        XCTAssertGreaterThan(Int(counts["resolver_cache_hits"] ?? "0") ?? 0, 0)
        XCTAssertEqual(Set(resolver.queries).count, resolver.queries.count)
        XCTAssertEqual(Int(counts["resolver_attempts"] ?? ""), resolver.queries.count)
        XCTAssertEqual(Int(counts["public_attempts"] ?? ""), search.queries.count)
        XCTAssertEqual(counts["public_errors"], "0")
        XCTAssertNotNil(UUID(uuidString: counts["analysis_id"] ?? ""))
        let resolverCount = resolver.queries.count
        let publicCount = search.queries.count
        let second = try await service.recoverReviewCandidates(fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/CacheFixture/")
        XCTAssertEqual(resolver.queries.count, resolverCount * 2)
        XCTAssertEqual(search.queries.count, publicCount * 2)
        XCTAssertNotEqual(analysisCounts(resolver)["analysis_id"], counts["analysis_id"])
        XCTAssertFalse(second.isEmpty)
        XCTAssertEqual(resolver.diagnostics.count, 2, "One snapshot per analysis, not per candidate")
        for item in first + second {
            XCTAssertFalse(item.evidence.contains { $0.contains("analysis_id=") || $0.contains("resolver_attempts=") })
        }
    }

    @MainActor
    func testAnalysisDoesNotCacheFailedResolverQueries() async throws {
        let results = ["a", "b"].map {
            PublicSourceSearchResult(title: "Juniper Coffee", url: "https://example.com/\($0)", snippet: "Independent coffee venue")
        }
        let resolver = CountingAnalysisResolver { _, _ in throw URLError(.timedOut) }
        let first = try await analysisService(resolver: resolver, search: CountingAnalysisSearch { _, _ in results })
            .recoverReviewCandidates(fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/FailureCacheFixture/")
        XCTAssertGreaterThan(resolver.queries.count, Set(resolver.queries).count)
        XCTAssertEqual(analysisCounts(resolver)["resolver_cache_hits"], "0")
        XCTAssertTrue(first.allSatisfy { !$0.hasReliableCoordinates })
    }

    @MainActor
    func testAnalysisPublicSearchKeepsSuccessAcrossIndependentQueryFailures() async throws {
        for failedAttempt in [1, 2] {
            let result = PublicSourceSearchResult(title: "Juniper Coffee", url: "https://example.com/venue", snippet: "Independent coffee venue")
            let search = CountingAnalysisSearch { _, attempt in
                if attempt == failedAttempt { throw URLError(.timedOut) }
                return [result]
            }
            let resolver = CountingAnalysisResolver { _, _ in [] }
            let candidates = try await analysisService(resolver: resolver, search: search).recoverReviewCandidates(
                fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/PublicFailureFixture/")
            let candidate = try XCTUnwrap(candidates.first)
            XCTAssertEqual(candidate.candidateName, "Juniper Coffee")
            XCTAssertFalse(candidate.hasReliableCoordinates)
            XCTAssertGreaterThan(search.queries.count, failedAttempt)
            XCTAssertEqual(analysisCounts(resolver)["public_errors"], "1")
        }
        let search = CountingAnalysisSearch { _, _ in throw URLError(.timedOut) }
        let resolver = CountingAnalysisResolver { _, _ in XCTFail("No fabricated candidate after all search failures"); return [] }
        let candidates = try await analysisService(resolver: resolver, search: search).recoverReviewCandidates(
            fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/AllPublicFailures/")
        XCTAssertTrue(candidates.allSatisfy { $0.isSourceOnly && !$0.hasReliableCoordinates })
        XCTAssertEqual(Int(analysisCounts(resolver)["public_errors"] ?? ""), search.queries.count)
    }

    @MainActor
    func testAnalysisCachesEmptyButNotMalformedResolverResponses() async throws {
        for malformed in [false, true] {
            let results = ["a", "b"].map {
                PublicSourceSearchResult(title: "Juniper Coffee", url: "https://example.com/\($0)", snippet: "Independent coffee venue")
            }
            var invalid = analysisMatch()
            invalid.latitude = .nan
            let resolver = CountingAnalysisResolver { _, _ in malformed ? [invalid] : [] }
            let candidates = try await analysisService(resolver: resolver, search: CountingAnalysisSearch { _, _ in results })
                .recoverReviewCandidates(fromEvidenceText: "", sourceURL: "https://www.instagram.com/reel/EmptyCacheFixture/")
            XCTAssertTrue(candidates.allSatisfy { !$0.hasReliableCoordinates })
            let hits = Int(analysisCounts(resolver)["resolver_cache_hits"] ?? "0") ?? 0
            if malformed { XCTAssertEqual(hits, 0) } else { XCTAssertGreaterThan(hits, 0) }
        }
    }

    @MainActor
    func testAnalysisDiagnosticsNeverEnterCandidateSavedOrSharedNotes() async throws {
        let match = analysisMatch()
        let resolver = CountingAnalysisResolver { _, _ in [match] }
        let candidate = await analysisService(resolver: resolver).refineCandidate(analysisCandidate())
        let snapshot = try XCTUnwrap(resolver.diagnostics.first)
        XCTAssertEqual(resolver.diagnostics.count, 1)
        XCTAssertEqual(snapshot.resolverAttempts, 1)
        XCTAssertTrue(candidate.evidence.contains("Venue named in source"), "User evidence must remain intact")

        let defaultReporterService = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: CountingAnalysisSearch(), placeResolverService: resolver, captionVenueExtractor: nil)
        let loggedCandidate = await defaultReporterService.refineCandidate(analysisCandidate())
        XCTAssertEqual(loggedCandidate.evidence, candidate.evidence, "The production logger must not mutate evidence either")
        for item in [candidate, loggedCandidate] {
            let review = PlaceReviewCandidate(id: UUID(), captureId: nil,
                name: item.candidateName, address: item.address, city: nil,
                latitude: item.latitude, longitude: item.longitude,
                evidence: item.evidence, confidence: item.confidence,
                missingInfo: item.missingInfo, status: "review", createdAt: Date())
            let place = Place.from(review)
            let sharedNote = ShareRoutePayloadSanitizer.publicNote(place.note) ?? ""
            XCTAssertEqual(place.note, "Venue named in source")
            XCTAssertFalse((place.note ?? "").contains("Evidence tier:"))
            XCTAssertFalse((place.note ?? "").contains("Google Places refined match:"))
            XCTAssertFalse((place.note ?? "").contains("Google Places address:"))
            XCTAssertFalse((place.note ?? "").contains("Google Places coordinates:"))
            let persistedCandidate = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
            for text in [persistedCandidate, item.evidence.joined(separator: "\n"), place.note ?? "", sharedNote] {
                for diagnostic in [snapshot.analysisID.uuidString, "analysis_id", "Analysis search counts", "resolver_attempts", "resolver_errors", "resolver_cache_hits", "public_attempts", "public_errors", "public_cache_hits"] {
                    XCTAssertFalse(text.localizedCaseInsensitiveContains(diagnostic), "Internal diagnostics must never become user or shared content")
                }
            }
        }
    }

    @MainActor
    func testLargeThreadsHTMLPast300KBAnd20kUnrelatedJSONNodesExtractsCaption() async throws {
        XCTAssertGreaterThanOrEqual(SocialLinkReviewCandidateService.socialHTMLPrefixByteLimit, 1_600_000)

        let threadsCaption = """
        《圓山站｜大龍峒在地吃這 6 家》
        01 重慶豆漿程｜重慶北路三段335巷32號
        02 大龍峒肉羹｜重慶北路三段297號
        """
        let noiseObjects = (0..<22_000).map { ["k": $0] }
        let noiseJSON = String(decoding: try JSONSerialization.data(withJSONObject: ["relay": noiseObjects]), as: UTF8.self)
        let postJSON = String(decoding: try JSONSerialization.data(withJSONObject: [
            "code": "DgxAOFEj1e1",
            "caption": ["text": threadsCaption]
        ]), as: UTF8.self)
        let padding = String(repeating: "p", count: 320_000)
        let html = """
        <html><head><meta property="og:title" content="Threads 上的 Savvy（@savvysave_）"></head>
        <body><script type="application/json">\(noiseJSON)</script><!--\(padding)--><script type="application/json">\(postJSON)</script></body></html>
        """
        XCTAssertGreaterThan(html.utf8.count, 420_000, "Fixture must exceed legacy 300 KB client cap")

        let postURL = try XCTUnwrap(URL(string: "https://www.threads.com/@savvysave_/post/DgxAOFEj1e1?xmt=abc&slof=1"))
        let analyzer = SemanticAnalyzerStub { caption, _ in
            guard caption.contains("重慶豆漿程") else {
                return SocialSemanticResult(status: "no_place_evidence", venues: [])
            }
            return SocialSemanticResult(
                status: "ready",
                venues: [
                    SocialSemanticVenue(
                        name: SocialSemanticField(value: "重慶豆漿程", quote: "01 重慶豆漿程｜重慶北路三段335巷32號", source: "caption"),
                        branch: nil,
                        address: SocialSemanticField(value: "重慶北路三段335巷32號", quote: "01 重慶豆漿程｜重慶北路三段335巷32號", source: "caption"),
                        transport: nil,
                        mapStatus: "unverified",
                        matches: []
                    )
                ]
            )
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubThreadsMetadataURLProtocol.self]
        StubThreadsMetadataURLProtocol.htmlBody = html
        StubThreadsMetadataURLProtocol.finalURL = postURL
        defer {
            StubThreadsMetadataURLProtocol.htmlBody = ""
            StubThreadsMetadataURLProtocol.finalURL = nil
        }

        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: CountingAnalysisSearch(),
            captionVenueExtractor: nil,
            socialSemanticAnalyzer: analyzer,
            metadataSession: URLSession(configuration: config)
        )

        XCTAssertEqual(service.embeddedSocialCaption(in: html, sourceURL: postURL), threadsCaption)

        let candidates = await service.reviewCandidates(fromSharedText: "https://www.threads.com/share/BAUo3A1Uko")
        XCTAssertEqual(analyzer.calls.count, 1)
        XCTAssertTrue(analyzer.calls.first?.0.contains("重慶豆漿程") == true)
        XCTAssertEqual(candidates.first?.candidateName, "重慶豆漿程")
    }

    private struct OffMainExtractionResult: Sendable {
        let ranOffMain: Bool
        let extracted: String?
        let ocrLines: [String]
    }

    private nonisolated static func checkOffMainExtraction(html: String, postURL: URL) -> OffMainExtractionResult {
        let offMain = !Thread.isMainThread
        let caption = SocialLinkReviewCandidateService.extractEmbeddedSocialCaption(
            in: html,
            sourceURL: postURL,
            includesSocialCaption: true
        )
        let ocr = SocialLinkReviewCandidateService.recognizeThumbnailTextLinesOffMain(from: Data())
        return OffMainExtractionResult(ranOffMain: offMain, extracted: caption, ocrLines: ocr)
    }

    func testThreadsCaptionAndThumbnailOCRHelpersRunOffMainActor() async throws {
        let postURL = try XCTUnwrap(URL(string: "https://www.threads.com/@savvysave_/post/DgxAOFEj1e1"))
        let html = #"<script type="application/json">{"code":"DgxAOFEj1e1","caption":{"text":"重慶豆漿程"}}</script>"#

        let result = await Task.detached(priority: .userInitiated) { () -> OffMainExtractionResult in
            SocialPlacePipelineTests.checkOffMainExtraction(html: html, postURL: postURL)
        }.value

        XCTAssertTrue(result.ranOffMain, "HTML/JSON caption parsing and thumbnail OCR must execute off MainActor")
        XCTAssertEqual(result.extracted, "重慶豆漿程")
        XCTAssertEqual(result.ocrLines, [])
    }

    func testSaveCaptureFlowViewExposesCancelAndTimeoutWithoutTrappingUser() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let captureSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(captureSource.contains(".interactiveDismissDisabled(isConfirmingSinglePlace || isConfirmingBatch)"))
        XCTAssertFalse(captureSource.contains(".interactiveDismissDisabled(isAnalyzing"))
        XCTAssertFalse(captureSource.contains(".interactiveDismissDisabled(isAnalyzing || isConfirmingSinglePlace)"))
        XCTAssertTrue(captureSource.contains("\"capture.cancelAnalyze\""))
        XCTAssertTrue(captureSource.contains("analyzeTimeoutNanoseconds"))
        XCTAssertTrue(captureSource.contains("analyzeTask?.cancel()"))
        XCTAssertTrue(captureSource.contains("activeAnalyzeToken"))
    }

    func testExtractMetaTagMapOffMainResistsReDoSAndHandlesAttributeMatrix() {
        // Adversarial ReDoS payload: missing og:description followed by 300 KB of quote-dense script JSON.
        let quoteDenseBody = String(repeating: #"{"a":"b","c":"d"},"#, count: 16_000)
        let adversarialHTML = """
        <html><head>
        <meta name="bingbot" content="noarchive" />
        <meta content='Reversed &amp; Quoted' property='og:title' />
        <meta property="og:image" content="https://cdn.example.com/cover.png" />
        <meta property="og:title" content="Duplicate Ignored" />
        </head><body><script>\(quoteDenseBody)</script></body></html>
        """
        let started = ProcessInfo.processInfo.systemUptime
        let map = SocialLinkReviewCandidateService.extractMetaTagMapOffMain(in: adversarialHTML)
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - started) * 1000
        XCTAssertLessThan(elapsedMs, 500, "Single-pass head meta scan must never catastrophically backtrack")
        XCTAssertEqual(map["og:title"], "Reversed & Quoted")
        XCTAssertEqual(map["og:image"], "https://cdn.example.com/cover.png")
        XCTAssertNil(map["og:description"])

        // Fragment without </head> still parses cleanly across mixed casing/quotes.
        let fragment = #"<META NAME="Description" CONTENT="台北大安區餐廳">"#
        XCTAssertEqual(
            SocialLinkReviewCandidateService.extractMetaTagMapOffMain(in: fragment)["description"],
            "台北大安區餐廳"
        )

        // Malformed unclosed `<meta ` tags (20,000 repeats = 120 KB) must finish in linear time (<50 ms).
        let unclosedMetas = String(repeating: "<meta ", count: 20_000)
        let unclosedStart = ProcessInfo.processInfo.systemUptime
        let unclosedResult = SocialLinkReviewCandidateService.extractMetaTagMapOffMain(in: unclosedMetas)
        let unclosedMs = (ProcessInfo.processInfo.systemUptime - unclosedStart) * 1000
        XCTAssertTrue(unclosedResult.isEmpty)
        XCTAssertLessThan(unclosedMs, 200, "Unclosed <meta> tags must never trigger quadratic ReDoS")
    }

    @MainActor
    func testTikTokPhotoAndMobileVariantsExtractEmbeddedCaptionAndDescriptor() throws {
        let service = SocialLinkReviewCandidateService(googlePlacesService: EmptyGooglePlacesService())
        let postID = "7650052642089225493"
        let caption = "Kyoto late-night ramen spot: Menbaka Fire Ramen 757-2 Minamiiseyacho"
        let html = """
        <!doctype html><html><head><title>TikTok - Make Your Day</title></head><body>
        <script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" type="application/json">{"__DEFAULT_SCOPE__":{"webapp.video-detail":{"itemInfo":{"itemStruct":{"id":"\(postID)","desc":"\(caption)"}}}}}</script>
        </body></html>
        """

        let urls = [
            "https://www.tiktok.com/@koji_japanese_food/video/\(postID)",
            "https://www.tiktok.com/@koji_japanese_food/photo/\(postID)",
            "https://m.tiktok.com/v/\(postID).html?is_from_webapp=1",
        ]
        for rawURL in urls {
            let url = try XCTUnwrap(URL(string: rawURL))
            XCTAssertEqual(
                service.embeddedSocialCaption(in: html, sourceURL: url),
                caption,
                "Expected embedded TikTok caption for \(rawURL)"
            )

            let receipt = service.reviewCandidatesOrSourceOnly(fromEvidenceText: "", sourceURL: rawURL)
            XCTAssertEqual(receipt.first?.candidateName, "TikTok link", "Unexpected candidate name for \(rawURL)")
            XCTAssertTrue(receipt.first?.isSourceOnly == true)
            XCTAssertTrue(
                receipt.first?.evidenceDiagnostic?.suggestedSearchQueries?.contains { $0.contains(postID) } == true,
                "Expected descriptor query containing \(postID) for \(rawURL)"
            )
        }
    }

    func testFilteredPublicMetadataTitleRejectsTikTokMakeYourDayShellVariants() {
        let genericShells = [
            "TikTok",
            "TikTok - Make Your Day",
            "TikTok – Make Your Day",
            "TikTok — Make Your Day",
            "TikTok | Make Your Day",
            "  tiktok - make your day  ",
            "Instagram",
            "Threads",
        ]
        for shell in genericShells {
            XCTAssertNil(
                SocialLinkReviewCandidateService.filteredPublicMetadataTitle(shell),
                "Expected generic shell title '\(shell)' to be filtered out"
            )
        }

        let realTitles = [
            "TikTok - Best Ramen in Shibuya",
            "Best Ramen on TikTok",
            "Menbaka Fire Ramen Kyoto",
        ]
        for title in realTitles {
            XCTAssertEqual(
                SocialLinkReviewCandidateService.filteredPublicMetadataTitle(title),
                title,
                "Expected real title '\(title)' to be preserved"
            )
        }
    }

    @MainActor
    private func makeThumbnailTestService(
        reelURL: URL,
        title: String,
        ogImageURL: String,
        payload: Data = SocialPlacePipelineTests.tinyValidPNGData(),
        maxBytes: Int = 6_000_000
    ) -> (SocialLinkReviewCandidateService, SemanticAnalyzerStub) {
        let html = """
        <html><head>
        <meta property="og:title" content="\(title)" />
        <meta property="og:image" content="\(ogImageURL)" />
        </head><body></body></html>
        """
        let metadataConfig = URLSessionConfiguration.ephemeral
        metadataConfig.protocolClasses = [StubThreadsMetadataURLProtocol.self]
        StubThreadsMetadataURLProtocol.htmlBody = html
        StubThreadsMetadataURLProtocol.finalURL = reelURL

        let thumbConfig = URLSessionConfiguration.ephemeral
        thumbConfig.protocolClasses = [StubInstagramThumbnailURLProtocol.self]
        StubInstagramThumbnailURLProtocol.reset(payload: payload)

        let analyzer = SemanticAnalyzerStub { _, _ in
            SocialSemanticResult(status: "no_place_evidence", venues: [])
        }
        let service = SocialLinkReviewCandidateService(
            googlePlacesService: EmptyGooglePlacesService(),
            publicSourceSearchService: CountingAnalysisSearch(),
            captionVenueExtractor: nil,
            socialSemanticAnalyzer: analyzer,
            metadataSession: URLSession(configuration: metadataConfig),
            thumbnailSessionConfiguration: thumbConfig,
            thumbnailImageByteLimit: maxBytes
        )
        return (service, analyzer)
    }

    private func resetThumbnailTestStubs() {
        StubThreadsMetadataURLProtocol.htmlBody = ""
        StubThreadsMetadataURLProtocol.finalURL = nil
        StubInstagramThumbnailURLProtocol.reset(payload: Data())
    }

    @MainActor
    func testInstagramReelThumbnailFetchRunsOffMainActorWithoutTrapping() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/Db6JRB6JkOL/?hvrq=MWdtY204Z3F1bzlzaQ=="))
        let (service, _) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Organikally on Instagram: NYC viral pasta spot",
            ogImageURL: "https://cdn.example.com/reel-thumb-redirect.jpg"
        )
        let candidates = await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertTrue(
            StubInstagramThumbnailURLProtocol.requestedURLs.contains("https://cdn.example.com/reel-thumb.png"),
            "SafeThumbnailDataFetcher must follow public redirects and read bytes off MainActor"
        )
    }

    @MainActor
    func testInstagramReelThumbnailUnsafeRedirectRefusedWithoutTrapping() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/UnsafeRedir1/"))
        let (service, _) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Reel without address",
            ogImageURL: "https://cdn.example.com/reel-unsafe.jpg"
        )
        let candidates = await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertFalse(
            StubInstagramThumbnailURLProtocol.requestedURLs.contains { $0.contains("127.0.0.1") },
            "Unsafe loopback redirect must be refused before fetching"
        )
    }

    @MainActor
    func testInstagramReelThumbnailRedirectLoopTerminatesAtMaxRedirects() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/LoopRedir1/"))
        let (service, _) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Looping CDN reel",
            ogImageURL: "https://cdn.example.com/reel-loop-a.jpg"
        )
        let candidates = await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertLessThanOrEqual(
            StubInstagramThumbnailURLProtocol.requestedURLs.count,
            6,
            "Circular redirect storm must stop at maxRedirects instead of looping"
        )
    }

    @MainActor
    func testInstagramReelThumbnailOversizedChunkedBodyAbortsCleanly() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/ChunkedBig1/"))
        let (service, analyzer) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Oversized chunked reel",
            ogImageURL: "https://cdn.example.com/reel-chunked-big.jpg",
            payload: Data(repeating: 0xAA, count: 512),
            maxBytes: 128
        )
        let candidates = await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        XCTAssertFalse(candidates.isEmpty, "Oversized chunked thumbnail must degrade cleanly to source-only")
        XCTAssertEqual(analyzer.calls.count, 1, "Aborted oversized thumbnail must not trigger OCR second pass")
    }

    @MainActor
    func testInstagramReelThumbnailNonImageHTMLResponseRejectedImmediately() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/ExpiredCDN1/"))
        let (service, analyzer) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Expired CDN reel",
            ogImageURL: "https://cdn.example.com/reel-html-wall.jpg",
            payload: Data("<html>Login required</html>".utf8)
        )
        let candidates = await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertEqual(analyzer.calls.count, 1, "Non-image HTML wall must be rejected in didReceive response")
    }

    @MainActor
    func testInstagramReelThumbnailFetchCancellationUnblocksPromptly() async throws {
        defer { resetThumbnailTestStubs() }
        let reelURL = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/CancelMe1/"))
        let (service, _) = makeThumbnailTestService(
            reelURL: reelURL,
            title: "Slow thumbnail reel",
            ogImageURL: "https://cdn.example.com/reel-hang.jpg"
        )
        let startedAt = Date()
        let task = Task { @MainActor in
            await service.reviewCandidates(fromSharedText: reelURL.absoluteString)
        }
        for _ in 0..<40 {
            if StubInstagramThumbnailURLProtocol.requestedURLs.contains("https://cdn.example.com/reel-hang.jpg") {
                break
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        task.cancel()
        let results = await task.value
        let elapsed = Date().timeIntervalSince(startedAt)

        XCTAssertTrue(results.isEmpty, "Cancelled analysis must not emit stale candidates")
        XCTAssertLessThan(elapsed, 3.0, "Cancelling thumbnail fetch must unblock promptly rather than waiting for URLSession timeout")
    }

    @MainActor
    func testClipboardProbableWebURLDetectionHandlesBackgroundCallbackWithoutTrapping() async {
        let captureDetected = await SaveCaptureClipboardAction.detectProbableWebURL { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                completion(.success([.probableWebURL]))
            }
        }
        XCTAssertTrue(captureDetected)

        let liveDetected = await LiveSavedCaptureClipboard.detectProbableWebURL { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                completion(.success([.probableWebURL]))
            }
        }
        XCTAssertTrue(liveDetected)
    }

    func testSafePublicHTTPURLRejectsHostileSSRFVectorsAndAllowsPublicCDNs() throws {
        let forbidden = [
            "file:///etc/passwd",
            "ftp://cdn.example.com/img.jpg",
            "http://localhost/img.jpg",
            "http://localhost./img.jpg",
            "https://foo.localhost./img.jpg",
            "http://printer.local/img.jpg",
            "http://metadata.google.internal/img.jpg",
            "http://0.0.0.0/img.jpg",
            "http://0.1.2.3/img.jpg",
            "http://127.0.0.1/img.jpg",
            "http://127.99.0.1/img.jpg",
            "http://10.0.0.1/img.jpg",
            "http://100.64.0.1/img.jpg",
            "http://100.127.255.254/img.jpg",
            "http://169.254.169.254/latest/meta-data/",
            "http://172.16.0.1/img.jpg",
            "http://172.31.255.254/img.jpg",
            "http://192.168.1.1/img.jpg",
            "http://224.0.0.1/img.jpg",
            "http://240.0.0.1/img.jpg",
            "http://2130706433/img.jpg",
            "http://0x7f000001/img.jpg",
            "http://[::1]/img.jpg",
            "http://[::]/img.jpg",
            "http://[fe80::1]/img.jpg",
            "http://[fc00::1]/img.jpg",
            "http://[fd12::1]/img.jpg",
            "http://[::ffff:127.0.0.1]/img.jpg",
            "http://[::ffff:169.254.169.254]/img.jpg",
        ]
        for raw in forbidden {
            let url = try XCTUnwrap(URL(string: raw), "Invalid test URL: \(raw)")
            XCTAssertFalse(
                SocialLinkReviewCandidateService.isSafePublicHTTPURL(url),
                "Hostile SSRF URL must be rejected: \(raw)"
            )
        }

        let allowed = [
            "https://scontent-phx1-1.cdninstagram.com/v/t51.82787-15/img.jpg",
            "https://100.63.0.1/img.jpg",
            "https://100.128.0.1/img.jpg",
            "https://172.15.0.1/img.jpg",
            "https://172.32.0.1/img.jpg",
            "https://[2606:4700:4700::1111]/img.jpg",
        ]
        for raw in allowed {
            let url = try XCTUnwrap(URL(string: raw), "Invalid test URL: \(raw)")
            XCTAssertTrue(
                SocialLinkReviewCandidateService.isSafePublicHTTPURL(url),
                "Valid public CDN URL must be allowed: \(raw)"
            )
        }
    }

    private static func tinyValidPNGData() -> Data {
        Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xFF, 0xFF, 0x3F,
            0x00, 0x05, 0xFE, 0x02, 0xFE, 0xDC, 0xCC, 0x59,
            0xE7, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
    }

}

private final class StubInstagramThumbnailURLProtocol: URLProtocol {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var storedPayload = Data()
        private var storedRequestedURLs: [String] = []

        func reset(payload: Data) {
            lock.withLock {
                storedPayload = payload
                storedRequestedURLs = []
            }
        }

        func record(_ urlString: String) -> Data {
            lock.withLock {
                storedRequestedURLs.append(urlString)
                return storedPayload
            }
        }

        var requestedURLs: [String] {
            lock.withLock { storedRequestedURLs }
        }
    }

    private static let state = State()

    static func reset(payload: Data) { state.reset(payload: payload) }
    static var requestedURLs: [String] { state.requestedURLs }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://cdn.example.com/reel-thumb.png")!
        let payload = Self.state.record(url.absoluteString)

        if url.path.contains("reel-hang") {
            return
        }

        if url.path.contains("reel-thumb-redirect") {
            let nextURL = URL(string: "https://cdn.example.com/reel-thumb.png")!
            if let redirect = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": nextURL.absoluteString]
            ) {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: nextURL), redirectResponse: redirect)
                return
            }
        }

        if url.path.contains("reel-unsafe") {
            let unsafeURL = URL(string: "http://127.0.0.1/secret.png")!
            if let redirect = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": unsafeURL.absoluteString]
            ) {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: unsafeURL), redirectResponse: redirect)
                return
            }
        }

        if url.path.contains("reel-loop-a") || url.path.contains("reel-loop-b") {
            let nextPath = url.path.contains("reel-loop-a") ? "/reel-loop-b.jpg" : "/reel-loop-a.jpg"
            let nextURL = URL(string: "https://cdn.example.com\(nextPath)")!
            if let redirect = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": nextURL.absoluteString]
            ) {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: nextURL), redirectResponse: redirect)
                return
            }
        }

        if url.path.contains("reel-html-wall") {
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: payload)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        if url.path.contains("reel-chunked-big") {
            // Omit Content-Length so expectedContentLength == -1 (chunked transfer).
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "image/png"]
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let midpoint = payload.count / 2
            client?.urlProtocol(self, didLoad: payload.prefix(midpoint))
            client?.urlProtocol(self, didLoad: payload.dropFirst(midpoint))
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        guard let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "image/png", "Content-Length": "\(payload.count)"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class StubThreadsMetadataURLProtocol: URLProtocol {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var storedHTML = ""
        private var storedFinalURL: URL?

        var htmlBody: String {
            get { lock.withLock { storedHTML } }
            set { lock.withLock { storedHTML = newValue } }
        }

        var finalURL: URL? {
            get { lock.withLock { storedFinalURL } }
            set { lock.withLock { storedFinalURL = newValue } }
        }
    }

    private static let state = State()

    static var htmlBody: String {
        get { state.htmlBody }
        set { state.htmlBody = newValue }
    }

    static var finalURL: URL? {
        get { state.finalURL }
        set { state.finalURL = newValue }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let targetURL = Self.state.finalURL ?? request.url ?? URL(string: "https://www.threads.com")!
        guard let response = HTTPURLResponse(
            url: targetURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=utf-8"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.state.htmlBody.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class StubGeminiURLProtocol: URLProtocol {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var storedResponses: [(statusCode: Int, body: String)] = []
        private var storedRequestCount = 0

        var responses: [(statusCode: Int, body: String)] {
            get { lock.withLock { storedResponses } }
            set { lock.withLock { storedResponses = newValue } }
        }

        var requestCount: Int {
            get { lock.withLock { storedRequestCount } }
            set { lock.withLock { storedRequestCount = newValue } }
        }

        func nextResponse() -> (statusCode: Int, body: String) {
            lock.withLock {
                let index = min(storedRequestCount, max(storedResponses.count - 1, 0))
                storedRequestCount += 1
                return storedResponses.indices.contains(index)
                    ? storedResponses[index]
                    : (statusCode: 500, body: "{}")
            }
        }
    }

    private static let state = State()

    static var responses: [(statusCode: Int, body: String)] {
        get { state.responses }
        set { state.responses = newValue }
    }

    static var requestCount: Int {
        get { state.requestCount }
        set { state.requestCount = newValue }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let stub = Self.state.nextResponse()
        let url = request.url ?? URL(string: "https://generativelanguage.googleapis.com")!
        guard let response = HTTPURLResponse(url: url, statusCode: stub.statusCode, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(stub.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
