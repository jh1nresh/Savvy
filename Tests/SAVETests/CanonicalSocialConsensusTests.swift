import Foundation
import XCTest
@testable import SAVE

@MainActor
final class CanonicalSocialConsensusTests: XCTestCase {

    // MARK: - Deterministic Seeded PRNG (SplitMix64)

    private struct SeededRNG {
        private var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func nextInt(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(nextUInt64() % span)
        }

        mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
            let unit = Double(nextUInt64() >> 11) / Double(1 << 53)
            return range.lowerBound + unit * (range.upperBound - range.lowerBound)
        }

        mutating func nextBool(probability: Double = 0.5) -> Bool {
            nextDouble(in: 0...1) < probability
        }

        mutating func pick<T>(_ items: [T]) -> T {
            items[nextInt(in: 0...(items.count - 1))]
        }
    }

    // MARK: - Test Factories

    private func makeStore(
        apiBaseURL: String? = nil,
        session: URLSession = .shared
    ) -> CanonicalSocialConsensusStore {
        let suiteName = "savvy.consensus.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return CanonicalSocialConsensusStore(
            bundle: Bundle(for: Self.self),
            apiBaseURL: apiBaseURL,
            session: session,
            feedbackDefaults: defaults,
            loadBundledSynchronously: true
        )
    }

    private func makePlace(
        id: String,
        name: String = "測試店",
        enName: String? = "Test Shop",
        city: String = "taipei",
        jurisdiction: CanonicalJurisdiction = .tw,
        lat: Double = 25.033,
        lng: Double = 121.565,
        address: String = "台北市大安區測試路1號",
        district: String = "大安區",
        sourceCount: Int = 2,
        creatorCount: Int = 2,
        summary: String = "中文摘要",
        summaryEn: String? = "English summary",
        highlightsEn: [String]? = ["Great broth"],
        caveatsEn: [String]? = ["Cash only"],
        mustOrder: [CanonicalMustOrderDish]? = [CanonicalMustOrderDish(en: "Beef Noodles", local: "牛肉麵")],
        freshnessScore: Double? = 0.9,
        updatedAt: String = "2026-12-07T12:00:00Z",
        chinaKit: InboundChinaKit? = nil,
        placeInfo: CanonicalPlaceInfo? = nil,
        socialLinks: [PlaceSocialSource]? = nil
    ) -> CanonicalPlaceRecord {
        CanonicalPlaceRecord(
            savvyPlaceId: id,
            canonicalName: name,
            localizedNames: CanonicalLocalizedNames(zhHant: name, zhHans: name, en: enName),
            aliases: nil,
            category: "restaurant",
            amapTypeCode: nil,
            city: city,
            district: district,
            address: address,
            nearestTransit: "忠孝復興站",
            regionJurisdiction: jurisdiction,
            canonicalWgs84: CanonicalCoordinate(lat: lat, lng: lng),
            displayGcj02: jurisdiction == .cnMainland ? CanonicalCoordinate(lat: lat + 0.002, lng: lng + 0.004) : nil,
            coordPrecision: "rooftop",
            externalRefs: CanonicalExternalRefs(amapId: nil, googlePlaceId: nil, appleMuid: nil, overtureId: nil, osmId: nil),
            inboundChinaKit: chinaKit,
            unbiasedConsensus: CanonicalSocialConsensus(
                summary: summary,
                highlights: ["亮點"],
                caveats: ["提醒"],
                antiAdBadge: CanonicalAntiAdBadge(
                    zeroPaidAds: true,
                    labelZh: "無業配共識",
                    labelEn: "Ad-free",
                    quarantinedCount: 0,
                    verifiedSourceCount: sourceCount
                ),
                sourceCount: sourceCount,
                creatorCount: creatorCount,
                platformBreakdown: ["threads": sourceCount],
                freshnessUpdatedAt: updatedAt,
                freshnessScore: freshnessScore,
                summaryEn: summaryEn,
                highlightsEn: highlightsEn,
                caveatsEn: caveatsEn,
                mustOrder: mustOrder
            ),
            placeInfo: placeInfo,
            packVersion: "test-v1",
            updatedAt: updatedAt,
            socialLinks: socialLinks
        )
    }

    private func makeLink(
        id: String,
        placeId: String,
        url: String = "https://www.threads.net/@local/post/123",
        platform: String = "threads",
        handle: String = "@local",
        trustTier: String = "verified_creator",
        antiShillFlags: [String] = [],
        freshnessWeight: Double = 0.9,
        publishedAt: String = "2026-11-01T00:00:00Z"
    ) -> PlaceSocialSource {
        PlaceSocialSource(
            linkId: id,
            savvyPlaceId: placeId,
            canonicalUrl: url,
            platform: platform,
            creatorId: "creator_\(handle)",
            creatorHandle: handle,
            creatorDisplayName: handle,
            ownership: "external_public",
            trustTier: trustTier,
            relation: "same_place",
            antiShillFlags: antiShillFlags,
            viralitySignals: nil,
            evidenceQuote: "Great noodles",
            extractedFacts: nil,
            sourceTitle: nil,
            publishedAt: publishedAt,
            freshnessWeight: freshnessWeight,
            attributionRequired: true,
            mediaRehosted: false
        )
    }

    private func makeChinaKit() -> InboundChinaKit {
        InboundChinaKit(
            zhTaxiCard: "上海市黄浦区南京东路1号",
            nearestMetroExit: "南京东路站2号口",
            paymentSupport: ["alipay_foreign_card", "wechat_pay_foreign_card"],
            orderingMode: "qr_table_order",
            bookingFriction: "walk_in_ok",
            amapMapUrl: "https://uri.amap.com/marker?position=121.49,31.24"
        )
    }

    // MARK: - Property Test 1: Quarantine & Anti-Shill Zero-Leak Invariant

    func testProperty_QuarantineAndAntiShillNeverLeak() {
        var rng = SeededRNG(seed: 0x5A771_0001)
        let store = makeStore()

        let tiers = ["verified_creator", "verified_viral", "quarantine", "Quarantine", "spam", ""]
        let flagPools: [[String]] = [
            [],
            ["sponsored_hashtag"],
            ["promo_code_or_affiliate_shill"],
            ["brand_self_promo", "opening_promo_burst"],
            [""]
        ]
        let urls = [
            "https://www.threads.net/@food/post/1",
            "http://example.com/review",
            "javascript:alert(1)",
            "file:///etc/passwd",
            "https://user:pass@evil.example/post",
            "https://",
            "",
            "not a url"
        ]

        for trial in 0..<200 {
            let placeID = "prop_q_\(trial)"
            var links: [PlaceSocialSource] = []
            for j in 0..<6 {
                links.append(makeLink(
                    id: "lnk_\(trial)_\(j)",
                    placeId: placeID,
                    url: rng.pick(urls),
                    trustTier: rng.pick(tiers),
                    antiShillFlags: rng.pick(flagPools)
                ))
            }
            let place = makePlace(id: placeID, sourceCount: 0, creatorCount: 0, socialLinks: nil)
            store.ingest(places: [place], links: links, version: "v1", overwrite: false)

            guard let resolved = store.resolvedPlace(bySavvyID: placeID) else {
                XCTFail("Missing ingested place \(placeID)")
                continue
            }
            for source in resolved.verifiedSources {
                XCTAssertTrue(source.trustTier == "verified_creator" || source.trustTier == "verified_viral")
                XCTAssertTrue(source.antiShillFlags.isEmpty)
                XCTAssertNotNil(source.externalURL)
                XCTAssertNil(source.externalURL?.user)
                XCTAssertNil(source.externalURL?.password)
                XCTAssertTrue(["http", "https"].contains(source.externalURL?.scheme?.lowercased() ?? ""))
            }
        }

        // Regression test (Counterexample #1): overwrite=true with explicit empty/all-quarantined socialLinks
        // MUST evict previously stored links instead of keeping stale links!
        let evictionID = "evict_quarantined_place"
        let validLink = makeLink(id: "lnk_good", placeId: evictionID)
        store.ingest(
            places: [makePlace(id: evictionID, socialLinks: [validLink])],
            links: [],
            version: "v1",
            overwrite: false
        )
        XCTAssertEqual(store.resolvedPlace(bySavvyID: evictionID)?.verifiedSources.count, 1)

        let quarantinedReplacement = makeLink(id: "lnk_bad", placeId: evictionID, trustTier: "quarantine")
        store.ingest(
            places: [makePlace(id: evictionID, sourceCount: 0, socialLinks: [quarantinedReplacement])],
            links: [],
            version: "v2",
            overwrite: true
        )
        XCTAssertTrue(
            store.resolvedPlace(bySavvyID: evictionID)?.verifiedSources.isEmpty == true,
            "Explicit overwrite with only quarantined links must evict previously cached links"
        )
    }

    // MARK: - Property Test 2: Jurisdiction & Coordinate Safety Invariants

    func testProperty_JurisdictionAndCoordinateInvariants() {
        var rng = SeededRNG(seed: 0x5A771_0002)
        let store = makeStore()
        let jurisdictions: [CanonicalJurisdiction] = [.tw, .hkMo, .global, .cnMainland]
        let badCoords: [(Double, Double)] = [
            (0, 0), (.nan, 121.5), (25.0, .nan), (.infinity, 121.5),
            (25.0, -.infinity), (90.001, 121.5), (-90.1, 121.5),
            (25.0, 180.001), (25.0, -180.1), (1e20, -1e20)
        ]

        var badIDs = Set<String>()
        for trial in 0..<150 {
            let jur = rng.pick(jurisdictions)
            let isBad = trial % 3 == 0
            let (lat, lng): (Double, Double) = isBad
                ? rng.pick(badCoords)
                : (rng.nextDouble(in: 21.8...40.5), rng.nextDouble(in: 103.0...122.0))
            let id = "jur_\(trial)"
            if isBad { badIDs.insert(id) }

            let place = makePlace(
                id: id,
                jurisdiction: jur,
                lat: lat,
                lng: lng,
                chinaKit: makeChinaKit()
            )
            XCTAssertEqual(place.canonicalWgs84.isValid, !isBad)
            store.ingest(places: [place], links: [], version: "v1", overwrite: true)

            let resolved = store.resolvedPlace(bySavvyID: id)
            if jur == .cnMainland {
                XCTAssertNotNil(resolved?.chinaKit, "CN_MAINLAND place should expose chinaKit")
            } else {
                XCTAssertNil(resolved?.chinaKit, "Non-mainland jurisdiction \(jur) must NEVER expose chinaKit")
            }
        }

        // Invalid-coordinate places must never crash discoveryPlaces and must never appear in results.
        let worldHits = store.discoveryPlaces(in: (minLat: -90, minLng: -180, maxLat: 90, maxLng: 180), limit: 500)
        for hit in worldHits {
            XCTAssertFalse(badIDs.contains(hit.place.savvyPlaceId))
            XCTAssertTrue(hit.place.canonicalWgs84.isValid)
        }
    }

    // MARK: - Property Test 3: Spatial Grid Parity vs Independent Brute-Force Oracle

    func testProperty_SpatialGridParityAgainstBruteForceOracle() {
        var rng = SeededRNG(seed: 0x5A771_0003)
        let store = makeStore()

        // Generate 220 diverse places including exact 0.05° grid boundaries, antimeridian, and poison NaN coords.
        var seededPlaces: [CanonicalPlaceRecord] = []
        let boundaryCoords: [(Double, Double)] = [
            (25.00, 121.50), (25.05, 121.55), (25.10, 121.60),
            (31.20, 121.45), (31.25, 121.50),
            (24.5, 179.98), (24.5, -179.98),
            (.nan, 121.5), (0, 0), (95.0, 121.5)
        ]
        for (idx, coord) in boundaryCoords.enumerated() {
            seededPlaces.append(makePlace(
                id: "bnd_\(idx)",
                lat: coord.0,
                lng: coord.1,
                sourceCount: rng.nextInt(in: 0...15),
                creatorCount: rng.nextInt(in: 0...10),
                summaryEn: rng.nextBool() ? "English \(idx)" : nil,
                highlightsEn: nil,
                caveatsEn: nil,
                mustOrder: rng.nextBool() ? [CanonicalMustOrderDish(en: "Dish", local: "菜")] : [],
                freshnessScore: rng.nextDouble(in: 0...1)
            ))
        }
        for i in 0..<210 {
            seededPlaces.append(makePlace(
                id: "syn_\(String(format: "%03d", i))",
                lat: rng.nextDouble(in: 21.9...32.0),
                lng: rng.nextDouble(in: 119.5...122.2),
                sourceCount: rng.nextInt(in: 0...25),
                creatorCount: rng.nextInt(in: 0...12),
                summary: rng.nextBool(probability: 0.8) ? "摘要 \(i)" : "",
                summaryEn: rng.nextBool(probability: 0.7) ? "Summary \(i)" : nil,
                highlightsEn: nil,
                caveatsEn: nil,
                mustOrder: rng.nextBool(probability: 0.5) ? [CanonicalMustOrderDish(en: "Item \(i)", local: "品項\(i)")] : [],
                freshnessScore: rng.nextDouble(in: 0...1)
            ))
        }
        store.ingest(places: seededPlaces, links: [], version: "v1", overwrite: true)

        func bruteForceOracle(
            bbox: (minLat: Double, minLng: Double, maxLat: Double, maxLng: Double),
            limit: Int,
            reviewedOnly: Bool
        ) -> [String] {
            guard limit > 0,
                  bbox.minLat.isFinite, bbox.maxLat.isFinite,
                  bbox.minLng.isFinite, bbox.maxLng.isFinite else { return [] }
            let lowLat = max(-90.0, min(90.0, min(bbox.minLat, bbox.maxLat)))
            let highLat = max(-90.0, min(90.0, max(bbox.minLat, bbox.maxLat)))
            let crosses = bbox.minLng > bbox.maxLng
            let minLng = max(-180.0, min(180.0, bbox.minLng))
            let maxLng = max(-180.0, min(180.0, bbox.maxLng))

            let filtered = store.allResolved().filter { res in
                let c = res.place.canonicalWgs84
                guard c.isValid, c.lat >= lowLat, c.lat <= highLat else { return false }
                let inLng = crosses ? (c.lng >= minLng || c.lng <= maxLng) : (c.lng >= minLng && c.lng <= maxLng)
                guard inLng else { return false }
                if reviewedOnly && res.effectiveSourceCount == 0 && !res.consensus.hasSubstantiveContent { return false }
                return true
            }.sorted { lhs, rhs in
                let lr = lhs.effectiveSourceCount > 0
                let rr = rhs.effectiveSourceCount > 0
                if lr != rr { return lr }
                if lhs.effectiveSourceCount != rhs.effectiveSourceCount { return lhs.effectiveSourceCount > rhs.effectiveSourceCount }
                if lhs.hasEnglishConsensus != rhs.hasEnglishConsensus { return lhs.hasEnglishConsensus }
                if lhs.hasMustOrder != rhs.hasMustOrder { return lhs.hasMustOrder }
                if lhs.effectiveCreatorCount != rhs.effectiveCreatorCount { return lhs.effectiveCreatorCount > rhs.effectiveCreatorCount }
                let lf = lhs.consensus.freshnessScore ?? 0
                let rf = rhs.consensus.freshnessScore ?? 0
                if lf != rf { return lf > rf }
                return lhs.place.savvyPlaceId.utf8.lexicographicallyPrecedes(rhs.place.savvyPlaceId.utf8)
            }
            return filtered.prefix(limit).map(\.place.savvyPlaceId)
        }

        // Adversarial bboxes (including huge finite values that would overflow un-clamped Int(floor(...)), NaN, inverted, antimeridian)
        let adversarialBBoxes: [(Double, Double, Double, Double)] = [
            (.nan, 121.0, 25.5, 122.0),
            (25.0, .infinity, 25.5, 122.0),
            (-1e12, -1e12, 1e12, 1e12),
            (25.10, 121.50, 25.00, 121.60), // inverted lat
            (25.05, 121.55, 25.05, 121.55), // exact zero-area grid boundary point
            (24.0, 179.9, 25.0, -179.9),    // antimeridian wrap
            (10.0, 140.0, 11.0, 141.0),     // empty ocean
            (-90.0, -180.0, 90.0, 180.0)    // full world
        ]
        for b in adversarialBBoxes {
            for limit in [0, 1, 10, 60] {
                for reviewedOnly in [false, true] {
                    let bbox = (minLat: b.0, minLng: b.1, maxLat: b.2, maxLng: b.3)
                    let actual = store.discoveryPlaces(in: bbox, limit: limit, reviewedOnly: reviewedOnly).map(\.place.savvyPlaceId)
                    let expected = bruteForceOracle(bbox: bbox, limit: limit, reviewedOnly: reviewedOnly)
                    XCTAssertEqual(actual, expected, "Parity mismatch on adversarial bbox \(b) limit=\(limit) reviewedOnly=\(reviewedOnly)")
                }
            }
        }

        // 200 randomized viewports spanning single-cell, multi-cell, and wide zooms
        for _ in 0..<200 {
            let lat1 = rng.nextDouble(in: 21.5...32.5)
            let latSpan = rng.pick([0.01, 0.05, 0.2, 1.5, 8.0])
            let lng1 = rng.nextDouble(in: 119.0...122.5)
            let lngSpan = rng.pick([0.01, 0.05, 0.2, 1.5, 8.0])
            let invertLat = rng.nextBool(probability: 0.15)
            let bbox = (
                minLat: invertLat ? lat1 + latSpan : lat1,
                minLng: lng1,
                maxLat: invertLat ? lat1 : lat1 + latSpan,
                maxLng: lng1 + lngSpan
            )
            let limit = rng.pick([0, 1, 5, 20, 60, 300])
            let reviewedOnly = rng.nextBool()
            let actual = store.discoveryPlaces(in: bbox, limit: limit, reviewedOnly: reviewedOnly).map(\.place.savvyPlaceId)
            let expected = bruteForceOracle(bbox: bbox, limit: limit, reviewedOnly: reviewedOnly)
            XCTAssertEqual(actual, expected)
        }
    }

    // MARK: - Property Test 4: Backward-Compatible & Malformed Optional JSON Decoding

    func testEnglishConsensusRequiresEachTranslation() {
        let badge = CanonicalAntiAdBadge(zeroPaidAds: true, labelZh: "無業配", labelEn: "Ad-free",
                                         quarantinedCount: 0, verifiedSourceCount: 0)
        for mask in 0..<8 {
            let review = CanonicalSocialConsensus(
                summary: "中文摘要", highlights: ["亮點"], caveats: ["提醒"],
                antiAdBadge: badge, sourceCount: 0, creatorCount: 0, freshnessUpdatedAt: "",
                summaryEn: mask & 1 != 0 ? " Good " : " \n\t ",
                highlightsEn: mask & 2 != 0 ? [" Fresh ", ""] : [" ", "\n"],
                caveatsEn: mask & 4 != 0 ? [" Busy "] : nil
            )
            for language in AppLanguage.allCases {
                let expectedSummary: String
                let expectedHighlights: [String]
                let expectedCaveats: [String]
                if language.isChinese {
                    expectedSummary = "中文摘要"
                    expectedHighlights = ["亮點"]
                    expectedCaveats = ["提醒"]
                } else if language == .english {
                    expectedSummary = mask & 1 != 0 ? "Good" : ""
                    expectedHighlights = mask & 2 != 0 ? ["Fresh"] : []
                    expectedCaveats = mask & 4 != 0 ? ["Busy"] : []
                } else {
                    expectedSummary = mask & 1 != 0 ? "Good" : "中文摘要"
                    expectedHighlights = mask & 2 != 0 ? ["Fresh"] : ["亮點"]
                    expectedCaveats = mask & 4 != 0 ? ["Busy"] : ["提醒"]
                }
                XCTAssertEqual(review.displaySummary(language: language), expectedSummary, "lang=\(language) mask=\(mask)")
                XCTAssertEqual(review.displayHighlights(language: language), expectedHighlights, "lang=\(language) mask=\(mask)")
                XCTAssertEqual(review.displayCaveats(language: language), expectedCaveats, "lang=\(language) mask=\(mask)")
            }
        }
    }

    func testStarterBundleNeverLeaksChineseSummaryInEnglishMode() {
        let record = makePlace(
            id: "savvy_tw_en_leak_seed",
            name: "拉麵實驗室",
            enName: "Ramen Lab",
            city: "taipei",
            lat: 25.033,
            lng: 121.545,
            summary: "超濃郁豚骨湯頭，在地排隊名店",
            summaryEn: "   ",
            highlightsEn: nil,
            caveatsEn: nil
        )
        let service = SavvyStarterBundleService(apiBaseURL: nil, canonicalPlacesProvider: { [record] },
                                                verifiedSourcesProvider: { _ in nil })
        let english = service.buildBundledCanonicalPlaces(city: "Taipei", latitude: 25.033, longitude: 121.545, limit: 6, language: .english)
        XCTAssertEqual(english.count, 1)
        XCTAssertNil(english.first?.summary)

        let chinese = service.buildBundledCanonicalPlaces(city: "Taipei", latitude: 25.033, longitude: 121.545, limit: 6, language: .traditionalChinese)
        XCTAssertEqual(chinese.first?.summary, "超濃郁豚骨湯頭，在地排隊名店")
    }

    func testProperty_OptionalAndMalformedJSONDecoding() throws {
        var rng = SeededRNG(seed: 0x5A771_0004)
        let hugeString = String(repeating: "🍜牛肉麵Beef", count: 2000)

        for trial in 0..<100 {
            let includeEn = rng.nextBool()
            let blankEn = rng.nextBool()
            let includeMustOrder = rng.nextBool()
            let includePlaceInfo = rng.nextBool()

            var uc: [String: Any] = [
                "summary": "中文摘要 \(trial)",
                "highlights": ["真實亮點 \(trial)", "   "],
                "caveats": ["誠實提醒 \(trial)"],
                "anti_ad_badge": [
                    "zero_paid_ads": true,
                    "label_zh": "無業配",
                    "label_en": "Ad-free",
                    "quarantined_count": 0,
                    "verified_source_count": 1
                ],
                "source_count": 1,
                "creator_count": 1,
                "freshness_updated_at": "2026-12-07T00:00:00Z"
            ]
            if includeEn {
                uc["summary_en"] = blankEn ? "   \n  " : (trial == 0 ? hugeString : "English \(trial)")
                uc["highlights_en"] = blankEn ? ["  ", ""] : ["Crispy crust", ""]
                uc["caveats_en"] = blankEn ? NSNull() : ["Long line"]
            }
            if includeMustOrder {
                uc["must_order"] = [
                    ["en": "Braised Pork Rice", "local": "滷肉飯"],
                    ["en": NSNull(), "local": "切仔麵"],
                    ["en": "   ", "local": ""],
                    ["en": "Oolong", "local": "Oolong"]
                ]
            }

            var obj: [String: Any] = [
                "savvy_place_id": "dec_\(trial)",
                "canonical_name": "老麵店 \(trial)",
                "category": "restaurant",
                "city": "taipei",
                "region_jurisdiction": "TW",
                "canonical_wgs84": ["lat": 25.03, "lng": 121.56],
                "coord_precision": "rooftop",
                "external_refs": [:],
                "unbiased_consensus": uc,
                "pack_version": "v1",
                "updated_at": "2026-12-07T00:00:00Z",
                "unknown_future_field": ["nested": true]
            ]
            if includePlaceInfo {
                obj["place_info"] = [
                    "opening_hours": trial % 2 == 0 ? "11:00-21:00" : NSNull(),
                    "phone": "02-1234-5678",
                    "website": NSNull(),
                    "official_socials": ["https://instagram.com/test"]
                ]
            }

            let data = try JSONSerialization.data(withJSONObject: obj)
            let decoded = try JSONDecoder().decode(CanonicalPlaceRecord.self, from: data)
            let cons = decoded.unbiasedConsensus

            if includeEn && !blankEn {
                XCTAssertTrue(cons.hasEnglishConsensus)
                XCTAssertEqual(cons.displayHighlights(language: .english), ["Crispy crust"])
                XCTAssertEqual(cons.displayCaveats(language: .english), ["Long line"])
            } else {
                XCTAssertEqual(cons.displaySummary(language: .english), "")
                XCTAssertTrue(cons.displayHighlights(language: .english).isEmpty)
                XCTAssertTrue(cons.displayCaveats(language: .english).isEmpty)
                XCTAssertEqual(cons.displaySummary(language: .traditionalChinese), "中文摘要 \(trial)")
                XCTAssertEqual(cons.displayHighlights(language: .traditionalChinese), ["真實亮點 \(trial)"])
                XCTAssertEqual(cons.displayCaveats(language: .traditionalChinese), ["誠實提醒 \(trial)"])
            }

            if includeMustOrder {
                // Empty ["en": "   ", "local": ""] must be stripped; null-en dish survives with local name.
                XCTAssertEqual(cons.validMustOrder.count, 3)
                XCTAssertEqual(cons.validMustOrder[0].displayLabel(chinese: false), "Braised Pork Rice · 滷肉飯")
                XCTAssertEqual(cons.validMustOrder[0].displayLabel(chinese: true), "滷肉飯")
                XCTAssertEqual(cons.validMustOrder[1].displayLabel(chinese: false), "切仔麵")
                // Identical en & local must NOT duplicate as "Oolong · Oolong"
                XCTAssertEqual(cons.validMustOrder[2].displayLabel(chinese: false), "Oolong")
            } else {
                XCTAssertTrue(cons.validMustOrder.isEmpty)
            }
            XCTAssertEqual(decoded.placeInfo != nil, includePlaceInfo)
        }
    }

    // MARK: - Property Test 5: Merge Monotonicity (overwrite: false vs true)

    func testProperty_MergeMonotonicityAndOverwrite() {
        var rng = SeededRNG(seed: 0x5A771_0005)
        let store = makeStore()

        for trial in 0..<100 {
            let id = "mono_\(trial)"
            let rich = makePlace(
                id: id,
                sourceCount: rng.nextInt(in: 3...12),
                summaryEn: "Rich English consensus",
                mustOrder: [CanonicalMustOrderDish(en: "Dumplings", local: "水餃")],
                updatedAt: "2026-12-07T10:00:00Z"
            )
            store.ingest(places: [rich], links: [], version: "v1", overwrite: false)

            // Counterexample #2 regression: sparse or stale payload with overwrite=false MUST NOT downgrade!
            let sparse = makePlace(
                id: id,
                sourceCount: rng.nextBool() ? rich.unbiasedConsensus.sourceCount : max(0, rich.unbiasedConsensus.sourceCount - 2),
                summaryEn: nil,
                highlightsEn: nil,
                caveatsEn: nil,
                mustOrder: [],
                updatedAt: "2026-12-08T10:00:00Z" // even with newer timestamp!
            )
            store.ingest(places: [sparse], links: [], version: "v1", overwrite: false)

            let afterSparse = store.resolvedPlace(bySavvyID: id)
            XCTAssertEqual(afterSparse?.place.unbiasedConsensus.summaryEn, "Rich English consensus")
            XCTAssertGreaterThanOrEqual(afterSparse?.place.unbiasedConsensus.sourceCount ?? 0, rich.unbiasedConsensus.sourceCount)

            // Non-regressing upgrade with overwrite=false MUST be accepted.
            let upgraded = makePlace(
                id: id,
                sourceCount: rich.unbiasedConsensus.sourceCount + 2,
                summaryEn: "Upgraded English consensus",
                updatedAt: "2026-12-08T12:00:00Z"
            )
            store.ingest(places: [upgraded], links: [], version: "v2", overwrite: false)
            XCTAssertEqual(store.resolvedPlace(bySavvyID: id)?.place.unbiasedConsensus.summaryEn, "Upgraded English consensus")

            // Explicit overwrite=true MUST always replace (used by live refresh).
            let forced = makePlace(
                id: id,
                sourceCount: 1,
                summaryEn: "Fresh live consensus",
                updatedAt: "2026-12-09T00:00:00Z"
            )
            store.ingest(places: [forced], links: [], version: "v3", overwrite: true)
            XCTAssertEqual(store.resolvedPlace(bySavvyID: id)?.place.unbiasedConsensus.summaryEn, "Fresh live consensus")
            XCTAssertEqual(store.resolvedPlace(bySavvyID: id)?.place.unbiasedConsensus.sourceCount, 1)
        }
    }

    // MARK: - Test 6: On-Demand Refresh Status Transitions, Concurrent Coalescing & Path Encoding

    func testRefreshPlaceReviews_StatusTransitionsCoalescingAndPathEncoding() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRefreshURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = makeStore(apiBaseURL: "https://api.example.test", session: session)

        // 1. Updated (+2 links) merges into store with overwrite=true
        let refreshedPlace = makePlace(
            id: "tw_live_1",
            sourceCount: 4,
            summaryEn: "Freshly distilled 2026 review",
            socialLinks: [makeLink(id: "lnk_new_1", placeId: "tw_live_1")]
        )
        let updatedPayload = try JSONEncoder().encode(PlaceReviewRefreshEnvelope(
            refreshed: true,
            cached: false,
            reason: nil,
            addedLinks: 2,
            place: refreshedPlace,
            socialLinks: nil,
            packVersion: "live-2026"
        ))
        MockRefreshURLProtocol.reset { req in
            XCTAssertEqual(req.httpMethod, "POST")
            XCTAssertEqual(req.url?.path, "/public/v0/places/tw_live_1/reviews/refresh")
            return (200, updatedPayload)
        }
        let s1 = await store.refreshPlaceReviews(savvyPlaceID: "tw_live_1")
        XCTAssertEqual(s1, .updated(addedLinks: 2))
        XCTAssertEqual(store.resolvedPlace(bySavvyID: "tw_live_1")?.place.unbiasedConsensus.summaryEn, "Freshly distilled 2026 review")
        XCTAssertEqual(store.resolvedPlace(bySavvyID: "tw_live_1")?.verifiedSources.count, 1)
        XCTAssertTrue(store.refreshingPlaceIDs.isEmpty)

        // 2. Cached 24h
        MockRefreshURLProtocol.reset { _ in
            (200, Data(#"{"refreshed":false,"cached":true,"added_links":0}"#.utf8))
        }
        let s2 = await store.refreshPlaceReviews(savvyPlaceID: "tw_live_1")
        XCTAssertEqual(s2, .cached24h)

        // 3. None found
        MockRefreshURLProtocol.reset { _ in
            (200, Data(#"{"refreshed":true,"cached":false,"added_links":0}"#.utf8))
        }
        let s3 = await store.refreshPlaceReviews(savvyPlaceID: "tw_live_1")
        XCTAssertEqual(s3, .noneFound)

        // 4. Rate limited (429)
        MockRefreshURLProtocol.reset { _ in (429, Data(#"{"reason":"rate_limited"}"#.utf8)) }
        let s4 = await store.refreshPlaceReviews(savvyPlaceID: "tw_live_1")
        XCTAssertEqual(s4, .rateLimited)

        // 5. Server 500 -> failed without corrupting store
        MockRefreshURLProtocol.reset { _ in (500, Data(#"{"reason":"db_down"}"#.utf8)) }
        let s5 = await store.refreshPlaceReviews(savvyPlaceID: "tw_live_1")
        if case .failed = s5 {} else { XCTFail("Expected .failed, got \(s5)") }
        XCTAssertEqual(store.resolvedPlace(bySavvyID: "tw_live_1")?.place.unbiasedConsensus.summaryEn, "Freshly distilled 2026 review")

        // 6. Concurrent refresh coalescing (Counterexample #3): 5 concurrent calls -> 1 HTTP request!
        let callCounter = LockedCounter()
        MockRefreshURLProtocol.reset { _ in
            callCounter.increment()
            Thread.sleep(forTimeInterval: 0.05)
            return (200, Data(#"{"refreshed":true,"cached":false,"added_links":3}"#.utf8))
        }
        let statuses = await withTaskGroup(of: PlaceReviewRefreshStatus.self) { group in
            for _ in 0..<5 {
                group.addTask { await store.refreshPlaceReviews(savvyPlaceID: "tw_coalesce") }
            }
            var out: [PlaceReviewRefreshStatus] = []
            for await status in group { out.append(status) }
            return out
        }
        XCTAssertEqual(callCounter.value, 1, "Concurrent refreshes for the same place must coalesce into 1 HTTP request")
        XCTAssertEqual(statuses, Array(repeating: .updated(addedLinks: 3), count: 5))
        XCTAssertTrue(store.refreshingPlaceIDs.isEmpty)

        // 7. Adversarial path encoding (Counterexample #4): no double-encoding, no query/path injection, reject `..`
        let capturedURL = LockedBox<URL?>(nil)
        MockRefreshURLProtocol.reset { req in
            capturedURL.set(req.url)
            return (200, Data(#"{"refreshed":false,"cached":false,"added_links":0}"#.utf8))
        }
        _ = await store.refreshPlaceReviews(savvyPlaceID: "tw place/1?x=1#f")
        let resolvedURL = capturedURL.get()
        let absolute = resolvedURL?.absoluteString ?? ""
        XCTAssertFalse(absolute.contains("%25"), "URL must never double-encode percent escapes: \(absolute)")
        XCTAssertNil(resolvedURL?.query, "Query characters in place ID must stay encoded inside path segment")
        XCTAssertNil(resolvedURL?.fragment, "Fragment characters in place ID must stay encoded inside path segment")

        let traversalCalls = LockedCounter()
        MockRefreshURLProtocol.reset { _ in
            traversalCalls.increment()
            return (200, Data("{}".utf8))
        }
        let dotDot = await store.refreshPlaceReviews(savvyPlaceID: "..")
        if case .failed = dotDot {} else { XCTFail("Expected .failed for '..'") }
        XCTAssertEqual(traversalCalls.value, 0, "Path traversal '..' must be rejected before networking")
    }

    // MARK: - Test 9: Property Tests for Multilingual Normalization, Nested Parens, All 73 Slugs & UUID Parity

    func testProperty_MultilingualNormalizedMatchKeyInvariants() {
        var rng = SeededRNG(seed: 0x5A771_0009)

        // 1. Concrete Unicode counterexample regression suite
        let equivalentPairs: [(String, String)] = [
            ("광장시장 빈대떡", "광장시장 빈대떡".decomposedStringWithCanonicalMapping),
            ("명동교자 본점", "명동교자 본점".decomposedStringWithCanonicalMapping),
            ("ラーメンがうまい", "ラーメンがうまい".decomposedStringWithCanonicalMapping),
            ("ﾊﾟﾝｹｰｷ", "パンケーキ"),
            ("ﾗｰﾒﾝ", "ラーメン"),
            ("Café Kitsuné", "Cafe\u{0301} Kitsune\u{0301}"),
            ("Café Kitsuné", "Cafe Kitsune"),
            ("İSTANBUL", "istanbul"),
            ("Straße", "strasse"),
            ("Œuvre", "oeuvre"),
            ("Æther Café", "Aether Cafe"),
            ("São Paulo", "Sao Paulo"),
            ("Phở Hòa", "Pho Hoa"),
            ("Bánh Mì", "Banh Mi"),
            ("Phở Đệ Nhất", "Pho De Nhat"),
            ("店名 ((台北) 分店)", "店名"),
            ("Store (Main (2F) Branch)", "Store"),
            ("一蘭拉麺", "一蘭拉麵"),
            ("一蘭拉麺", "一兰拉面"),
            ("臺北麵店", "台北面店")
        ]
        for (a, b) in equivalentPairs {
            XCTAssertEqual(
                CanonicalSocialConsensusStore.normalizedMatchKey(a),
                CanonicalSocialConsensusStore.normalizedMatchKey(b),
                "Normalization mismatch: '\(a)' vs '\(b)'"
            )
        }

        // Verify NFC scalar canonicalization (5 NFC scalars for パンケーキ, 7 NFC scalars for 광장시장빈대떡)
        let pancake = CanonicalSocialConsensusStore.normalizedMatchKey("ﾊﾟﾝｹｰｷ")
        XCTAssertEqual(pancake, "パンケーキ")
        XCTAssertEqual(pancake.unicodeScalars.count, 5)
        let gwangjang = CanonicalSocialConsensusStore.normalizedMatchKey("광장시장 빈대떡".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(gwangjang, "광장시장빈대떡")
        XCTAssertEqual(gwangjang.unicodeScalars.count, 7)

        // Unclosed paren preserves trailing tokens instead of dropping rest of string
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("Store (Open"), "storeopen")
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("店名（台北"), "店名台北")

        // 2. Seeded idempotence property across 150 randomized mixed-script strings
        let tokens = [
            "Café", "Kitsuné", "Phở", "Đệ", "Straße", "Œuvre", "Joe's", "Pizza",
            "一蘭", "ラーメン", "ﾊﾟﾝｹｰｷ", "광장시장", "牛肉麵", "拉麺", "臺北",
            "(Main (2F))", "（總店）", " - ", " & ", "101", "NYC"
        ]
        for _ in 0..<150 {
            let count = rng.nextInt(in: 1...5)
            let raw = (0..<count).map { _ in rng.pick(tokens) }.joined(separator: " ")
            let once = CanonicalSocialConsensusStore.normalizedMatchKey(raw)
            let twice = CanonicalSocialConsensusStore.normalizedMatchKey(once)
            XCTAssertEqual(once, twice, "normalizedMatchKey must be idempotent for '\(raw)'")
            // NFD input of the same string must produce the exact same key
            let fromNFD = CanonicalSocialConsensusStore.normalizedMatchKey(raw.decomposedStringWithCanonicalMapping)
            XCTAssertEqual(once, fromNFD, "NFD round-trip mismatch for '\(raw)'")
        }
    }

    func testProperty_All73CitySlugsStableUUIDParityAndAliasDedup() {
        var rng = SeededRNG(seed: 0x5A771_0010)
        let tw20 = [
            "taipei", "new_taipei", "taoyuan", "taichung", "tainan", "kaohsiung", "keelung", "hsinchu",
            "miaoli", "changhua", "nantou", "yunlin", "chiayi", "pingtung", "yilan", "hualien",
            "taitung", "penghu", "kinmen", "lienchiang"
        ]
        let cn10 = ["shanghai", "beijing", "chengdu", "guangzhou", "shenzhen", "hangzhou", "chongqing", "xian", "suzhou", "xiamen"]
        let hkMo2 = ["hong_kong", "macau"]
        let jpKr10 = ["tokyo", "osaka", "kyoto", "fukuoka", "sapporo", "okinawa", "nagoya", "seoul", "busan", "jeju"]
        let au6 = ["sydney", "melbourne", "brisbane", "gold_coast", "cairns", "perth"]
        let us25 = [
            "new_york", "los_angeles", "san_francisco", "chicago", "seattle", "las_vegas", "miami", "austin",
            "boston", "honolulu", "washington_dc", "san_diego", "portland", "denver", "new_orleans", "philadelphia",
            "atlanta", "dallas", "houston", "nashville", "phoenix", "orlando", "san_jose", "minneapolis", "salt_lake_city"
        ]
        let all73 = tw20 + cn10 + hkMo2 + jpKr10 + au6 + us25
        XCTAssertEqual(all73.count, 73)
        XCTAssertEqual(Set(all73).count, 73)

        let englishSpeaking = Set(au6 + us25)
        var formattedNames = Set<String>()
        for slug in all73 {
            let jur: CanonicalJurisdiction
            if tw20.contains(slug) { jur = .tw }
            else if cn10.contains(slug) { jur = .cnMainland }
            else if hkMo2.contains(slug) { jur = .hkMo }
            else { jur = .global }

            let place = makePlace(id: "svp_\(slug)_01", city: slug, jurisdiction: jur)
            XCTAssertFalse(place.formattedCityName.isEmpty)
            XCTAssertFalse(place.formattedCityName.contains("_"), "Underscore leaked in \(slug) -> \(place.formattedCityName)")
            XCTAssertTrue(formattedNames.insert(place.formattedCityName).inserted, "Duplicate formattedCityName for \(slug)")
            XCTAssertEqual(place.isEnglishSpeakingCity, englishSpeaking.contains(slug), "English-city mismatch for \(slug)")
        }

        // Deterministic uppercase UUID format & uniqueness for `stableSavedPlaceID(for:)` and `stableSavedUUID(for:)`
        let store = makeStore()
        var seenUUIDs = Set<String>()
        for i in 0..<200 {
            let slug = rng.pick(all73)
            let savvyID = "svp_\(slug)_\(rng.nextUInt64() % 1_000_000)_\(i)"
            let actual = CanonicalSocialConsensusStore.stableSavedPlaceID(for: savvyID)
            let parsed = CanonicalSocialConsensusStore.stableSavedUUID(for: savvyID)
            XCTAssertEqual(actual, parsed.uuidString, "stableSavedUUID mismatch for \(savvyID)")
            XCTAssertEqual(actual, CanonicalSocialConsensusStore.stableSavedPlaceID(for: savvyID), "Non-deterministic UUID for \(savvyID)")
            XCTAssertTrue(seenUUIDs.insert(actual).inserted, "Unexpected UUID collision for \(savvyID)")
        }

        // Direct UUID resolution works even when the user renames their saved Place
        let target = makePlace(id: "svp_tokyo_alias_99", name: "鳥貴族", enName: "Torikizoku", city: "tokyo", jurisdiction: .global)
        store.ingest(places: [target], links: [], version: "v1", overwrite: true)
        let targetUUID = CanonicalSocialConsensusStore.stableSavedUUID(for: target.savvyPlaceId)

        let renamedSavedPlace = Place(
            id: targetUUID,
            name: "Unrelated User Rename",
            address: "",
            latitude: 0,
            longitude: 0,
            category: .food,
            status: .wantToGo,
            sourcePlatform: .other,
            createdAt: Date()
        )
        XCTAssertEqual(store.resolve(for: renamedSavedPlace)?.place.savvyPlaceId, target.savvyPlaceId)
        XCTAssertEqual(CanonicalSocialConsensusStore.maxBundledSnapshotBytes, 64_000_000)
    }

    // MARK: - Test 8: Global 73-City Alignment (HK_MO, JP, KR, AU, US + Stable Saved UUID 1:1 Match)

    func testGlobal73CityAlignmentInvariants() throws {
        let store = makeStore()

        let tokyo = makePlace(
            id: "svp_tokyo_ichiran01",
            name: "一蘭 渋谷店",
            enName: "Ichiran Shibuya",
            city: "tokyo",
            jurisdiction: .global,
            lat: 35.6612,
            lng: 139.7008,
            mustOrder: [CanonicalMustOrderDish(en: "Tonkotsu Ramen", local: "天然とんこつラーメン")]
        )
        let nyc = makePlace(
            id: "svp_new_york_lindustrie01",
            name: "L'Industrie Pizzeria",
            enName: "L'Industrie Pizzeria",
            city: "new_york",
            jurisdiction: .global,
            lat: 40.7116,
            lng: -73.9578,
            mustOrder: [CanonicalMustOrderDish(en: "Burrata Slice", local: "布拉塔起司披薩")]
        )
        let dc = makePlace(
            id: "svp_washington_dc_cafe01",
            name: "Café Kitsuné",
            enName: "Café Kitsuné",
            city: "washington_dc",
            jurisdiction: .global,
            lat: 38.9072,
            lng: -77.0369
        )
        let hk = makePlace(
            id: "svp_hong_kong_dimsum01",
            name: "添好運",
            enName: "Tim Ho Wan",
            city: "hong_kong",
            jurisdiction: .hkMo,
            lat: 22.3282,
            lng: 114.1665
        )
        store.ingest(places: [tokyo, nyc, dc, hk], links: [], version: "global-73", overwrite: true)

        // 1. Formatted city slugs & English-speaking region classification
        XCTAssertEqual(tokyo.formattedCityName, "Tokyo")
        XCTAssertFalse(tokyo.isEnglishSpeakingCity)
        XCTAssertEqual(nyc.formattedCityName, "New York")
        XCTAssertTrue(nyc.isEnglishSpeakingCity)
        XCTAssertEqual(dc.formattedCityName, "Washington, D.C.")
        XCTAssertTrue(dc.isEnglishSpeakingCity)
        XCTAssertEqual(hk.formattedCityName, "Hong Kong")
        XCTAssertFalse(hk.isEnglishSpeakingCity)

        // 2. Display names & secondary names across JP / US / HK
        XCTAssertEqual(tokyo.displayName(chinese: false), "Ichiran Shibuya")
        XCTAssertEqual(tokyo.secondaryDisplayName(chinese: false), "一蘭 渋谷店")
        XCTAssertEqual(nyc.displayName(chinese: false), "L'Industrie Pizzeria")
        XCTAssertNil(nyc.secondaryDisplayName(chinese: false))

        // 3. Must-order rendering & copy text for English-speaking vs non-English-speaking cities
        let nycDish = nyc.unbiasedConsensus.validMustOrder[0]
        XCTAssertEqual(nycDish.displayLabel(chinese: false, isEnglishSpeakingCity: true), "Burrata Slice")
        XCTAssertEqual(nycDish.displayLabel(chinese: true, isEnglishSpeakingCity: true), "Burrata Slice · 布拉塔起司披薩")
        XCTAssertEqual(nycDish.copyableMenuName(isEnglishSpeakingCity: true), "Burrata Slice")

        let tokyoDish = tokyo.unbiasedConsensus.validMustOrder[0]
        XCTAssertEqual(tokyoDish.displayLabel(chinese: false, isEnglishSpeakingCity: false), "Tonkotsu Ramen · 天然とんこつラーメン")
        XCTAssertEqual(tokyoDish.copyableMenuName(isEnglishSpeakingCity: false), "天然とんこつラーメン")

        // 4. Multilingual normalizedMatchKey (Latin diacritics, JP Kana/Shinjitai, Korean Hangul)
        XCTAssertEqual(
            CanonicalSocialConsensusStore.normalizedMatchKey("Café Kitsuné"),
            CanonicalSocialConsensusStore.normalizedMatchKey("Cafe Kitsune")
        )
        XCTAssertEqual(
            CanonicalSocialConsensusStore.normalizedMatchKey("一蘭拉麺"),
            CanonicalSocialConsensusStore.normalizedMatchKey("一蘭拉麵")
        )
        XCTAssertEqual(
            CanonicalSocialConsensusStore.normalizedMatchKey("一蘭拉麺"),
            CanonicalSocialConsensusStore.normalizedMatchKey("一兰拉面")
        )
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("광장시장"), "광장시장")
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("一蘭ラーメン"), "一蘭ラーメン")
        // Accented Café Kitsuné resolves via unaccented user query "Cafe Kitsune"
        XCTAssertEqual(store.resolve(name: "Cafe Kitsune", latitude: 38.9072, longitude: -77.0369)?.place.savvyPlaceId, dc.savvyPlaceId)

        // 5. Exact 1:1 stable saved UUID parity via LiveMapPlace.canonicalDiscovery -> Place
        let resolvedTokyo = try XCTUnwrap(store.resolvedPlace(bySavvyID: tokyo.savvyPlaceId))
        let canonicalPin = try XCTUnwrap(LiveMapPlace.canonicalDiscovery(resolvedTokyo, chinese: false))
        XCTAssertEqual(canonicalPin.origin, .publicPost)
        XCTAssertEqual(canonicalPin.place.id, CanonicalSocialConsensusStore.stableSavedUUID(for: tokyo.savvyPlaceId))
        XCTAssertEqual(store.resolve(for: canonicalPin.place)?.place.savvyPlaceId, tokyo.savvyPlaceId)

        // Even if the user renames their saved Place, stableSavedUUID resolves 1:1 to Tokyo record!
        let renamedPlace = Place(
            id: canonicalPin.place.id,
            name: "My favorite late-night ramen",
            address: "Shibuya",
            latitude: 0,
            longitude: 0,
            category: .food,
            status: .wantToGo,
            sourcePlatform: .other,
            createdAt: Date()
        )
        XCTAssertEqual(store.resolve(for: renamedPlace)?.place.savvyPlaceId, tokyo.savvyPlaceId)
    }

    // MARK: - Test 9: Property Tests for Authoritative Source Eviction & Retryable Feedback (Codex P2 Fixes)

    func testAuthoritativeRefreshEvictsQuarantinedAndRemovedCachedSourcesProperty() async throws {
        var rng = SeededRNG(seed: 0xC0DE_5951)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRefreshURLProtocol.self]
        let session = URLSession(configuration: config)
        let suiteName = "savvy.consensus.evict.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CanonicalSocialConsensusStore(
            bundle: Bundle(for: Self.self),
            apiBaseURL: "https://api.example.test",
            session: session,
            feedbackDefaults: defaults,
            loadBundledSynchronously: false
        )

        let encoder = JSONEncoder()
        for trial in 0..<20 {
            let placeID = "svp_taipei_evict_\(trial)"
            let initialCount = Int(rng.nextUInt64() % 4) + 1
            let initialLinks = (0..<initialCount).map { idx in
                makeLink(id: "lnk_\(trial)_\(idx)", placeId: placeID, trustTier: "verified_creator")
            }
            let initialPlace = makePlace(id: placeID, name: "Shop \(trial)", sourceCount: initialCount)
            store.ingest(places: [initialPlace], links: initialLinks, version: "v1", overwrite: true, authoritativeLinks: true)
            XCTAssertEqual(store.resolvedPlace(bySavvyID: placeID)?.verifiedSources.count, initialCount)

            // Backend refresh either removes all links (empty array), quarantines all links, or keeps a strict subset
            let mode = trial % 3
            let keptLinks: [PlaceSocialSource]
            let responseLinks: [PlaceSocialSource]
            if mode == 0 {
                keptLinks = []
                responseLinks = []
            } else if mode == 1 {
                keptLinks = []
                responseLinks = [
                    makeLink(
                        id: "lnk_\(trial)_0",
                        placeId: placeID,
                        trustTier: "quarantine",
                        antiShillFlags: ["sponsored"]
                    )
                ]
            } else {
                let keep = initialLinks.first!
                keptLinks = [keep]
                responseLinks = [keep]
            }

            let updatedPlace = makePlace(
                id: placeID,
                name: "Shop \(trial)",
                sourceCount: keptLinks.count,
                creatorCount: keptLinks.count,
                updatedAt: "2026-12-08T00:00:00Z"
            )
            let placeJSON = try JSONSerialization.jsonObject(with: encoder.encode(updatedPlace))
            let linksJSON = try JSONSerialization.jsonObject(with: encoder.encode(responseLinks))
            let envelopeObj: [String: Any] = [
                "ok": true,
                "refreshed": true,
                "cached": false,
                "added_links": 0,
                "pack_version": "v2",
                "place": placeJSON,
                "social_links": linksJSON
            ]
            let payloadData = try JSONSerialization.data(withJSONObject: envelopeObj)
            MockRefreshURLProtocol.reset { _ in (200, payloadData) }
            _ = await store.refreshPlaceReviews(savvyPlaceID: placeID)

            let remainingIDs = store.resolvedPlace(bySavvyID: placeID)?.verifiedSources.map(\.linkId) ?? []
            XCTAssertEqual(
                Set(remainingIDs),
                Set(keptLinks.map(\.linkId)),
                "Trial \(trial) (mode \(mode)) leaked stale/quarantined cached sources: \(remainingIDs)"
            )
        }
    }

    func testViewportListRefreshWithEmbeddedSocialLinksReplacesCachedLinksAndCount() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRefreshURLProtocol.self]
        let session = URLSession(configuration: config)
        let suiteName = "savvy.consensus.listevict.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CanonicalSocialConsensusStore(
            bundle: Bundle(for: Self.self),
            apiBaseURL: "https://api.example.test",
            session: session,
            feedbackDefaults: defaults,
            loadBundledSynchronously: false
        )

        let placeID = "svp_taipei_embedded_01"
        let oldLink1 = makeLink(id: "lnk_old_1", placeId: placeID)
        let oldLink2 = makeLink(id: "lnk_old_2", placeId: placeID)
        let bundledPlace = makePlace(id: placeID, name: "Embedded Test", sourceCount: 2, creatorCount: 2)
        store.ingest(places: [bundledPlace], links: [oldLink1, oldLink2], version: "v1", overwrite: true, authoritativeLinks: true)
        XCTAssertEqual(store.resolvedPlace(bySavvyID: placeID)?.verifiedSources.count, 2)

        // Simulate `listPlaces()` response: NO top-level `social_links`, embedded `social_links: []`, lower `source_count: 0`
        let updatedPlace = makePlace(
            id: placeID,
            name: "Embedded Test",
            sourceCount: 0,
            creatorCount: 0,
            updatedAt: "2026-12-08T01:00:00Z",
            socialLinks: []
        )
        let placeJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(updatedPlace))
        let listEnvelope: [String: Any] = [
            "ok": true,
            "pack_version": "v2",
            "has_more": false,
            "places": [placeJSON]
        ]
        let data = try JSONSerialization.data(withJSONObject: listEnvelope)
        MockRefreshURLProtocol.reset { _ in (200, data) }

        await store.refreshViewport(minLat: 25.0, minLng: 121.5, maxLat: 25.1, maxLng: 121.6)

        let resolved = try XCTUnwrap(store.resolvedPlace(bySavvyID: placeID))
        XCTAssertEqual(resolved.verifiedSources, [], "Embedded empty social_links must evict stale cached links")
        XCTAssertEqual(resolved.place.unbiasedConsensus.sourceCount, 0, "Authoritative server record with lower source_count must replace cached record")
    }

    func testFailedFeedbackSubmissionRemainsRetryableUntilRemoteAcceptanceProperty() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRefreshURLProtocol.self]
        let session = URLSession(configuration: config)
        let suiteName = "savvy.consensus.feedback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CanonicalSocialConsensusStore(
            bundle: Bundle(for: Self.self),
            apiBaseURL: "https://api.example.test",
            session: session,
            feedbackDefaults: defaults,
            loadBundledSynchronously: false
        )

        let failureCases: [(status: Int, body: String, signal: PlaceTrustFeedbackSignal)] = [
            (500, #"{"ok":false}"#, .helpfulConsensus),
            (503, #"{"error":"unavailable"}"#, .suspectedAdShill),
            (429, #"{"error":"rate_limited"}"#, .placeClosed),
            (200, #"{"ok":false,"accepted":false,"deduplicated":false,"feedback_id":"f1","savvy_place_id":"svp_1","signal_type":"coord_wrong"}"#, .coordWrong),
            (200, #"not-json"#, .foreignCardOk),
        ]

        for (idx, failure) in failureCases.enumerated() {
            let placeID = "svp_taipei_fb_\(idx)"
            MockRefreshURLProtocol.reset { _ in (failure.status, Data(failure.body.utf8)) }

            let firstAttempt = await store.submitFeedback(
                savvyPlaceId: placeID,
                signal: failure.signal,
                surface: .iosMap
            )
            XCTAssertFalse(firstAttempt, "Failure case \(idx) must return false")
            XCTAssertFalse(
                store.hasSubmittedFeedback(savvyPlaceId: placeID, signal: failure.signal),
                "Failure case \(idx) must not mark feedback as submitted"
            )
            XCTAssertTrue(
                (defaults.stringArray(forKey: "savvy.consensus.feedback.submitted.v1") ?? []).isEmpty,
                "Failure case \(idx) must not persist failed feedback to UserDefaults"
            )

            // Retry once backend accepts -> must succeed and persist!
            let okBody = """
            {"ok":true,"accepted":true,"deduplicated":false,"feedback_id":"fb_\(idx)","savvy_place_id":"\(placeID)","signal_type":"\(failure.signal.rawValue)"}
            """
            MockRefreshURLProtocol.reset { _ in (200, Data(okBody.utf8)) }
            let retryAttempt = await store.submitFeedback(
                savvyPlaceId: placeID,
                signal: failure.signal,
                surface: .iosMap
            )
            XCTAssertTrue(retryAttempt, "Retry after transient failure must succeed for case \(idx)")
            XCTAssertTrue(store.hasSubmittedFeedback(savvyPlaceId: placeID, signal: failure.signal))

            // Clean defaults between cases so assertion above stays strict
            defaults.removeObject(forKey: "savvy.consensus.feedback.submitted.v1")
        }
    }

    // MARK: - Test 7: Live Bundled Snapshot Integrity & Parity

    func testBundledSnapshotIntegrityAndSpatialGridParity() throws {
        guard let url = Bundle.main.url(forResource: "CanonicalSocialPackSnapshot", withExtension: "json") else {
            throw XCTSkip("Bundled CanonicalSocialPackSnapshot.json not present in test host bundle")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        XCTAssertLessThanOrEqual(data.count, CanonicalSocialConsensusStore.maxBundledSnapshotBytes)

        let store = CanonicalSocialConsensusStore(
            bundle: .main,
            apiBaseURL: nil,
            loadBundledSynchronously: true
        )
        XCTAssertGreaterThanOrEqual(store.places.count, 3800)
        let withEn = store.places.filter { $0.unbiasedConsensus.hasEnglishConsensus }.count
        XCTAssertGreaterThanOrEqual(withEn, 3800)

        let taipeiHits = store.discoveryPlaces(
            in: (minLat: 24.98, minLng: 121.45, maxLat: 25.12, maxLng: 121.62),
            limit: 60
        )
        XCTAssertEqual(taipeiHits.count, 60)
        // Verify monotonically non-increasing review counts across top ranked places
        for i in 1..<taipeiHits.count {
            XCTAssertGreaterThanOrEqual(taipeiHits[i - 1].effectiveSourceCount, taipeiHits[i].effectiveSourceCount)
        }
    }

    func testBundledSnapshotMainlandChinaBilingualAndBranchSafetyInvariants() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let snapshotURL = repoRoot.appendingPathComponent("SAV-E/Resources/CanonicalSocialPackSnapshot.json")
        let data = try Data(contentsOf: snapshotURL, options: .mappedIfSafe)
        XCTAssertLessThanOrEqual(data.count, CanonicalSocialConsensusStore.maxBundledSnapshotBytes)

        struct RawLinkRef: Decodable {
            let linkId: String
            let savvyPlaceId: String
            enum CodingKeys: String, CodingKey {
                case linkId = "link_id"
                case savvyPlaceId = "savvy_place_id"
            }
        }
        struct SnapshotEnvelope: Decodable {
            let places: [CanonicalPlaceRecord]
            let socialLinks: [RawLinkRef]
            enum CodingKeys: String, CodingKey {
                case places
                case socialLinks = "social_links"
            }
        }

        let snapshot = try JSONDecoder().decode(SnapshotEnvelope.self, from: data)
        let allPlaceIDs = Set(snapshot.places.map(\.savvyPlaceId))
        XCTAssertEqual(allPlaceIDs.count, snapshot.places.count, "Every savvy_place_id must be unique")
        for link in snapshot.socialLinks {
            XCTAssertTrue(allPlaceIDs.contains(link.savvyPlaceId), "Orphaned social_link \(link.linkId) -> \(link.savvyPlaceId)")
        }

        let cnPlaces = snapshot.places.filter { $0.regionJurisdiction == .cnMainland }
        XCTAssertGreaterThanOrEqual(cnPlaces.count, 2500)

        var seenAmapIDs = Set<String>()
        for place in cnPlaces {
            let en = place.localizedNames?.en?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hant = place.localizedNames?.zhHant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hans = place.localizedNames?.zhHans?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            XCTAssertFalse(en.isEmpty, "CN_MAINLAND place \(place.savvyPlaceId) missing English name")
            XCTAssertFalse(hant.isEmpty, "CN_MAINLAND place \(place.savvyPlaceId) missing Traditional Chinese name")
            XCTAssertFalse(hans.isEmpty, "CN_MAINLAND place \(place.savvyPlaceId) missing Simplified Chinese name")
            XCTAssertTrue(place.unbiasedConsensus.hasEnglishConsensus, "CN_MAINLAND place \(place.savvyPlaceId) missing English consensus")
            XCTAssertNotNil(place.displayGcj02, "CN_MAINLAND place \(place.savvyPlaceId) missing display_gcj02")

            if place.coordPrecision == "rooftop" || place.coordPrecision == "street" {
                XCTAssertNotNil(
                    place.inboundChinaKit?.validAmapURL,
                    "Rooftop/street CN_MAINLAND place \(place.savvyPlaceId) must expose a valid Amap marker URL"
                )
            }
            if let gcj = place.displayGcj02,
               let amapURL = place.inboundChinaKit?.validAmapURL,
               let comps = URLComponents(url: amapURL, resolvingAgainstBaseURL: false),
               let pos = comps.queryItems?.first(where: { $0.name == "position" })?.value {
                let parts = pos.split(separator: ",")
                XCTAssertEqual(parts.count, 2, "Malformed Amap position query on \(place.savvyPlaceId): \(pos)")
                if parts.count == 2, let urlLng = Double(parts[0]), let urlLat = Double(parts[1]) {
                    XCTAssertEqual(urlLat, gcj.lat, accuracy: 0.0001, "Stale Amap URL latitude on \(place.savvyPlaceId)")
                    XCTAssertEqual(urlLng, gcj.lng, accuracy: 0.0001, "Stale Amap URL longitude on \(place.savvyPlaceId)")
                }
            }

            if place.savvyPlaceId.contains("_amap_") || place.savvyPlaceId.contains("_branch_") {
                let splitAmap = place.externalRefs.amapId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                XCTAssertFalse(
                    splitAmap.isEmpty,
                    "Split branch place \(place.savvyPlaceId) must carry its own verified Amap POI ID rather than ungrounded parent coordinates"
                )
                XCTAssertEqual(place.coordPrecision, "rooftop")
            }

            if let amapID = place.externalRefs.amapId?.trimmingCharacters(in: .whitespacesAndNewlines), !amapID.isEmpty {
                XCTAssertTrue(
                    seenAmapIDs.insert(amapID).inserted,
                    "Duplicate amap_id \(amapID) across CN_MAINLAND records would collide in placesByAmapID"
                )
            }

            let badge = place.unbiasedConsensus.antiAdBadge
            XCTAssertEqual(
                badge.verifiedSourceCount,
                place.unbiasedConsensus.sourceCount,
                "CN_MAINLAND place \(place.savvyPlaceId) verified_source_count disagrees with source_count"
            )
            if badge.labelEn.contains("Creator"),
               let match = badge.labelEn.range(of: #"\d+"#, options: .regularExpression),
               let badgeCount = Int(badge.labelEn[match]) {
                XCTAssertEqual(
                    badgeCount,
                    place.unbiasedConsensus.creatorCount,
                    "CN_MAINLAND place \(place.savvyPlaceId) anti_ad_badge.label_en (\(badge.labelEn)) disagrees with creator_count (\(place.unbiasedConsensus.creatorCount))"
                )
            }
            if badge.labelZh.contains("創作者"),
               let matchZh = badge.labelZh.range(of: #"\d+"#, options: .regularExpression),
               let badgeCountZh = Int(badge.labelZh[matchZh]) {
                XCTAssertEqual(
                    badgeCountZh,
                    place.unbiasedConsensus.creatorCount,
                    "CN_MAINLAND place \(place.savvyPlaceId) anti_ad_badge.label_zh (\(badge.labelZh)) disagrees with creator_count (\(place.unbiasedConsensus.creatorCount))"
                )
            }
        }

        let byID = Dictionary(uniqueKeysWithValues: cnPlaces.map { ($0.savvyPlaceId, $0) })
        let byAmapID = Dictionary(
            uniqueKeysWithValues: cnPlaces.compactMap { place -> (String, CanonicalPlaceRecord)? in
                guard let aid = place.externalRefs.amapId?.trimmingCharacters(in: .whitespacesAndNewlines), !aid.isEmpty else {
                    return nil
                }
                return (aid, place)
            }
        )

        // Verified 12/22 Shanghai cross-language benchmark venues must carry exact rooftop Amap POI IDs & categories
        XCTAssertEqual(byID["svp_shanghai_poi_eb946637"]?.externalRefs.amapId, "B00154YR8Z") // 味香齋（雁蕩路店）
        XCTAssertEqual(byID["svp_shanghai_poi_eb946637"]?.coordPrecision, "rooftop")
        XCTAssertEqual(byID["svp_shanghai_poi_8a3b7755"]?.externalRefs.amapId, "B0FFGJN697") // 大壺春（四川中路）
        XCTAssertEqual(byID["svp_shanghai_poi_8a3b7755"]?.category, "restaurant")
        XCTAssertEqual(byID["svp_shanghai_poi_7c9aa93e"]?.externalRefs.amapId, "B001557EGG") // 萊萊小籠·喬艾
        XCTAssertEqual(byID["svp_shanghai_poi_e2989b95"]?.externalRefs.amapId, "B00154YTJR") // 蘭心餐廳（進賢路店）
        XCTAssertEqual(byID["svp_shanghai_poi_ea7696c2"]?.externalRefs.amapId, "B00154YOWW") // 春餐廳

        // Split mixed-branch & repaired misplanted-address records resolve to distinct Amap branch POIs with clean branch-specific transit & highlights
        XCTAssertEqual(byID["svp_shanghai_poi_544381ae"]?.externalRefs.amapId, "B00156E61G") // 小楊生煎（黃河路店） 黄河路97号
        XCTAssertNotNil(byAmapID["B0FFHWFO0U"])                                              // 小楊生煎（宏伊廣場店）
        XCTAssertEqual(byID["svp_shanghai_poi_2682c87a"]?.externalRefs.amapId, "B0GRUR6E73") // 佳家湯包（黃河路店） 黄河路127号
        XCTAssertFalse(
            (byID["svp_shanghai_poi_2682c87a"]?.unbiasedConsensus.highlights ?? []).joined().contains("晶品"),
            "Huanghe Rd parent must not advertise Crystal Galleria branch"
        )
        let jiajiaCrystal = try XCTUnwrap(byAmapID["B0FFHOCSCB"])                            // 佳家湯包（晶品店）
        XCTAssertFalse((jiajiaCrystal.nearestTransit ?? "").contains("人民廣場"), "Crystal Galleria branch must not inherit People's Square transit")
        XCTAssertTrue((jiajiaCrystal.inboundChinaKit?.nearestMetroExit ?? "").contains("静安寺"))
        XCTAssertEqual(byID["svp_shanghai_poi_eb2ed5f8"]?.externalRefs.amapId, "B0FFKXLHMM") // 滬西老弄堂麵館（廣東路店）
        let huxiJingan = try XCTUnwrap(byAmapID["B0I3KZ95RQ"])                               // 滬西老弄堂麵館（靜安寺店）
        XCTAssertTrue((huxiJingan.inboundChinaKit?.nearestMetroExit ?? "").contains("静安寺"))
        let renheJingan = try XCTUnwrap(byAmapID["B0J6CSLTZZ"])                              // 人和館（靜安寺店）
        XCTAssertFalse(
            (renheJingan.aliases ?? []).joined(separator: " ").localizedCaseInsensitiveContains("Zhaojiabang"),
            "Split Jing'an branch must not carry Zhaojiabang sibling branch alias"
        )
        XCTAssertFalse(
            (renheJingan.aliases ?? []).joined(separator: " ").contains("肇嘉浜"),
            "Split Jing'an branch must not carry Zhaojiabang Chinese branch alias"
        )
        XCTAssertFalse(
            (byID["svp_shanghai_poi_3ab20668"]?.aliases ?? []).joined(separator: " ").localizedCaseInsensitiveContains("Yu Garden"),
            "Guangdong Rd Dexingguan parent must not retain Yu Garden sibling branch alias"
        )
        XCTAssertFalse(
            (byID["svp_guangzhou_poi_3dd3c4b6"]?.aliases ?? []).joined(separator: " ").contains("惠福"),
            "Shangjiu Rd Yinji parent must not retain Huifu East sibling branch alias"
        )
        XCTAssertFalse(
            (byID["svp_shenzhen_poi_734acba6"]?.aliases ?? []).joined(separator: " ").contains("OCT"),
            "Luohu Laurel parent must not retain OCT Portofino sibling branch alias"
        )
        XCTAssertNil(byID["svp_beijing_branch_quanjude_jiayi"], "Closed ungrounded Jiayi Quanjude branch must not emit a spatial card with borrowed Wangfujing coordinates")
        XCTAssertEqual(byID["svp_beijing_poi_ce7fca84"]?.externalRefs.amapId, "B0FFG9V1R9")  // 四季民福烤鴨店（故宮店） 南池子大街11号
        XCTAssertNotNil(byAmapID["B000A8WB65"])                                              // 四季民福烤鴨店（東四十條店）
        XCTAssertNotNil(byAmapID["B0FFK2MS0Z"])                                              // 四季民福烤鴨店（前門店）

        // Scenic destinations & distinct museums/sub-destinations must preserve identity & category (never merge outer bazaar with ticketed garden or distinct museums)
        XCTAssertEqual(byID["svp_xiamen_poi_40db6d2c"]?.category, "attraction")   // 鼓浪嶼
        XCTAssertEqual(byID["svp_chengdu_poi_acc1e510"]?.category, "street_walk") // 寬窄巷子
        XCTAssertEqual(byID["svp_hangzhou_poi_2c9ac5c5"]?.category, "attraction") // 曲院風荷
        XCTAssertEqual(byID["svp_xian_poi_7a9150b5"]?.externalRefs.amapId, "B0FFF9WLTM") // 西安曲江藝術博物院 != 西安博物院 (B001D06AOS)
        XCTAssertEqual(byID["svp_xian_poi_c2f317c3"]?.externalRefs.amapId, "B001D06AOS") // 西安博物院（小雁塔）
        let yuyuanGarden = try XCTUnwrap(byID["svp_shanghai_poi_c374c501"], "Ticketed Yuyuan Garden must remain distinct from outer Yuyuan Bazaar")
        let yuyuanBazaar = try XCTUnwrap(byID["svp_shanghai_poi_5800adef"], "Outer Yuyuan Bazaar must remain distinct from ticketed Yuyuan Garden")
        XCTAssertEqual(yuyuanGarden.externalRefs.amapId, "B00155MF55")
        XCTAssertNotEqual(yuyuanBazaar.externalRefs.amapId, "B00155MF55")
        XCTAssertFalse((yuyuanGarden.nearestTransit ?? "").contains("西藏南路"), "Yuyuan Garden must not carry stale South Xizang Rd transit")
        XCTAssertFalse((yuyuanBazaar.aliases ?? []).contains("Yuyuan Garden"), "Outer Yuyuan Bazaar must not hijack exact lookup for Yuyuan Garden")

        // Brand-only no-address multi-branch or closed/relocated-branch cards must remain un-collapsed (never moved 12km to a different campus/branch)
        XCTAssertNil(byID["svp_shanghai_cat_d47a070fb7"]?.externalRefs.amapId)
        let nanshanBookstore = try XCTUnwrap(byID["svp_hangzhou_poi_f5f67503"]) // 南山書屋 (南山路214號)
        XCTAssertNotEqual(nanshanBookstore.externalRefs.amapId, "B0HR35BQ7Z", "Nanshan Road bookstore must not jump 12.5 km to Xiangshan campus")
        XCTAssertGreaterThan(nanshanBookstore.canonicalWgs84.lat, 30.23, "Nanshan Road bookstore must remain by West Lake")
    }

    func testProperty_MultiBranchDisambiguationAllParenNamesAndCN18StarterCityParity() throws {
        let store = makeStore()
        let branchA = makePlace(
            id: "svp_shanghai_renhe_a", name: "人和館（肇嘉浜路店）", enName: "Renheguan (Zhaojiabang Rd)",
            city: "shanghai", jurisdiction: .cnMainland, lat: 31.1995, lng: 121.4563, address: "上海市徐匯區肇嘉浜路407號"
        )
        let branchB = makePlace(
            id: "svp_shanghai_renhe_b", name: "人和館（靜安寺店）", enName: "Renheguan (Jing'an Temple)",
            city: "shanghai", jurisdiction: .cnMainland, lat: 31.2241, lng: 121.4458, address: "上海市靜安區愚園路142號"
        )
        let singleFlagship = makePlace(
            id: "svp_taipei_kaffa_01", name: "Simple Kaffa 興波咖啡", enName: "Simple Kaffa",
            city: "taipei", jurisdiction: .tw, lat: 25.0441, lng: 121.5294, address: "台北市中正區忠孝東路二段27號"
        )
        store.ingest(places: [branchA, branchB, singleFlagship], links: [], version: "branch-prop", overwrite: true)

        for unmatchedAddress in [nil, "", "上海市浦東新區世紀大道100號", "北京市東城區前門大街"] {
            XCTAssertNil(store.resolve(name: "人和館", address: unmatchedAddress, latitude: nil, longitude: nil))
        }
        let conflictingQueries: [(name: String, addr: String?, lat: Double?, lng: Double?)] = [
            ("人和館（寶慶路店）", "上海市徐匯區寶慶路9號", 31.2110, 121.4480),
            ("人和館（新天地分店）", nil, 31.2180, 121.4740),
            ("Renheguan (Pudong Branch)", nil, 31.2100, 121.4620),
            ("Simple Kaffa 興波咖啡（桃園機場店）", "桃園市大園區航站南路9號", nil, nil),
            ("Simple Kaffa 興波咖啡（金華街店）", "台北市大安區金華街177號", 25.0310, 121.5308),
        ]
        for q in conflictingQueries {
            XCTAssertNil(store.resolve(name: q.name, address: q.addr, latitude: q.lat, longitude: q.lng), "Conflicting branch '\(q.name)' hijacked")
        }

        XCTAssertEqual(store.resolve(name: "人和館（靜安寺分店）", address: nil, latitude: nil, longitude: nil)?.place.savvyPlaceId, branchB.savvyPlaceId)
        XCTAssertEqual(store.resolve(name: "人和館", address: "上海市徐匯區肇嘉浜路407號", latitude: nil, longitude: nil)?.place.savvyPlaceId, branchA.savvyPlaceId)
        XCTAssertEqual(store.resolve(name: "人和館（百年老店）", address: nil, latitude: 31.1996, longitude: 121.4564)?.place.savvyPlaceId, branchA.savvyPlaceId)
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("(Secret Bar)"), "secretbar")
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("（秘密酒吧）"), "秘密酒吧")
        XCTAssertEqual(CanonicalSocialConsensusStore.normalizedMatchKey("喫茶・鳩谷"), "喫茶鳩谷")
        XCTAssertNotEqual(CanonicalSocialConsensusStore.normalizedMatchKey("कि"), CanonicalSocialConsensusStore.normalizedMatchKey("की"))
        XCTAssertNotEqual(CanonicalSocialConsensusStore.normalizedMatchKey("कि"), CanonicalSocialConsensusStore.normalizedMatchKey("क"))
        XCTAssertNotEqual(CanonicalSocialConsensusStore.normalizedMatchKey("กุ้ง"), CanonicalSocialConsensusStore.normalizedMatchKey("กุง"))

        let expansionCities: [(slug: String, zhHant: String, zhHans: String, province: String)] = [
            ("nanjing", "南京", "南京", "Jiangsu"), ("wuhan", "武漢", "武汉", "Hubei"),
            ("changsha", "長沙", "长沙", "Hunan"), ("qingdao", "青島", "青岛", "Shandong"),
            ("kunming", "昆明", "昆明", "Yunnan"), ("lijiang", "麗江", "丽江", "Yunnan"),
            ("sanya", "三亞", "三亚", "Hainan"), ("harbin", "哈爾濱", "哈尔滨", "Heilongjiang"),
        ]
        let syntheticRecords = expansionCities.enumerated().map { idx, c in
            makePlace(id: "svp_\(c.slug)_01", name: "\(c.zhHant)老店", city: c.slug, jurisdiction: .cnMainland, lat: 25.0 + Double(idx), lng: 112.0 + Double(idx))
        }
        let derivedPresets = StarterBundleCityPreset.coveredCities(from: syntheticRecords)
        for c in expansionCities {
            XCTAssertEqual(StarterBundleCityPreset.filterCoveredCities(derivedPresets, query: c.zhHant, language: .traditionalChinese).first?.id, c.slug)
            XCTAssertEqual(StarterBundleCityPreset.filterCoveredCities(derivedPresets, query: c.zhHans, language: .simplifiedChinese).first?.id, c.slug)
            XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "\(c.slug), China", forCitySlug: c.slug))
            XCTAssertTrue(StarterBundleCityPreset.matchesGeographicQualifiers(query: "\(c.slug), \(c.province)", forCitySlug: c.slug))
        }
    }
}

// MARK: - Isolated Mock URLProtocol & Thread-Safe Counter

private final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ initial: T) { self.storage = initial }
    func set(_ newValue: T) {
        lock.lock()
        storage = newValue
        lock.unlock()
    }
    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private final class MockRefreshURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) -> (Int, Data))?

    static func reset(_ newHandler: @escaping @Sendable (URLRequest) -> (Int, Data)) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()

        let (status, data) = current?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://api.example.test")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
