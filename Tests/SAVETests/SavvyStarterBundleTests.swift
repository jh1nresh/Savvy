import CoreLocation
import Foundation
import XCTest
@testable import SAVE

@MainActor
final class SavvyStarterBundleTests: XCTestCase {
    private func makePlace(
        id: String,
        savvyPlaceID: String? = nil,
        googlePlaceID: String? = nil,
        name: String,
        category: String = "food",
        lat: Double = 30.2672,
        lng: Double = -97.7431
    ) -> StarterBundlePlace {
        StarterBundlePlace(
            id: id,
            savvyPlaceID: savvyPlaceID,
            googlePlaceID: googlePlaceID,
            name: name,
            address: "123 Congress Ave, Austin, TX",
            city: "Austin",
            category: category,
            latitude: lat,
            longitude: lng,
            summary: nil,
            rating: 4.6,
            reviewCount: 500,
            sourceURL: nil,
            isZeroAdConsensus: savvyPlaceID != nil
        )
    }

    func testNormalizeCategoryHandlesCompoundFoodCafeBarCollisions() {
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("barbecue_restaurant"), "food")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("bbq"), "food")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("sushi_bar"), "food")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("salad_bar"), "food")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("espresso_bar"), "cafe")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("coffee_shop"), "cafe")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("cocktail_bar"), "bar")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("wine_bar"), "bar")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("pub"), "bar")
    }

    func testChainExclusionBlocksChainsAndPreservesIndependentVenues() {
        let excluded = [
            "Starbucks",
            "Starbucks Reserve Roastery",
            "McDonald's",
            "Subway",
            "Chick-fil-A",
            "7-Eleven",
            "星巴克 台北門市",
            "瑞幸咖啡",
            "   ",
        ]
        for name in excluded {
            XCTAssertTrue(StarterBundleFilter.isExcludedChain(name), "Expected excluded chain: \(name)")
        }

        let allowed = [
            "Franklin Barbecue",
            "Houndstooth Coffee",
            "Simple Kaffa",
            "Uchi Austin",
            "Radio Coffee & Beer",
        ]
        for name in allowed {
            XCTAssertFalse(StarterBundleFilter.isExcludedChain(name), "Expected local spot allowed: \(name)")
        }
    }

    func testSelectDiverseDropsInvalidCoordsChainsDuplicatesAndBalancesCategories() {
        let candidates: [StarterBundlePlace] = [
            makePlace(id: "c1", name: "Starbucks", category: "cafe", lat: 30.267, lng: -97.743),
            makePlace(id: "c2", name: "Null Island", category: "food", lat: 0.0, lng: 0.0),
            makePlace(id: "c3", name: "NaN Spot", category: "food", lat: .nan, lng: -97.743),
            makePlace(id: "c4", name: "Out Of Bounds", category: "food", lat: 120.0, lng: -97.743),
            makePlace(id: "p1", name: "Franklin Barbecue", category: "barbecue_restaurant", lat: 30.2701, lng: -97.7313),
            makePlace(id: "p1-dup", name: "  franklin   barbecue ", category: "restaurant", lat: 30.2701, lng: -97.7313),
            makePlace(id: "p2", name: "Uchi", category: "restaurant", lat: 30.2575, lng: -97.7599),
            makePlace(id: "p3", name: "Houndstooth Coffee", category: "coffee_shop", lat: 30.2664, lng: -97.7429),
            makePlace(id: "p4", name: "Midnight Cowboy", category: "cocktail_bar", lat: 30.2672, lng: -97.7401),
        ]

        let selected = StarterBundleFilter.selectDiverse(candidates, limit: 3)
        XCTAssertEqual(selected.map(\.name), ["Franklin Barbecue", "Houndstooth Coffee", "Midnight Cowboy"])
    }

    func testCacheKeySeparatesSameNamedCitiesAtDifferentCoordinates() {
        let portlandOR = SavvyStarterBundleService.cacheKey(
            city: "Portland",
            latitude: 45.5231,
            longitude: -122.6765,
            limit: 6
        )
        let portlandME = SavvyStarterBundleService.cacheKey(
            city: "Portland",
            latitude: 43.6591,
            longitude: -70.2568,
            limit: 6
        )
        XCTAssertNotEqual(portlandOR, portlandME)

        let portlandORSame = SavvyStarterBundleService.cacheKey(
            city: "  portland ",
            latitude: 45.5210,
            longitude: -122.6710,
            limit: 6
        )
        XCTAssertEqual(portlandOR, portlandORSame)
    }

    func testToMapCandidatePreservesCoordinatesCategoryAndEvidence() {
        let item = makePlace(
            id: "gplace:austin_franklin",
            googlePlaceID: "ChIJ_franklin",
            name: "Franklin Barbecue",
            category: "barbecue_restaurant",
            lat: 30.2701,
            lng: -97.7313
        )
        let candidate = item.toMapCandidate()
        XCTAssertEqual(candidate.id, "gplace:austin_franklin")
        XCTAssertEqual(candidate.title, "Franklin Barbecue")
        XCTAssertEqual(candidate.latitude, 30.2701, accuracy: 0.0001)
        XCTAssertEqual(candidate.longitude, -97.7313, accuracy: 0.0001)
        XCTAssertEqual(candidate.category, .food)
        XCTAssertEqual(candidate.rating, 4.6)
        XCTAssertFalse(candidate.evidence.isEmpty)
    }

    func testPropertySelectDiverseInvariantsAcross250SeededTrials() {
        var state: UInt64 = 0x5A77_1234_ABCD
        func nextRand() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0x7FFF_FFFF) / Double(0x8000_0000)
        }

        let names = [
            "Starbucks", "McDonald's", "星巴克", "   ",
            "Franklin BBQ", "franklin   bbq", "Houndstooth Coffee", "Uchi",
            "Simple Kaffa", "Bar Mood", "Loro", "Paperboy", "Midnight Cowboy",
            "Suadero Taco", "Veracruz All Natural",
        ]
        let categories = [
            "barbecue_restaurant", "coffee_shop", "espresso_bar",
            "sushi_bar", "salad_bar", "cocktail_bar", "dessert_shop", "museum",
        ]

        for trial in 0..<250 {
            let count = Int(nextRand() * 24)
            let limit = 1 + Int(nextRand() * 12)
            let candidates = (0..<count).map { idx -> StarterBundlePlace in
                let name = names[Int(nextRand() * Double(names.count))]
                let category = categories[Int(nextRand() * Double(categories.count))]
                let bad = nextRand()
                let lat: Double = bad < 0.1 ? .nan : (bad < 0.2 ? 0 : (bad < 0.25 ? 120 : -80 + nextRand() * 160))
                let lng: Double = bad < 0.2 ? 0 : -170 + nextRand() * 340
                return makePlace(id: "\(trial)-\(idx)", name: name, category: category, lat: lat, lng: lng)
            }

            let out = StarterBundleFilter.selectDiverse(candidates, limit: limit)
            XCTAssertLessThanOrEqual(out.count, min(limit, 10))

            var seen: Set<String> = []
            for item in out {
                XCTAssertTrue(StarterBundleFilter.isUsableCoordinate(latitude: item.latitude, longitude: item.longitude))
                XCTAssertFalse(StarterBundleFilter.isExcludedChain(item.name))
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                XCTAssertTrue(seen.insert(key).inserted)
            }

            // Idempotence
            let again = StarterBundleFilter.selectDiverse(out, limit: limit)
            XCTAssertEqual(again.count, out.count)
        }
    }

    func testBuild252MonochromeCopyReplacesYourWalkAndHardcodedTaipeiShanghaiCTA() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let moseySource = try String(
            contentsOf: root.appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(moseySource.contains("\"Your walk\""), "Confusing 'Your walk' header should be replaced")
        XCTAssertFalse(moseySource.contains("\"Start your walk\""), "Confusing 'Start your walk' CTA should be replaced")
        XCTAssertTrue(moseySource.contains("\"Check-ins\""))

        let librarySource = try String(
            contentsOf: root.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(librarySource.contains("Import Taipei & Shanghai starter pack"))
        XCTAssertTrue(librarySource.contains("Get a starter bundle near you"))
        XCTAssertTrue(librarySource.contains("struct LiveStarterBundleSheet"))
        XCTAssertFalse(librarySource.contains("SaveInkPalette"))
    }

    // MARK: - Covered Cities Catalog & Denied-Location Guidance

    private func makeCanonicalPlace(
        id: String,
        name: String,
        city: String,
        category: String = "restaurant",
        lat: Double,
        lng: Double,
        sourceCount: Int = 3
    ) -> CanonicalPlaceRecord {
        CanonicalPlaceRecord(
            savvyPlaceId: id,
            canonicalName: name,
            localizedNames: CanonicalLocalizedNames(zhHant: name, zhHans: nil, en: name),
            aliases: nil,
            category: category,
            amapTypeCode: nil,
            city: city,
            district: nil,
            address: "\(name) Ave",
            nearestTransit: nil,
            regionJurisdiction: .global,
            canonicalWgs84: CanonicalCoordinate(lat: lat, lng: lng),
            displayGcj02: nil,
            coordPrecision: "rooftop",
            externalRefs: CanonicalExternalRefs(
                amapId: nil,
                googlePlaceId: nil,
                appleMuid: nil,
                overtureId: nil,
                osmId: nil
            ),
            inboundChinaKit: nil,
            unbiasedConsensus: CanonicalSocialConsensus(
                summary: "Zero-ad consensus pick for \(name)",
                highlights: ["Local favorite"],
                caveats: [],
                antiAdBadge: CanonicalAntiAdBadge(
                    zeroPaidAds: true,
                    labelZh: "零業配",
                    labelEn: "Zero Paid Ads",
                    quarantinedCount: 0,
                    verifiedSourceCount: sourceCount
                ),
                sourceCount: sourceCount,
                creatorCount: 1,
                freshnessUpdatedAt: "2026-12-01T00:00:00Z",
                summaryEn: "Zero-ad consensus pick for \(name)"
            ),
            placeInfo: nil,
            packVersion: "test",
            updatedAt: "2026-12-01T00:00:00Z",
            socialLinks: nil
        )
    }

    func testCoveredCitiesDerivedFromCanonicalPlacesSortsDedupesAndFiltersInvalidCoords() throws {
        let records: [CanonicalPlaceRecord] = [
            // Taipei: 3 valid unique places (+ 1 duplicate ID + 2 invalid coords that must be ignored)
            makeCanonicalPlace(id: "tp-1", name: "Simple Kaffa", city: "taipei", lat: 25.0440, lng: 121.5300),
            makeCanonicalPlace(id: "tp-1", name: "Simple Kaffa Dup", city: "taipei", lat: 25.0440, lng: 121.5300),
            makeCanonicalPlace(id: "tp-2", name: "Fuhang Soy Milk", city: "Taipei", lat: 25.0442, lng: 121.5248),
            makeCanonicalPlace(id: "tp-3", name: "Din Tai Fung", city: "taipei", lat: 25.0337, lng: 121.5297),
            makeCanonicalPlace(id: "tp-zero", name: "Null Island Spot", city: "taipei", lat: 0.0, lng: 0.0),
            makeCanonicalPlace(id: "tp-nan", name: "NaN Spot", city: "taipei", lat: .nan, lng: 121.53),
            makeCanonicalPlace(id: "tp-oob", name: "OOB Spot", city: "taipei", lat: 95.0, lng: 121.53),

            // Los Angeles: 2 valid places
            makeCanonicalPlace(id: "la-1", name: "Quarter Sheets", city: "los_angeles", lat: 34.0779, lng: -118.2543),
            makeCanonicalPlace(id: "la-2", name: "Holbox", city: "Los Angeles, CA", lat: 34.0176, lng: -118.2785),

            // Austin: 2 valid places (ties with Los Angeles on count -> "austin" < "los_angeles" alphabetically)
            makeCanonicalPlace(id: "atx-1", name: "Franklin BBQ", city: "austin", lat: 30.2701, lng: -97.7313),
            makeCanonicalPlace(id: "atx-2", name: "Houndstooth", city: "austin", lat: 30.2664, lng: -97.7429),

            // Tokyo: 1 valid place
            makeCanonicalPlace(id: "tyo-1", name: "Le Nougat", city: "tokyo", lat: 35.6693, lng: 139.7649),

            // Empty / invalid-only city must be excluded
            makeCanonicalPlace(id: "empty-city", name: "Ghost", city: "   ", lat: 35.0, lng: 139.0),
            makeCanonicalPlace(id: "bad-city", name: "Bad Seoul", city: "seoul", lat: 0.0, lng: 0.0),
        ]

        let covered = StarterBundleCityPreset.coveredCities(from: records)
        XCTAssertEqual(covered.map(\.id), ["taipei", "austin", "los_angeles", "tokyo"])
        XCTAssertEqual(covered.map(\.placeCount), [3, 2, 2, 1])

        let la = try XCTUnwrap(covered.first(where: { $0.id == "los_angeles" }))
        XCTAssertEqual(la.englishName, "Los Angeles")
        XCTAssertEqual(la.chineseName, "洛杉磯")
        XCTAssertEqual(la.label(language: .english), "Los Angeles")
        XCTAssertEqual(la.label(language: .traditionalChinese), "洛杉磯")
        XCTAssertEqual(la.label(language: .simplifiedChinese), "洛杉矶")
        XCTAssertEqual(la.label(language: .japanese), "ロサンゼルス")
        XCTAssertEqual(la.label(language: .korean), "로스앤젤레스")
        XCTAssertEqual(la.placeCount, 2)
        XCTAssertEqual(la.placeCountLabel(language: .english), "2 spots")
        XCTAssertEqual(la.placeCountLabel(language: .traditionalChinese), "2 間")
        XCTAssertEqual(la.placeCountLabel(language: .simplifiedChinese), "2 家")
        XCTAssertEqual(la.placeCountLabel(language: .japanese), "2件")
        XCTAssertEqual(la.placeCountLabel(language: .korean), "2곳")
        XCTAssertEqual(la.latitude, (34.0779 + 34.0176) * 0.5, accuracy: 0.0001)
        XCTAssertEqual(la.longitude, (-118.2543 + -118.2785) * 0.5, accuracy: 0.0001)

        for city in covered {
            XCTAssertTrue(
                StarterBundleFilter.isUsableCoordinate(latitude: city.latitude, longitude: city.longitude),
                "Expected valid coordinates for \(city.id)"
            )
        }
    }

    func testCoveredCitiesFallsBackCleanlyWhenSnapshotEmptyOrInvalid() {
        let emptyFallback = StarterBundleCityPreset.coveredCities(from: [])
        XCTAssertFalse(emptyFallback.isEmpty)
        XCTAssertTrue(emptyFallback.contains(where: { $0.id == "los_angeles" }))
        XCTAssertTrue(emptyFallback.contains(where: { $0.id == "taipei" }))
        XCTAssertTrue(emptyFallback.contains(where: { $0.id == "tokyo" }))
        for city in emptyFallback {
            XCTAssertTrue(StarterBundleFilter.isUsableCoordinate(latitude: city.latitude, longitude: city.longitude))
        }

        let allInvalid = [
            makeCanonicalPlace(id: "bad-1", name: "Zero", city: "los_angeles", lat: 0, lng: 0),
            makeCanonicalPlace(id: "bad-2", name: "NaN", city: "taipei", lat: .nan, lng: .infinity),
        ]
        let invalidFallback = StarterBundleCityPreset.coveredCities(from: allInvalid)
        XCTAssertEqual(invalidFallback, emptyFallback)
    }

    func testCoveredCitiesDerivedFromBundledCanonicalSnapshotIncludesAllCoveredCitiesAndLosAngeles() throws {
        let store = CanonicalSocialConsensusStore(
            bundle: .main,
            apiBaseURL: nil,
            loadBundledSynchronously: true
        )
        XCTAssertFalse(store.places.isEmpty, "Bundled CanonicalSocialPackSnapshot.json should hydrate places")

        let covered = StarterBundleCityPreset.coveredCities(from: store.places)
        XCTAssertGreaterThanOrEqual(covered.count, 50)

        let la = try XCTUnwrap(covered.first(where: { $0.id == "los_angeles" }))
        XCTAssertEqual(la.englishName, "Los Angeles")
        XCTAssertEqual(la.chineseName, "洛杉磯")
        XCTAssertGreaterThanOrEqual(la.placeCount, 20)
        XCTAssertTrue(StarterBundleFilter.isUsableCoordinate(latitude: la.latitude, longitude: la.longitude))

        // Verify deterministic descending sort by placeCount then alphabetical id.
        for idx in 1..<covered.count {
            let prev = covered[idx - 1]
            let curr = covered[idx]
            XCTAssertGreaterThan(prev.placeCount, 0)
            XCTAssertTrue(
                prev.placeCount > curr.placeCount || (prev.placeCount == curr.placeCount && prev.id < curr.id),
                "Covered cities not deterministically sorted at index \(idx): \(prev.id)(\(prev.placeCount)) vs \(curr.id)(\(curr.placeCount))"
            )
            XCTAssertTrue(StarterBundleFilter.isUsableCoordinate(latitude: curr.latitude, longitude: curr.longitude))
        }
    }

    func testFilterCoveredCitiesSupportsBilingualAliasesAndUncoveredFallback() {
        let catalog: [StarterBundleCityPreset] = [
            StarterBundleCityPreset(id: "taipei", englishName: "Taipei", chineseName: "台北", queryCity: "Taipei", latitude: 25.0439, longitude: 121.5360, placeCount: 793, aliases: ["tpe", "臺北"]),
            StarterBundleCityPreset(id: "new_taipei", englishName: "New Taipei", chineseName: "新北", queryCity: "New Taipei", latitude: 25.0151, longitude: 121.5135, placeCount: 311, aliases: ["新北市"]),
            StarterBundleCityPreset(id: "dallas", englishName: "Dallas", chineseName: "達拉斯", queryCity: "Dallas, TX", latitude: 32.8203, longitude: -96.8027, placeCount: 67, aliases: ["dfw"]),
            StarterBundleCityPreset(id: "new_orleans", englishName: "New Orleans", chineseName: "紐奧良", queryCity: "New Orleans, LA", latitude: 29.9556, longitude: -90.0688, placeCount: 56, aliases: ["nola"]),
            StarterBundleCityPreset(id: "los_angeles", englishName: "Los Angeles", chineseName: "洛杉磯", queryCity: "Los Angeles, CA", latitude: 34.0755, longitude: -118.3143, placeCount: 20, aliases: ["la", "l.a.", "losangeles", "洛杉矶"]),
            StarterBundleCityPreset(id: "las_vegas", englishName: "Las Vegas", chineseName: "拉斯維加斯", queryCity: "Las Vegas, NV", latitude: 36.1098, longitude: -115.1744, placeCount: 21, aliases: ["vegas"]),
            StarterBundleCityPreset(id: "new_york", englishName: "New York", chineseName: "紐約", queryCity: "New York, NY", latitude: 40.7369, longitude: -73.9882, placeCount: 15, aliases: ["nyc", "纽约"]),
        ]

        // Empty / whitespace returns entire catalog in original order.
        XCTAssertEqual(StarterBundleCityPreset.filterCoveredCities(catalog, query: "", language: .english).count, catalog.count)
        XCTAssertEqual(StarterBundleCityPreset.filterCoveredCities(catalog, query: "   \t\n ", language: .traditionalChinese).count, catalog.count)

        // "LA" alias puts Los Angeles first and never falsely matches Dallas or New Orleans, LA.
        let laMatches = StarterBundleCityPreset.filterCoveredCities(catalog, query: "LA", language: .english)
        XCTAssertEqual(laMatches.first?.id, "los_angeles")
        XCTAssertFalse(laMatches.contains(where: { $0.id == "dallas" }))
        XCTAssertFalse(laMatches.contains(where: { $0.id == "new_orleans" }))

        for query in ["  l.a. ", "los angeles", "LOS ANGELES", "los_angeles", "洛杉磯", "洛杉矶"] {
            let matches = StarterBundleCityPreset.filterCoveredCities(catalog, query: query, language: .english)
            XCTAssertEqual(matches.first?.id, "los_angeles", "Expected Los Angeles first for query '\(query)'")
        }

        // Traditional/Simplified/variant Chinese and English queries for Taipei.
        for query in ["taipei", "TAIPEI", "  taipei  ", "台北", "臺北"] {
            let matches = StarterBundleCityPreset.filterCoveredCities(catalog, query: query, language: .traditionalChinese)
            XCTAssertEqual(matches.first?.id, "taipei", "Expected Taipei first for query '\(query)'")
        }

        // Exact covered city matcher routes Enter-key submission for aliases without catching uncovered queries.
        XCTAssertEqual(StarterBundleCityPreset.exactCoveredCityMatch(for: "LA", in: catalog)?.id, "los_angeles")
        XCTAssertEqual(StarterBundleCityPreset.exactCoveredCityMatch(for: "紐約", in: catalog)?.id, "new_york")
        XCTAssertEqual(StarterBundleCityPreset.exactCoveredCityMatch(for: "臺北", in: catalog)?.id, "taipei")
        XCTAssertNil(StarterBundleCityPreset.exactCoveredCityMatch(for: "Reykjavik", in: catalog))

        // Uncovered city returns empty covered-city matches so free-text search fallback triggers.
        XCTAssertTrue(StarterBundleCityPreset.filterCoveredCities(catalog, query: "Reykjavik", language: .english).isEmpty)
        XCTAssertTrue(StarterBundleCityPreset.filterCoveredCities(catalog, query: "雷克雅維克", language: .traditionalChinese).isEmpty)
        XCTAssertTrue(StarterBundleCityPreset.filterCoveredCities(catalog, query: "???", language: .english).isEmpty)
    }

    func testDeniedRestrictedAndFailedLocationStatesEmphasizeCoveredCitiesWithBilingualGuidance() {
        let denied = StarterBundleLocationMode.from(authorizationStatus: .denied)
        XCTAssertEqual(denied, .permissionDenied)
        XCTAssertTrue(denied.emphasizesCoveredCities)
        XCTAssertNotNil(denied.guidanceTitle(language: .english))
        XCTAssertNotNil(denied.guidanceTitle(language: .traditionalChinese))
        XCTAssertTrue(denied.guidanceBody(coveredCityCount: 73, language: .english)?.contains("73") == true)
        XCTAssertTrue(denied.guidanceBody(coveredCityCount: 73, language: .english)?.contains("Nothing is saved until you confirm") == true)
        XCTAssertTrue(denied.guidanceBody(coveredCityCount: 73, language: .traditionalChinese)?.contains("73") == true)
        XCTAssertTrue(denied.guidanceBody(coveredCityCount: 73, language: .traditionalChinese)?.contains("確認之前不會加入任何地點") == true)

        let restricted = StarterBundleLocationMode.from(authorizationStatus: .restricted)
        XCTAssertEqual(restricted, .permissionDenied)
        XCTAssertTrue(restricted.emphasizesCoveredCities)

        let deniedAfterPrompt = StarterBundleLocationMode.from(
            authorizationStatus: .notDetermined,
            lastError: .permissionDenied
        )
        XCTAssertEqual(deniedAfterPrompt, .permissionDenied)
        XCTAssertTrue(deniedAfterPrompt.emphasizesCoveredCities)

        let unavailable = StarterBundleLocationMode.from(
            authorizationStatus: .authorizedWhenInUse,
            lastError: .unavailable
        )
        XCTAssertEqual(unavailable, .locationUnavailable)
        XCTAssertTrue(unavailable.emphasizesCoveredCities)
        for lang in AppLanguage.allCases {
            XCTAssertFalse(denied.guidanceTitle(language: lang)?.isEmpty ?? true)
            XCTAssertTrue(denied.guidanceBody(coveredCityCount: 73, language: lang)?.contains("73") == true)
            XCTAssertFalse(denied.locateButtonTitle(language: lang).isEmpty)
            XCTAssertFalse(unavailable.guidanceTitle(language: lang)?.isEmpty ?? true)
            XCTAssertTrue(unavailable.guidanceBody(coveredCityCount: 73, language: lang)?.contains("73") == true)
            XCTAssertNotEqual(
                unavailable.locateButtonTitle(language: lang),
                StarterBundleLocationMode.ready.locateButtonTitle(language: lang)
            )
        }

        let ready = StarterBundleLocationMode.from(authorizationStatus: .authorizedWhenInUse, lastError: nil)
        XCTAssertEqual(ready, .ready)
        XCTAssertFalse(ready.emphasizesCoveredCities)
        XCTAssertNil(ready.guidanceTitle(language: .english))
        XCTAssertNil(ready.guidanceBody(coveredCityCount: 73, language: .english))
    }

    func testStarterBundleSheetPreservesUserInitiatedOpeningAndAccessibilityIdentifiers() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let librarySource = try String(
            contentsOf: root.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        let requiredIdentifiers = [
            "live.starterBundle.close",
            "live.starterBundle.locate",
            "live.starterBundle.cityField",
            "live.starterBundle.search",
            "live.starterBundle.preset.",
            "live.starterBundle.confirm",
            "live.starterBundle.locationGuidance",
            "live.starterBundle.coveredCities",
            "live.starterBundle.uncoveredSearch",
        ]
        for identifier in requiredIdentifiers {
            XCTAssertTrue(librarySource.contains(identifier), "Missing accessibility identifier: \(identifier)")
        }

        // Empty-state opening must remain user-initiated (starterBundlePresented starts false).
        let mapRootSource = try String(
            contentsOf: root.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("starterBundlePresented = false"))
    }

    func testPropertyBoundaryChecksOnWeirdStringsEmptyCityAndLimitClamping() async {
        // Limit clamping invariant: 3...10
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(-100), 3)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(0), 3)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(2), 3)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(3), 3)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(6), 6)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(10), 10)
        XCTAssertEqual(SavvyStarterBundleService.clampedLimit(999), 10)

        // Prototype / adversarial / emoji / long strings must never crash or produce spurious matches.
        let weirdStrings = [
            "",
            "   ",
            "__proto__",
            "constructor",
            "toString",
            "../../../etc/passwd",
            "<script>alert(1)</script>",
            "🍜🏙️✨",
            "\u{200B}\u{FEFF}",
            String(repeating: "a", count: 500),
            "Los Angeles\n\t\r",
        ]
        let fallbackCatalog = StarterBundleCityPreset.fallbackDefaults
        for raw in weirdStrings {
            _ = StarterBundleCityPreset.normalizeCitySlug(raw)
            let filtered = StarterBundleCityPreset.filterCoveredCities(fallbackCatalog, query: raw, language: .english)
            XCTAssertLessThanOrEqual(filtered.count, fallbackCatalog.count)
            _ = StarterBundleCityPreset.exactCoveredCityMatch(for: raw, in: fallbackCatalog)
            let key = SavvyStarterBundleService.cacheKey(city: raw, latitude: nil, longitude: nil, limit: 6)
            XCTAssertTrue(key.hasSuffix(":l6"))
        }

        // Service limit clamping & offline bundled canonical fallback with 12 Los Angeles places.
        let categories = ["restaurant", "cafe", "dessert", "cocktail_bar", "museum", "shopping"]
        let twelveLAPlaces = (0..<12).map { idx in
            makeCanonicalPlace(
                id: "la-\(idx)",
                name: "LA Independent Spot \(idx)",
                city: "los_angeles",
                category: categories[idx % categories.count],
                lat: 34.05 + Double(idx) * 0.002,
                lng: -118.25 - Double(idx) * 0.002,
                sourceCount: 20 - idx
            )
        }
        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { twelveLAPlaces }
        )

        // Limit below 3 clamps up to 3.
        let lowLimitBundle = await service.fetchStarterBundle(
            city: "Los Angeles, CA",
            latitude: 34.0755,
            longitude: -118.3143,
            limit: 1,
            language: .english
        )
        XCTAssertEqual(lowLimitBundle.source, .savvyConsensus)
        XCTAssertEqual(lowLimitBundle.places.count, 3)

        // Limit above 10 clamps down to 10.
        let highLimitBundle = await service.fetchStarterBundle(
            city: "Los Angeles, CA",
            latitude: 34.0755,
            longitude: -118.3143,
            limit: 25,
            language: .traditionalChinese,
            displayCityLabel: "洛杉磯"
        )
        XCTAssertEqual(highLimitBundle.source, .savvyConsensus)
        XCTAssertEqual(highLimitBundle.cityLabel, "洛杉磯")
        XCTAssertEqual(highLimitBundle.places.count, 10)

        // Empty city with no coordinates returns clean empty bundle with "Nearby" label (no crash).
        let emptyCityBundle = await service.fetchStarterBundle(
            city: "   ",
            latitude: nil,
            longitude: nil,
            limit: 6,
            language: .english
        )
        XCTAssertEqual(emptyCityBundle.cityLabel, "Nearby")
        XCTAssertTrue(emptyCityBundle.places.isEmpty)
    }

    func testCacheKeyAndBundleCacheIsolateLocalizedPlaceNamesAndSummariesAcrossLanguages() async {
        // Every supported AppLanguage must produce a distinct cache key for the same city & coordinates.
        let keys = Set(
            AppLanguage.allCases.map { lang in
                SavvyStarterBundleService.cacheKey(
                    city: "Taipei",
                    latitude: 25.0439,
                    longitude: 121.5360,
                    limit: 6,
                    language: lang
                )
            }
        )
        XCTAssertEqual(keys.count, AppLanguage.allCases.count)

        let bilingualPlace = CanonicalPlaceRecord(
            savvyPlaceId: "tp-localized-1",
            canonicalName: "興波咖啡",
            localizedNames: CanonicalLocalizedNames(
                zhHant: "興波咖啡",
                zhHans: "兴波咖啡",
                en: "Simple Kaffa"
            ),
            aliases: nil,
            category: "cafe",
            amapTypeCode: nil,
            city: "taipei",
            district: "中正區",
            address: "No. 27, Sec. 2, Zhongxiao E. Rd.",
            nearestTransit: nil,
            regionJurisdiction: .global,
            canonicalWgs84: CanonicalCoordinate(lat: 25.0440, lng: 121.5300),
            displayGcj02: nil,
            coordPrecision: "rooftop",
            externalRefs: CanonicalExternalRefs(
                amapId: nil,
                googlePlaceId: nil,
                appleMuid: nil,
                overtureId: nil,
                osmId: nil
            ),
            inboundChinaKit: nil,
            unbiasedConsensus: CanonicalSocialConsensus(
                summary: "台北必去冠軍手沖咖啡",
                highlights: ["Champion barista"],
                caveats: [],
                antiAdBadge: CanonicalAntiAdBadge(
                    zeroPaidAds: true,
                    labelZh: "零業配",
                    labelEn: "Zero Paid Ads",
                    quarantinedCount: 0,
                    verifiedSourceCount: 12
                ),
                sourceCount: 12,
                creatorCount: 4,
                freshnessUpdatedAt: "2026-12-01T00:00:00Z",
                summaryEn: "Award-winning pour-over coffee in Taipei"
            ),
            placeInfo: nil,
            packVersion: "test",
            updatedAt: "2026-12-01T00:00:00Z",
            socialLinks: nil
        )

        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { [bilingualPlace] },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )

        let englishBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .english,
            displayCityLabel: "Taipei"
        )
        XCTAssertEqual(englishBundle.source, .savvyConsensus)
        XCTAssertEqual(englishBundle.places.first?.name, "Simple Kaffa")
        XCTAssertEqual(englishBundle.places.first?.summary, "Award-winning pour-over coffee in Taipei")

        // Switching to Traditional Chinese on the SAME service instance must NOT return stale English cache.
        let zhHantBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .traditionalChinese,
            displayCityLabel: "台北"
        )
        XCTAssertEqual(zhHantBundle.source, .savvyConsensus)
        XCTAssertEqual(zhHantBundle.cityLabel, "台北")
        XCTAssertEqual(zhHantBundle.places.first?.name, "興波咖啡")
        XCTAssertEqual(zhHantBundle.places.first?.summary, "台北必去冠軍手沖咖啡")

        // Switching to Simplified Chinese must return zhHans name rather than stale zhHant or English.
        let zhHansBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .simplifiedChinese,
            displayCityLabel: "台北"
        )
        XCTAssertEqual(zhHansBundle.source, .savvyConsensus)
        XCTAssertEqual(zhHansBundle.places.first?.name, "兴波咖啡")
        XCTAssertEqual(zhHansBundle.places.first?.summary, "台北必去冠軍手沖咖啡")
    }

    func testBundledSlugMatchValidatesCoordinatesSoHomonymCitiesFallThroughToMapKit() async {
        let portlandORPlaces = [
            makeCanonicalPlace(id: "pdx-1", name: "Screen Door", city: "portland", category: "restaurant", lat: 45.5231, lng: -122.6416),
            makeCanonicalPlace(id: "pdx-2", name: "Heart Coffee", city: "portland", category: "cafe", lat: 45.5228, lng: -122.6430),
            makeCanonicalPlace(id: "pdx-3", name: "Salt & Straw", city: "portland", category: "dessert", lat: 45.5267, lng: -122.6987),
        ]
        let portlandMEMapKitFallback = [
            StarterBundlePlace(
                id: "apple:eventide",
                savvyPlaceID: nil,
                googlePlaceID: nil,
                name: "Eventide Oyster Co.",
                address: "86 Middle St, Portland, ME",
                city: "Portland, ME",
                category: "food",
                latitude: 43.6591,
                longitude: -70.2512,
                summary: nil,
                rating: nil,
                reviewCount: nil,
                sourceURL: nil,
                isZeroAdConsensus: false
            ),
            StarterBundlePlace(
                id: "apple:tandem",
                savvyPlaceID: nil,
                googlePlaceID: nil,
                name: "Tandem Coffee + Bakery",
                address: "742 Congress St, Portland, ME",
                city: "Portland, ME",
                category: "cafe",
                latitude: 43.6531,
                longitude: -70.2683,
                summary: nil,
                rating: nil,
                reviewCount: nil,
                sourceURL: nil,
                isZeroAdConsensus: false
            ),
        ]

        var mapKitCalledForCities: [String] = []
        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { portlandORPlaces },
            mapKitPlacesProvider: { city, _, _, _ in
                mapKitCalledForCities.append(city)
                return portlandMEMapKitFallback
            }
        )

        // Portland, ME shares slug "portland" with bundled Portland, OR, but coordinates are ~4,000 km away.
        // Must reject distant Portland, OR records and fall through to Tier 3 MapKit.
        let maineBundle = await service.fetchStarterBundle(
            city: "Portland, ME",
            latitude: 43.6591,
            longitude: -70.2568,
            limit: 6,
            language: .english
        )
        XCTAssertEqual(maineBundle.source, .appleMapsNearby)
        XCTAssertEqual(Set(maineBundle.places.map(\.name)), Set(["Eventide Oyster Co.", "Tandem Coffee + Bakery"]))
        XCTAssertEqual(mapKitCalledForCities, ["Portland, ME"])

        // Portland, OR coordinates match the bundled Portland, OR metro radius and serve zero-ad consensus.
        let oregonBundle = await service.fetchStarterBundle(
            city: "Portland, OR",
            latitude: 45.5231,
            longitude: -122.6765,
            limit: 6,
            language: .english
        )
        XCTAssertEqual(oregonBundle.source, .savvyConsensus)
        XCTAssertEqual(oregonBundle.places.count, 3)
        XCTAssertTrue(oregonBundle.places.contains(where: { $0.name == "Screen Door" }))
        XCTAssertEqual(mapKitCalledForCities, ["Portland, ME"])

        // Without coordinates, bare slug or matching state/country qualifiers resolve bundled Portland, OR cleanly,
        // while conflicting qualifiers (e.g. offline "Portland, ME") must NOT return Portland, OR spots.
        for matchingQuery in ["Portland", "Portland, OR", "Portland, Oregon", "Portland, OR, USA", "Portland, US"] {
            let matchedBundle = await service.fetchStarterBundle(
                city: matchingQuery,
                latitude: nil,
                longitude: nil,
                limit: 6,
                language: .english
            )
            XCTAssertEqual(matchedBundle.source, .savvyConsensus, "Expected bundled Portland, OR for '\(matchingQuery)'")
            XCTAssertEqual(matchedBundle.places.count, 3, "Expected 3 Portland, OR places for '\(matchingQuery)'")
        }

        for conflictingQuery in ["Portland, ME", "Portland, Maine", "Portland, ME, USA", "Portland, UK"] {
            let rejectedBundle = await service.fetchStarterBundle(
                city: conflictingQuery,
                latitude: nil,
                longitude: nil,
                limit: 6,
                language: .english
            )
            XCTAssertEqual(rejectedBundle.source, .localFavorites, "Must reject bundled Portland, OR for '\(conflictingQuery)'")
            XCTAssertTrue(rejectedBundle.places.isEmpty, "Must not return Portland, OR places for '\(conflictingQuery)'")
        }

        // Direct qualifier matcher invariants across US, AU, and Taiwan cities.
        XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Melbourne, VIC", forCitySlug: "melbourne"))
        XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Melbourne, Australia", forCitySlug: "melbourne"))
        XCTAssertFalse(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Melbourne, FL", forCitySlug: "melbourne"))
        XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Austin, TX", forCitySlug: "austin"))
        XCTAssertFalse(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Austin, MN", forCitySlug: "austin"))
        XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Taipei, Taiwan", forCitySlug: "taipei"))
        XCTAssertFalse(StarterBundleCityPreset.matchesGeographicQualifiers(query: "Taipei, Japan", forCitySlug: "taipei"))
    }

    private func makeSocialSource(
        linkId: String,
        savvyPlaceId: String,
        url: String,
        trustTier: String,
        antiShillFlags: [String] = []
    ) -> PlaceSocialSource {
        PlaceSocialSource(
            linkId: linkId,
            savvyPlaceId: savvyPlaceId,
            canonicalUrl: url,
            platform: "threads",
            creatorId: nil,
            creatorHandle: "@localfood",
            creatorDisplayName: "Local Food",
            ownership: "third_party",
            trustTier: trustTier,
            relation: "review",
            antiShillFlags: antiShillFlags,
            viralitySignals: nil,
            evidenceQuote: "Worth the visit",
            extractedFacts: nil,
            sourceTitle: nil,
            publishedAt: "2026-12-01T00:00:00Z",
            freshnessWeight: 1.0,
            attributionRequired: nil,
            mediaRehosted: nil
        )
    }

    private func makeCanonicalPlaceWithLinks(
        id: String,
        name: String,
        city: String,
        category: String,
        lat: Double,
        lng: Double,
        links: [PlaceSocialSource]?
    ) -> CanonicalPlaceRecord {
        CanonicalPlaceRecord(
            savvyPlaceId: id,
            canonicalName: name,
            localizedNames: CanonicalLocalizedNames(zhHant: name, zhHans: nil, en: name),
            aliases: nil,
            category: category,
            amapTypeCode: nil,
            city: city,
            district: nil,
            address: "\(name) St",
            nearestTransit: nil,
            regionJurisdiction: .global,
            canonicalWgs84: CanonicalCoordinate(lat: lat, lng: lng),
            displayGcj02: nil,
            coordPrecision: "rooftop",
            externalRefs: CanonicalExternalRefs(
                amapId: nil,
                googlePlaceId: nil,
                appleMuid: nil,
                overtureId: nil,
                osmId: nil
            ),
            inboundChinaKit: nil,
            unbiasedConsensus: CanonicalSocialConsensus(
                summary: "Zero-ad pick for \(name)",
                highlights: ["Local favorite"],
                caveats: [],
                antiAdBadge: CanonicalAntiAdBadge(
                    zeroPaidAds: true,
                    labelZh: "零業配",
                    labelEn: "Zero Paid Ads",
                    quarantinedCount: 0,
                    verifiedSourceCount: 3
                ),
                sourceCount: 3,
                creatorCount: 1,
                freshnessUpdatedAt: "2026-12-01T00:00:00Z",
                summaryEn: "Zero-ad pick for \(name)"
            ),
            placeInfo: nil,
            packVersion: "test",
            updatedAt: "2026-12-01T00:00:00Z",
            socialLinks: links
        )
    }

    func testBundledStarterBundleSelectsOnlyVerifiedUnbiasedSourceURLs() async {
        let verifiedURL = "https://www.threads.net/@localfood/post/verified-1"
        let mixedPlace = makeCanonicalPlaceWithLinks(
            id: "tp-mixed-links",
            name: "Mixed Links Cafe",
            city: "taipei",
            category: "cafe",
            lat: 25.0440,
            lng: 121.5300,
            links: [
                makeSocialSource(
                    linkId: "q-1",
                    savvyPlaceId: "tp-mixed-links",
                    url: "https://example.com/quarantined",
                    trustTier: "quarantine"
                ),
                makeSocialSource(
                    linkId: "ad-1",
                    savvyPlaceId: "tp-mixed-links",
                    url: "https://example.com/sponsored",
                    trustTier: "verified_creator",
                    antiShillFlags: ["sponsored_hashtag"]
                ),
                makeSocialSource(
                    linkId: "bad-scheme",
                    savvyPlaceId: "tp-mixed-links",
                    url: "javascript:alert(1)",
                    trustTier: "verified_creator"
                ),
                makeSocialSource(
                    linkId: "ok-1",
                    savvyPlaceId: "tp-mixed-links",
                    url: "  \(verifiedURL)  ",
                    trustTier: "verified_creator"
                ),
            ]
        )

        let onlyUnverifiedPlace = makeCanonicalPlaceWithLinks(
            id: "tp-unverified-only",
            name: "All Quarantined Kitchen",
            city: "taipei",
            category: "restaurant",
            lat: 25.0445,
            lng: 121.5310,
            links: [
                makeSocialSource(
                    linkId: "q-2",
                    savvyPlaceId: "tp-unverified-only",
                    url: "https://example.com/quarantined-only",
                    trustTier: "quarantine"
                ),
                makeSocialSource(
                    linkId: "ad-2",
                    savvyPlaceId: "tp-unverified-only",
                    url: "https://example.com/shill-only",
                    trustTier: "verified_viral",
                    antiShillFlags: ["promo_code_or_affiliate_shill"]
                ),
            ]
        )

        let embeddedService = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { [mixedPlace, onlyUnverifiedPlace] },
            verifiedSourcesProvider: { _ in nil },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )

        let bundle = await embeddedService.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0440,
            longitude: 121.5300,
            limit: 6,
            language: .english
        )
        XCTAssertEqual(bundle.source, .savvyConsensus)

        let mixedResult = bundle.places.first(where: { $0.savvyPlaceID == "tp-mixed-links" })
        XCTAssertEqual(mixedResult?.sourceURL, verifiedURL)
        XCTAssertEqual(mixedResult?.toMapCandidate().sourceURL, verifiedURL)

        let unverifiedResult = bundle.places.first(where: { $0.savvyPlaceID == "tp-unverified-only" })
        XCTAssertNil(unverifiedResult?.sourceURL)
        XCTAssertNil(unverifiedResult?.toMapCandidate().sourceURL)

        // Store-backed quarantine eviction: if store's authoritative verifiedSources is empty,
        // starter bundle must not fall back to stale embedded links on CanonicalPlaceRecord.
        let store = CanonicalSocialConsensusStore(
            bundle: .main,
            apiBaseURL: nil,
            loadBundledSynchronously: false
        )
        let staleRecord = makeCanonicalPlaceWithLinks(
            id: "tp-evicted-links",
            name: "Evicted Link Bistro",
            city: "taipei",
            category: "restaurant",
            lat: 25.0450,
            lng: 121.5320,
            links: [
                makeSocialSource(
                    linkId: "old-ok",
                    savvyPlaceId: "tp-evicted-links",
                    url: "https://www.threads.net/@localfood/post/old-link",
                    trustTier: "verified_creator"
                ),
            ]
        )
        store.ingest(places: [staleRecord], links: [], version: "test-v1", overwrite: true)
        XCTAssertEqual(store.resolvedPlace(bySavvyID: "tp-evicted-links")?.verifiedSources.count, 1)
        let replacementQuarantined = makeSocialSource(
            linkId: "new-q",
            savvyPlaceId: "tp-evicted-links",
            url: "https://example.com/now-quarantined",
            trustTier: "quarantine"
        )
        let refreshedWithQuarantinedLink = makeCanonicalPlaceWithLinks(
            id: "tp-evicted-links",
            name: "Evicted Link Bistro",
            city: "taipei",
            category: "restaurant",
            lat: 25.0450,
            lng: 121.5320,
            links: [replacementQuarantined]
        )
        store.ingest(
            places: [refreshedWithQuarantinedLink],
            links: [],
            version: "test-v2",
            overwrite: true,
            authoritativeLinks: true
        )
        XCTAssertEqual(store.resolvedPlace(bySavvyID: "tp-evicted-links")?.verifiedSources, [])

        let storeBackedService = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { store.places },
            verifiedSourcesProvider: { store.resolvedPlace(bySavvyID: $0)?.verifiedSources },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )
        let evictedBundle = await storeBackedService.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0450,
            longitude: 121.5320,
            limit: 6,
            language: .english
        )
        let evictedResult = evictedBundle.places.first(where: { $0.savvyPlaceID == "tp-evicted-links" })
        XCTAssertNotNil(evictedResult)
        XCTAssertNil(evictedResult?.sourceURL)
        XCTAssertNil(evictedResult?.toMapCandidate().sourceURL)
    }

    // MARK: - Wave 2: Food/Travel Focus, Smart Locale Defaults, All-81-City Invariants & Indexed Speed

    func testNormalizeCategoryAndFocusClassificationForNightMarketAndStreetWalk() {
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("night_market"), "night_market")
        XCTAssertEqual(StarterBundleFilter.normalizeCategory("street_walk"), "attraction")
        XCTAssertTrue(StarterBundleFocus.food.matches(rawCategory: "restaurant"))
        XCTAssertTrue(StarterBundleFocus.food.matches(rawCategory: "cafe"))
        XCTAssertTrue(StarterBundleFocus.food.matches(rawCategory: "dessert"))
        XCTAssertTrue(StarterBundleFocus.food.matches(rawCategory: "bar"))
        XCTAssertTrue(StarterBundleFocus.food.matches(rawCategory: "night_market"))
        XCTAssertFalse(StarterBundleFocus.food.matches(rawCategory: "attraction"))
        XCTAssertFalse(StarterBundleFocus.food.matches(rawCategory: "street_walk"))
        XCTAssertFalse(StarterBundleFocus.food.matches(rawCategory: "shopping"))
        XCTAssertFalse(StarterBundleFocus.food.matches(rawCategory: "hotel"))

        XCTAssertTrue(StarterBundleFocus.travel.matches(rawCategory: "attraction"))
        XCTAssertTrue(StarterBundleFocus.travel.matches(rawCategory: "street_walk"))
        XCTAssertTrue(StarterBundleFocus.travel.matches(rawCategory: "shopping"))
        XCTAssertTrue(StarterBundleFocus.travel.matches(rawCategory: "hotel"))
        XCTAssertFalse(StarterBundleFocus.travel.matches(rawCategory: "restaurant"))
        XCTAssertFalse(StarterBundleFocus.travel.matches(rawCategory: "night_market"))
    }

    func testCacheKeySeparatesFocusesWhilePreservingDefaultAllFormat() {
        let allKey = SavvyStarterBundleService.cacheKey(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .traditionalChinese,
            focus: .all
        )
        let foodKey = SavvyStarterBundleService.cacheKey(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .traditionalChinese,
            focus: .food
        )
        let travelKey = SavvyStarterBundleService.cacheKey(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .traditionalChinese,
            focus: .travel
        )
        XCTAssertEqual(Set([allKey, foodKey, travelKey]).count, 3)
        XCTAssertFalse(allKey.contains(":f"))
        XCTAssertTrue(foodKey.hasSuffix(":ffood"))
        XCTAssertTrue(travelKey.hasSuffix(":ftravel"))
    }

    func testCurrentCityRejectsUnusableAndStaleFixes() {
        let now = Date()
        for age in [-10.0, -5.01, -5.0, -2.0, 0, 1, 299.9, 300.0, 301, 3600] {
            for accuracy in [-1.0, 0, 30, 5000, 10000, 10000.1, 15000] {
                let fix = CLLocation(coordinate: .init(latitude: 39.7392, longitude: -104.9903),
                                     altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 0,
                                     timestamp: now.addingTimeInterval(-age))
                let expected = age >= -5.0 && age < 300.0 && (0...10000).contains(accuracy)
                XCTAssertEqual(StarterBundleCityLocator.isUsableFix(fix, now: now), expected,
                               "age=\(age) accuracy=\(accuracy)")
            }
        }
        // Null Island (0, 0) must be rejected even with fresh timestamp and sharp accuracy.
        let nullIsland = CLLocation(coordinate: .init(latitude: 0, longitude: 0), altitude: 0,
                                    horizontalAccuracy: 10, verticalAccuracy: 0, timestamp: now)
        XCTAssertFalse(StarterBundleCityLocator.isUsableFix(nullIsland, now: now))
    }

    func testStarterPreviewFollowsActualCityIndependentOfLanguage() throws {
        struct Snapshot: Decodable { let places: [CanonicalPlaceRecord] }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("SAV-E/Resources/CanonicalSocialPackSnapshot.json")
        let records = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url)).places
        let cities = StarterBundleCityPreset.coveredCities(from: records)
        let service = SavvyStarterBundleService(apiBaseURL: nil, canonicalPlacesProvider: { records },
                                                 verifiedSourcesProvider: { _ in nil })
        for (slug, label, lat, lng) in [("denver", "Denver, CO", 39.7392, -104.9903),
                                        ("taipei", "臺北市", 25.04, 121.54),
                                        ("austin", "Austin, TX", 30.2672, -97.7431)] {
            let city = try XCTUnwrap(cities.first { $0.id == slug })
            let fix = ResolvedCityLocation(cityLabel: label, latitude: lat, longitude: lng)
            let offline = ResolvedCityLocation(cityLabel: "", latitude: lat, longitude: lng)
            XCTAssertEqual(StarterBundleCityPreset.localPreset(for: offline, in: cities)?.id, slug)
            for language in AppLanguage.allCases {
                let pack = try XCTUnwrap(service.preview(for: fix, cities: cities, language: language))
                XCTAssertEqual(pack.cityLabel, city.label(language: language))
                XCTAssertEqual(pack.places.count, 6, slug)
                XCTAssertEqual(Set(pack.places.map(\.id)).count, 6)
                XCTAssertEqual(Set(pack.places.map(\.name)).count, 6)
                for place in pack.places {
                    let record = try XCTUnwrap(records.first { $0.savvyPlaceId == place.savvyPlaceID })
                    XCTAssertEqual(record.city, slug)
                    XCTAssertEqual(place.name, record.displayName(language: language))
                    XCTAssertEqual(place.toMapCandidate().title, place.name)
                    XCTAssertLessThanOrEqual(CanonicalSocialConsensusStore.metersDistance(
                        lat1: lat, lng1: lng, lat2: place.latitude, lng2: place.longitude), 24_000)
                }
            }
        }
        for (lat, lng) in [(0.0, 0.0), (.nan, 1), (0, -130)] {
            let fix = ResolvedCityLocation(cityLabel: "", latitude: lat, longitude: lng)
            XCTAssertNil(service.preview(for: fix, cities: cities, language: .english))
        }
    }

    func testDistantProviderResultsNeverBecomeLocalPicks() async {
        let wrong = makePlace(id: "other", name: "Remote cafe", lat: 31.22, lng: 121.45)
        let local = makePlace(id: "local", name: "Austin cafe")
        let service = SavvyStarterBundleService(apiBaseURL: nil, canonicalPlacesProvider: { [] },
                                                 mapKitPlacesProvider: { _, _, _, _ in [wrong, local] })
        let pack = await service.fetchStarterBundle(city: "Austin", latitude: 30.26, longitude: -97.74)
        XCTAssertEqual(pack.places.map(\.id), ["local"])
    }

    func testAll81SnapshotCitiesAcrossAllFoodTravelFocusesAndPersistentEntryContracts() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let snapshotURL = repoRoot.appendingPathComponent("SAV-E/Resources/CanonicalSocialPackSnapshot.json")
        let snapshotData = try Data(contentsOf: snapshotURL)
        struct SnapshotPayload: Decodable {
            let places: [CanonicalPlaceRecord]
        }
        let decoded = try JSONDecoder().decode(SnapshotPayload.self, from: snapshotData)
        XCTAssertGreaterThanOrEqual(decoded.places.count, 7_000)

        let coveredCities = StarterBundleCityPreset.coveredCities(from: decoded.places)
        XCTAssertEqual(coveredCities.count, 81, "Snapshot must cover all 81 cities")

        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { decoded.places },
            verifiedSourcesProvider: { _ in nil },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )

        var travelCoveredCitiesCount = 0
        for preset in coveredCities {
            for focus in StarterBundleFocus.allCases {
                let bundle = await service.fetchStarterBundle(
                    city: preset.queryCity,
                    latitude: preset.latitude,
                    longitude: preset.longitude,
                    limit: 6,
                    language: .traditionalChinese,
                    displayCityLabel: preset.label(language: .traditionalChinese),
                    focus: focus
                )
                XCTAssertEqual(bundle.focus, focus)
                XCTAssertLessThanOrEqual(bundle.places.count, 6)

                if focus == .all || focus == .food {
                    XCTAssertFalse(bundle.places.isEmpty, "City \(preset.id) must produce places for focus=\(focus.rawValue)")
                }
                if focus == .travel, !bundle.places.isEmpty {
                    travelCoveredCitiesCount += 1
                }

                for place in bundle.places {
                    XCTAssertTrue(
                        focus.matches(rawCategory: place.category),
                        "City \(preset.id) returned non-\(focus.rawValue) category \(place.category)"
                    )
                    XCTAssertTrue(StarterBundleFilter.isUsableCoordinate(latitude: place.latitude, longitude: place.longitude))
                    XCTAssertFalse(StarterBundleFilter.isExcludedChain(place.name))
                }
            }
        }
        XCTAssertGreaterThanOrEqual(travelCoveredCitiesCount, 40, "Travel focus should serve 40+ cities from bundled snapshot")

        // Verify persistent entry points, single root sheet, and zero-silent-save confirmation boundary
        let librarySource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("live.saved.glass.tools.starterBundle"))
        XCTAssertTrue(librarySource.contains("live.trips.starterBundle"))
        XCTAssertTrue(librarySource.contains("live.starterBundle.focus."))
        XCTAssertFalse(librarySource.contains("defaultRegionPreset"))
        XCTAssertFalse(librarySource.contains("LiveStarterPackCatalog"))
        XCTAssertTrue(librarySource.contains("starterPreview = SavvyStarterBundleService.shared.preview"))
        XCTAssertTrue(librarySource.contains("guard locator.isAuthorized"))

        let mapRootSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        let starterSheetCount = mapRootSource.components(separatedBy: ".sheet(isPresented: $starterBundlePresented").count - 1
        XCTAssertEqual(starterSheetCount, 1, "Starter bundle sheet must stay mounted exactly once at root level")
        XCTAssertTrue(mapRootSource.contains("onImportStarterPack: {"))
    }

    private nonisolated final class LegacyMixedTier1URLProtocol: URLProtocol {
        nonisolated(unsafe) static var responseData: Data = Data()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://api.savvy.test/public/v0/starter-pack")!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.responseData)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    func testLegacyMixedTier1ResponseDoesNotStarveTravelFocusWhenTier2HasFullPack() async throws {
        // Simulate an older/un-deployed backend that ignores `?focus=travel` and returns 5 food + 1 attraction.
        let legacyMixedPayload: [String: Any] = [
            "city": "Taipei",
            "source": "savvy_consensus",
            "places": [
                ["id": "r1", "name": "Food 1", "address": "Taipei", "city": "Taipei", "category": "restaurant", "latitude": 25.041, "longitude": 121.531, "is_zero_ad_consensus": true],
                ["id": "r2", "name": "Food 2", "address": "Taipei", "city": "Taipei", "category": "cafe", "latitude": 25.042, "longitude": 121.532, "is_zero_ad_consensus": true],
                ["id": "r3", "name": "Food 3", "address": "Taipei", "city": "Taipei", "category": "dessert", "latitude": 25.043, "longitude": 121.533, "is_zero_ad_consensus": true],
                ["id": "r4", "name": "Food 4", "address": "Taipei", "city": "Taipei", "category": "bar", "latitude": 25.044, "longitude": 121.534, "is_zero_ad_consensus": true],
                ["id": "r5", "name": "Food 5", "address": "Taipei", "city": "Taipei", "category": "night_market", "latitude": 25.045, "longitude": 121.535, "is_zero_ad_consensus": true],
                ["id": "t1", "name": "Lone Attraction", "address": "Taipei", "city": "Taipei", "category": "attraction", "latitude": 25.046, "longitude": 121.536, "is_zero_ad_consensus": true],
            ],
        ]
        LegacyMixedTier1URLProtocol.responseData = try JSONSerialization.data(withJSONObject: legacyMixedPayload)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LegacyMixedTier1URLProtocol.self]
        let mockSession = URLSession(configuration: config)

        let bundledTravelPlaces: [CanonicalPlaceRecord] = [
            makeCanonicalPlace(id: "tp-t1", name: "National Palace Museum", city: "taipei", category: "attraction", lat: 25.1024, lng: 121.5485, sourceCount: 10),
            makeCanonicalPlace(id: "tp-t2", name: "Dadaocheng Street Walk", city: "taipei", category: "street_walk", lat: 25.0558, lng: 121.5097, sourceCount: 9),
            makeCanonicalPlace(id: "tp-t3", name: "Eslite Songyan", city: "taipei", category: "shopping", lat: 25.0443, lng: 121.5612, sourceCount: 8),
            makeCanonicalPlace(id: "tp-t4", name: "Kimpton Da An", city: "taipei", category: "hotel", lat: 25.0412, lng: 121.5453, sourceCount: 7),
            makeCanonicalPlace(id: "tp-t5", name: "Huashan 1914 Park", city: "taipei", category: "attraction", lat: 25.0441, lng: 121.5293, sourceCount: 6),
            makeCanonicalPlace(id: "tp-t6", name: "Xiangshan Trail", city: "taipei", category: "street_walk", lat: 25.0273, lng: 121.5706, sourceCount: 5),
        ]

        let service = SavvyStarterBundleService(
            apiBaseURL: "https://api.savvy.test",
            session: mockSession,
            canonicalPlacesProvider: { bundledTravelPlaces },
            verifiedSourcesProvider: { _ in nil },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )

        let travelBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.0439,
            longitude: 121.5360,
            limit: 6,
            language: .english,
            focus: .travel
        )
        XCTAssertEqual(travelBundle.focus, .travel)
        XCTAssertEqual(travelBundle.source, .savvyConsensus)
        XCTAssertEqual(travelBundle.places.count, 6, "Must backfill full 6-spot Travel pack from Tier 2 instead of starving to 1 spot from legacy Tier 1")
        XCTAssertTrue(travelBundle.places.allSatisfy { StarterBundleFocus.travel.matches(rawCategory: $0.category) })
    }

    func testInPlaceInteriorRecordUpdateInvalidatesCanonicalCityIndexAndBundleCache() async {
        let store = CanonicalSocialConsensusStore(
            bundle: .main,
            apiBaseURL: nil,
            loadBundledSynchronously: false
        )
        let first = makeCanonicalPlace(id: "tp-01", name: "Alpha Kitchen", city: "taipei", category: "restaurant", lat: 25.041, lng: 121.531, sourceCount: 10)
        let interiorOld = makeCanonicalPlace(id: "tp-02", name: "Beta Kitchen", city: "taipei", category: "restaurant", lat: 25.042, lng: 121.532, sourceCount: 2)
        let third = makeCanonicalPlace(id: "tp-03", name: "Gamma Kitchen", city: "taipei", category: "restaurant", lat: 25.043, lng: 121.533, sourceCount: 8)
        let fourth = makeCanonicalPlace(id: "tp-04", name: "Delta Kitchen", city: "taipei", category: "restaurant", lat: 25.044, lng: 121.534, sourceCount: 6)

        let revBefore = store.revision
        store.ingest(places: [first, interiorOld, third, fourth], links: [], version: "test", overwrite: true)
        let revAfterInitial = store.revision
        XCTAssertGreaterThan(revAfterInitial, revBefore)

        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { store.places },
            canonicalRevisionProvider: { store.revision },
            verifiedSourcesProvider: { store.resolvedPlace(bySavvyID: $0)?.verifiedSources },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )

        let initialBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.042,
            longitude: 121.532,
            limit: 3,
            language: .english
        )
        XCTAssertEqual(initialBundle.places.map(\.savvyPlaceID), ["tp-01", "tp-03", "tp-04"])

        // Overwrite interior record `tp-02` in place: same total count (4), same IDs, same first/last packVersion,
        // but higher sourceCount (99) and updated summary/coordinates.
        let interiorUpdated = CanonicalPlaceRecord(
            savvyPlaceId: "tp-02",
            canonicalName: "Beta Kitchen",
            localizedNames: CanonicalLocalizedNames(zhHant: "Beta Kitchen", zhHans: nil, en: "Beta Kitchen"),
            aliases: nil,
            category: "restaurant",
            amapTypeCode: nil,
            city: "taipei",
            district: nil,
            address: "Beta Ave",
            nearestTransit: nil,
            regionJurisdiction: .global,
            canonicalWgs84: CanonicalCoordinate(lat: 25.049, lng: 121.539),
            displayGcj02: nil,
            coordPrecision: "rooftop",
            externalRefs: CanonicalExternalRefs(amapId: nil, googlePlaceId: nil, appleMuid: nil, overtureId: nil, osmId: nil),
            inboundChinaKit: nil,
            unbiasedConsensus: CanonicalSocialConsensus(
                summary: "Refreshed interior summary",
                highlights: ["Updated pick"],
                caveats: [],
                antiAdBadge: CanonicalAntiAdBadge(zeroPaidAds: true, labelZh: "零業配", labelEn: "Zero Paid Ads", quarantinedCount: 0, verifiedSourceCount: 99),
                sourceCount: 99,
                creatorCount: 12,
                freshnessUpdatedAt: "2026-12-12T00:00:00Z",
                summaryEn: "Refreshed interior summary"
            ),
            placeInfo: nil,
            packVersion: "test",
            updatedAt: "2026-12-12T00:00:00Z",
            socialLinks: nil
        )
        store.ingest(places: [interiorUpdated], links: [], version: "test", overwrite: true)
        XCTAssertGreaterThan(store.revision, revAfterInitial, "In-place interior overwrite must bump store revision")

        let refreshedBundle = await service.fetchStarterBundle(
            city: "Taipei",
            latitude: 25.042,
            longitude: 121.532,
            limit: 3,
            language: .english
        )
        XCTAssertEqual(refreshedBundle.places.first?.savvyPlaceID, "tp-02", "Updated interior record must immediately re-rank to #1")
        XCTAssertEqual(refreshedBundle.places.first?.summary, "Refreshed interior summary")
        XCTAssertEqual(refreshedBundle.places.first?.reviewCount, 99)
        XCTAssertEqual(refreshedBundle.places.first?.latitude ?? 0, 25.049, accuracy: 0.0001)

        // Also verify direct custom-array callers (without canonicalRevisionProvider) never serve stale data
        var rawArray = [first, interiorOld, third, fourth]
        let arrayBackedService = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { rawArray },
            verifiedSourcesProvider: { _ in nil },
            mapKitPlacesProvider: { _, _, _, _ in [] }
        )
        let beforeArrayUpdate = await arrayBackedService.fetchStarterBundle(
            city: "Taipei", latitude: 25.042, longitude: 121.532, limit: 3, language: .english
        )
        XCTAssertEqual(beforeArrayUpdate.places.map(\.savvyPlaceID), ["tp-01", "tp-03", "tp-04"])
        rawArray[1] = interiorUpdated
        let afterArrayUpdate = await arrayBackedService.fetchStarterBundle(
            city: "Taipei", latitude: 25.042, longitude: 121.532, limit: 3, language: .english
        )
        XCTAssertEqual(afterArrayUpdate.places.first?.savvyPlaceID, "tp-02")
        XCTAssertEqual(afterArrayUpdate.places.first?.summary, "Refreshed interior summary")
    }

    func testFocusSwitchDuringInFlightCityResolutionPreservesPendingDestination() {
        // Switching focus while GPS locate / city geocoding is in flight must ONLY update
        // `selectedFocus` so the pending city resolution is never cancelled or overwritten by stale city.
        XCTAssertEqual(
            StarterBundleFocusTransition.decide(
                currentFocus: .all,
                newFocus: .travel,
                isResolvingCityTarget: true,
                hasActiveCityTarget: true
            ),
            .updateFocusOnly
        )
        // Once city resolution is idle and an active city exists, switching focus reloads immediately.
        XCTAssertEqual(
            StarterBundleFocusTransition.decide(
                currentFocus: .all,
                newFocus: .food,
                isResolvingCityTarget: false,
                hasActiveCityTarget: true
            ),
            .updateFocusAndReloadActiveCity
        )
        // Without an active city target, switching focus only records the preference.
        XCTAssertEqual(
            StarterBundleFocusTransition.decide(
                currentFocus: .all,
                newFocus: .travel,
                isResolvingCityTarget: false,
                hasActiveCityTarget: false
            ),
            .updateFocusOnly
        )
        // Tapping the already-selected focus is always a no-op.
        XCTAssertEqual(
            StarterBundleFocusTransition.decide(
                currentFocus: .travel,
                newFocus: .travel,
                isResolvingCityTarget: false,
                hasActiveCityTarget: true
            ),
            .ignore
        )
        // If GPS locate fails after focus changed mid-flight, reconcile displayed bundle to new focus.
        XCTAssertTrue(
            StarterBundleFocusTransition.shouldReconcileDisplayedBundleAfterResolutionFailure(
                selectedFocus: .travel,
                displayedBundleFocus: .all,
                hasActiveCityTarget: true
            )
        )
        XCTAssertFalse(
            StarterBundleFocusTransition.shouldReconcileDisplayedBundleAfterResolutionFailure(
                selectedFocus: .all,
                displayedBundleFocus: .all,
                hasActiveCityTarget: true
            )
        )
        XCTAssertFalse(
            StarterBundleFocusTransition.shouldReconcileDisplayedBundleAfterResolutionFailure(
                selectedFocus: .travel,
                displayedBundleFocus: nil,
                hasActiveCityTarget: false
            )
        )
    }

    func testMapKitTier3FiltersByFocusBeforeDiversityTruncation() async {
        // 8 off-focus food places ahead of 6 travel places: filtering MUST run before selectDiverse(limit: 6)
        // so off-focus MapKit results never starve matching Travel spots.
        let offFocusFood = (1...8).map { idx in
            makePlace(id: "mk-food-\(idx)", name: "Local Diner \(idx)", category: "food", lat: 30.267 + Double(idx) * 0.001, lng: -97.743)
        }
        let travelSpots: [StarterBundlePlace] = [
            makePlace(id: "mk-t1", name: "Blanton Museum", category: "attraction", lat: 30.280, lng: -97.737),
            makePlace(id: "mk-t2", name: "Zilker Park", category: "attraction", lat: 30.266, lng: -97.772),
            makePlace(id: "mk-t3", name: "South Congress Books", category: "shopping", lat: 30.249, lng: -97.749),
            makePlace(id: "mk-t4", name: "Hotel San Jose", category: "hotel", lat: 30.250, lng: -97.749),
            makePlace(id: "mk-t5", name: "Barton Springs", category: "attraction", lat: 30.264, lng: -97.771),
            makePlace(id: "mk-t6", name: "BookPeople", category: "shopping", lat: 30.271, lng: -97.752),
        ]
        let combined = offFocusFood + travelSpots

        let selected = SavvyStarterBundleService.selectMapKitStarterPlaces(combined, limit: 6, focus: .travel)
        XCTAssertEqual(selected.count, 6, "Must keep all 6 travel spots instead of truncating after 8 leading food spots")
        XCTAssertTrue(selected.allSatisfy { StarterBundleFocus.travel.matches(rawCategory: $0.category) })

        let service = SavvyStarterBundleService(
            apiBaseURL: nil,
            canonicalPlacesProvider: { [] },
            verifiedSourcesProvider: { _ in nil },
            mapKitPlacesProvider: { _, _, _, _ in combined }
        )
        let bundle = await service.fetchStarterBundle(
            city: "Austin",
            latitude: 30.2672,
            longitude: -97.7431,
            limit: 6,
            language: .english,
            focus: .travel
        )
        XCTAssertEqual(bundle.source, .appleMapsNearby)
        XCTAssertEqual(bundle.places.count, 6)
        XCTAssertTrue(bundle.places.allSatisfy { StarterBundleFocus.travel.matches(rawCategory: $0.category) })
    }
}
