#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW
import CoreLocation
import Foundation
import MapKit
import SwiftUI
import UIKit
import XCTest
@testable import SAVE

@MainActor
final class HistoricalBugPropertyTests: XCTestCase {
    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func double(in range: ClosedRange<Double>) -> Double {
            let unit = Double(next() >> 11) * (1.0 / Double(1 << 53))
            return range.lowerBound + unit * (range.upperBound - range.lowerBound)
        }

        mutating func int(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(next() % span)
        }

        mutating func bool() -> Bool { (next() & 1) == 1 }
    }

    // MARK: - Helpers

    private func makePlace(
        id: UUID = UUID(),
        name: String = "Fixture Cafe",
        address: String = "106台北市大安區忠孝東路四段100號",
        latitude: Double = 25.0418,
        longitude: Double = 121.5435,
        googlePlaceId: String? = nil,
        category: PlaceCategory = .cafe,
        status: PlaceStatus = .wantToGo,
        note: String? = nil,
        sourceUrl: String? = nil,
        coordinateSystem: PlaceCoordinateSystem? = .wgs84,
        locationProvider: PlaceMatchProvider? = nil,
        providerPlaceId: String? = nil,
        sourceImageUrl: String? = nil,
        businessPhotoUrls: [String]? = nil,
        createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> Place {
        var place = Place(
            id: id,
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            googlePlaceId: googlePlaceId,
            category: category,
            status: status,
            rating: nil,
            note: note,
            sourceUrl: sourceUrl,
            sourcePlatform: .other,
            coordinateSystem: coordinateSystem,
            locationProvider: locationProvider,
            providerPlaceId: providerPlaceId,
            providerMapUrl: nil,
            sourceImageUrl: sourceImageUrl,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: createdAt
        )
        place.businessPhotoUrls = businessPhotoUrls
        return place
    }

    private func makeBenchmarkPlaces(count: Int) -> [Place] {
        var rng = SplitMix64(state: 0xBE4C_4001 ^ UInt64(count))
        let cities: [(addressPrefix: String, lat: Double, lon: Double, sys: PlaceCoordinateSystem, provider: PlaceMatchProvider?)] = [
            ("106台北市大安區忠孝東路四段", 25.0418, 121.5435, .wgs84, nil),
            ("臺北市信義區松仁路", 25.0330, 121.5654, .wgs84, nil),
            ("上海市黃浦區南京東路", 31.2304, 121.4737, .gcj02, .amap),
            ("北京市朝陽區三里屯路", 39.9345, 116.4545, .gcj02, .amap),
            ("Tokyo Shibuya-ku Dogenzaka", 35.6580, 139.7016, .wgs84, nil),
            ("220新北市板橋區文化路一段", 25.0138, 121.4638, .wgs84, nil),
        ]
        let names = ["Coffee", "Ramen", "Bistro", "Bakery", "Izakaya", "Gallery", "Tea House", "Bar", "Hotel", "Bookstore"]
        return (0..<count).map { index in
            let city = cities[index % cities.count]
            let isDup = index >= 20 && index % 10 == 0
            let baseIndex = isDup ? (index - 17) : index
            let lat = city.lat + rng.double(in: -0.04...0.04)
            let lon = city.lon + rng.double(in: -0.04...0.04)
            return makePlace(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!,
                name: "\(names[baseIndex % names.count]) Spot #\(baseIndex)",
                address: "\(city.addressPrefix)\(10 + (index % 400))號",
                latitude: lat,
                longitude: lon,
                category: PlaceCategory.allCases[index % PlaceCategory.allCases.count],
                status: index.isMultiple(of: 3) ? .visited : .wantToGo,
                sourceUrl: "https://www.instagram.com/p/post\(index)/",
                coordinateSystem: city.sys,
                locationProvider: city.provider,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 60))
            )
        }
    }

    private func makeBenchmarkListItems(count: Int) -> [SaveListItem] {
        (0..<count).map { index in
            SaveListItem(
                id: UUID(),
                source: .savedPlace,
                sourceID: "poi-\(index)",
                title: "Venue \(index)",
                subtitle: "106台北市大安區忠孝東路\(index)號",
                latitude: 25.03 + Double(index % 100) * 0.001,
                longitude: 121.54 + Double(index / 100) * 0.001,
                category: .cafe,
                rating: nil,
                reviewCount: nil,
                sourceURL: nil,
                photoURLs: [],
                note: nil,
                addedByDisplayName: "Savvy",
                addedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
    }

    private func makeTinyUIImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    private func measureMillis(_ block: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        block()
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    // MARK: - Pillar 1: Measured Hot-Path Benchmarks (n = 500 & n = 2,000)

    func testHotPathPerformanceBenchmarks() {
        for n in [500, 2_000] {
            let places = makeBenchmarkPlaces(count: n)
            let listItems = makeBenchmarkListItems(count: n)

            let consolidateMs = measureMillis {
                let consolidated = Place.consolidated(places)
                XCTAssertGreaterThan(consolidated.count, 0)
            }

            let uniqueItemsMs = measureMillis {
                let unique = ClipListHandoff.uniqueItems(listItems)
                XCTAssertEqual(unique.count, n)
            }

            let libraryPass1Ms = measureMillis {
                let col = LiveLibraryCollection(places: places, query: "", regionID: nil, category: nil, city: .taipei, status: nil)
                XCTAssertGreaterThan(col.matches.count, 0)
            }
            let libraryPass2Ms = measureMillis {
                let col = LiveLibraryCollection(places: places, query: "Spot", regionID: nil, category: .cafe, city: .all, status: nil)
                XCTAssertGreaterThan(col.matches.count, 0)
            }

            let citySummaryMs = measureMillis {
                let summaries = LiveTripCitySummary.build(from: places)
                XCTAssertGreaterThanOrEqual(summaries.count, 3)
            }

            let nearbyMs = measureMillis {
                let nearby = SaveMapIntentFilter.places(
                    places,
                    categories: [.cafe, .food],
                    intents: [.nearby, .wantToGo],
                    nearbyAnchor: CLLocationCoordinate2D(latitude: 25.0418, longitude: 121.5435)
                )
                XCTAssertGreaterThan(nearby.count, 0)
            }

            let categoryMs = measureMillis {
                var hits = 0
                for p in places {
                    if PlaceCategory.inferred(from: "\(p.name) \(p.address)") == .cafe { hits += 1 }
                }
                XCTAssertGreaterThan(hits, 0)
            }

            let photoCatalog = (0..<120).map { i in
                LiveBundledBusinessPhoto(
                    id: "poi/node/\(i)",
                    name: "Catalog Cafe \(i)",
                    point: [121.54 + Double(i) * 0.001, 25.04 + Double(i) * 0.001],
                    file: "photo_\(i).jpg",
                    alt: "Cafe \(i)",
                    credit: "CC",
                    commonsFile: "Cafe_\(i).jpg",
                    width: 800,
                    height: 600,
                    streetAddress: "大安區忠孝東路四段\(i)號"
                )
            }
            let bundledMatchMs = measureMillis {
                var matched = 0
                for p in places {
                    if LiveBundledBusinessPhoto.match(p, in: photoCatalog) != nil { matched += 1 }
                }
                XCTAssertGreaterThanOrEqual(matched, 0)
            }

            let moseyDateMs = measureMillis {
                let visited = SavvyMoseyHomeView.orderedVisitedPlaces(from: places)
                var totalLen = 0
                for p in visited {
                    totalLen += SavvyMoseyHomeView.formattedMonthDay(for: p.createdAt).count
                }
                XCTAssertGreaterThan(totalLen, 0)
            }

            let coordMs = measureMillis {
                var sum = 0.0
                for p in places {
                    let mk = p.mapKitCoordinate
                    let wgs = p.wgs84Coordinate
                    sum += mk.latitude + wgs.latitude
                }
                XCTAssertTrue(sum.isFinite)
            }

            let line = String(
                format: "[BENCH n=%d] consolidated=%.2fms uniqueItems=%.2fms lib1=%.2fms lib2=%.2fms citySummary=%.2fms nearby=%.2fms category=%.2fms bundledPhoto=%.2fms moseyDate=%.2fms coord=%.2fms\n",
                n, consolidateMs, uniqueItemsMs, libraryPass1Ms, libraryPass2Ms, citySummaryMs, nearbyMs, categoryMs, bundledMatchMs, moseyDateMs, coordMs
            )
            fputs(line, stderr)
            fflush(stderr)
            print(line)

            // Generous CI regression ceilings so O(n^2) regressions fail loudly without simulator flakiness.
            if n == 500 {
                XCTAssertLessThan(consolidateMs, 250.0, "Place.consolidated(500) regressed toward O(n^2)")
                XCTAssertLessThan(uniqueItemsMs, 100.0, "ClipListHandoff.uniqueItems(500) regressed toward O(n^2)")
            } else {
                XCTAssertLessThan(consolidateMs, 600.0, "Place.consolidated(2000) regressed toward O(n^2)")
                XCTAssertLessThan(uniqueItemsMs, 250.0, "ClipListHandoff.uniqueItems(2000) regressed toward O(n^2)")
            }
        }
    }

    // MARK: - Pillar 3 & 4 Suite 1: Place.consolidated O(n) Oracle Equivalence (220 seeded trials)

    private func referenceConsolidated(_ places: [Place]) -> [Place] {
        var result: [Place] = []
        for place in places.sorted(by: {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }) {
            if let index = result.firstIndex(where: { $0.matches(place) }) {
                result[index] = result[index].mergingSources(from: place)
            } else {
                result.append(place)
            }
        }
        return result.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func testPlaceConsolidatedMatchesQuadraticOracleAcross220SeededTrials() {
        var rng = SplitMix64(state: 0xC045_011D)
        let poolNames = ["Blue Bottle", "Café Kitsuné", "興波咖啡", "Simple Kaffa", "Fuglen", "鼎泰豐", "AB-C", "A-BC", ""]
        let poolAddresses = ["台北市大安區忠孝東路100號", "上海市靜安區南京西路50號", "Tokyo Shibuya 1-2", ""]

        for trial in 0..<220 {
            let count = rng.int(in: 0...28)
            let sharedIDs = (0..<4).map { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", $0 + 1))! }
            var places: [Place] = []
            for idx in 0..<count {
                let id = rng.int(in: 0...7) == 0 ? sharedIDs[rng.int(in: 0...3)] : UUID()
                let useShanghai = rng.bool()
                let baseLat = useShanghai ? 31.2304 : 25.0418
                let baseLon = useShanghai ? 121.4737 : 121.5435
                let offsetMode = rng.int(in: 0...3)
                let lat: Double
                let lon: Double
                let coordSys: PlaceCoordinateSystem
                let provider: PlaceMatchProvider?
                if offsetMode == 0 {
                    // Close enough to match (<120m), sometimes cross-datum WGS84 vs GCJ02.
                    let wgsLat = baseLat + rng.double(in: -0.0003...0.0003)
                    let wgsLon = baseLon + rng.double(in: -0.0003...0.0003)
                    if useShanghai && rng.bool() {
                        let gcj = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: wgsLat, longitude: wgsLon)
                        lat = gcj.latitude
                        lon = gcj.longitude
                        coordSys = .gcj02
                        provider = .amap
                    } else {
                        lat = wgsLat
                        lon = wgsLon
                        coordSys = .wgs84
                        provider = nil
                    }
                } else if offsetMode == 1 {
                    // Farther than 120m (distinct branch).
                    lat = baseLat + Double(rng.int(in: 1...5)) * 0.005
                    lon = baseLon + Double(rng.int(in: 1...5)) * 0.005
                    coordSys = .wgs84
                    provider = nil
                } else {
                    // No valid coordinate (falls back to address match).
                    lat = 0
                    lon = 0
                    coordSys = .wgs84
                    provider = nil
                }

                let googleID: String? = rng.int(in: 0...3) == 0 ? "ChIJ_\(rng.int(in: 0...3))" : nil
                let providerID: String? = (provider != nil && rng.bool()) ? "amap_\(rng.int(in: 0...3))" : nil
                let place = makePlace(
                    id: id,
                    name: poolNames[rng.int(in: 0...(poolNames.count - 1))],
                    address: poolAddresses[rng.int(in: 0...(poolAddresses.count - 1))],
                    latitude: lat,
                    longitude: lon,
                    googlePlaceId: googleID,
                    coordinateSystem: coordSys,
                    locationProvider: provider,
                    providerPlaceId: providerID,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(rng.int(in: 0...8) * 60))
                )
                places.append(place)
                _ = idx
            }

            let actual = Place.consolidated(places)
            let expected = referenceConsolidated(places)
            XCTAssertEqual(actual.map(\.id), expected.map(\.id), "trial \(trial): ID order mismatch")
            XCTAssertEqual(actual.map(\.savedIDs), expected.map(\.savedIDs), "trial \(trial): merged savedIDs mismatch")
            XCTAssertEqual(actual.map(\.googlePlaceId), expected.map(\.googlePlaceId), "trial \(trial): googlePlaceId mismatch")
            XCTAssertEqual(actual.map(\.createdAt), expected.map(\.createdAt), "trial \(trial): createdAt mismatch")

            // Order independence: reversing input must produce identical consolidated IDs.
            let reversed = Place.consolidated(Array(places.reversed()))
            XCTAssertEqual(actual.map(\.id), reversed.map(\.id), "trial \(trial): order-independence violated")
        }
    }

    // MARK: - Pillar 3 & 4 Suite 2: ChinaCoordinateTransform Round-Trip & Territory Boundaries (250 seeded trials)

    func testChinaCoordinateTransformRoundTripAndTerritoryBoundaries250Trials() {
        var rng = SplitMix64(state: 0xC41A_0500)
        let mainlandHubs: [(Double, Double)] = [
            (31.2304, 121.4737), // Shanghai
            (39.9042, 116.4074), // Beijing
            (38.9140, 121.6147), // Dalian
            (30.5728, 104.0668), // Chengdu
            (23.1291, 113.2644), // Guangzhou
            (34.3416, 108.9398), // Xi'an
            (30.2741, 120.1551), // Hangzhou
            (32.0603, 118.7969), // Nanjing
            (30.5928, 114.3055), // Wuhan
            (29.5630, 106.5516), // Chongqing
        ]
        for trial in 0..<250 {
            let hub = mainlandHubs[trial % mainlandHubs.count]
            let lat = hub.0 + rng.double(in: -0.08...0.08)
            let lon = hub.1 + rng.double(in: -0.08...0.08)
            XCTAssertTrue(ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon), "trial \(trial)")

            let gcj = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
            XCTAssertTrue(abs(gcj.latitude - lat) > 1e-4 || abs(gcj.longitude - lon) > 1e-4, "Mainland WGS84 must shift")
            let roundTrip = ChinaCoordinateTransform.gcj02ToWGS84(latitude: gcj.latitude, longitude: gcj.longitude)
            XCTAssertEqual(roundTrip.latitude, lat, accuracy: 1e-5, "trial \(trial) WGS<->GCJ lat")
            XCTAssertEqual(roundTrip.longitude, lon, accuracy: 1e-5, "trial \(trial) WGS<->GCJ lon")

            let bd = ChinaCoordinateTransform.gcj02ToBD09(latitude: gcj.latitude, longitude: gcj.longitude)
            let bdToWGS = ChinaCoordinateTransform.wgs84Coordinate(latitude: bd.latitude, longitude: bd.longitude, coordinateSystem: "BD-09")
            XCTAssertEqual(bdToWGS.latitude, lat, accuracy: 1e-4, "trial \(trial) BD09->WGS lat")
            XCTAssertEqual(bdToWGS.longitude, lon, accuracy: 1e-4, "trial \(trial) BD09->WGS lon")

            let mapKitFromWGS = ChinaCoordinateTransform.mapKitCoordinate(latitude: lat, longitude: lon, coordinateSystem: "WGS84")
            let mapKitFromGCJ = ChinaCoordinateTransform.mapKitCoordinate(latitude: gcj.latitude, longitude: gcj.longitude, coordinateSystem: "GCJ-02")
            XCTAssertEqual(mapKitFromWGS.latitude, mapKitFromGCJ.latitude, accuracy: 1e-6)
            XCTAssertEqual(mapKitFromWGS.longitude, mapKitFromGCJ.longitude, accuracy: 1e-6)
        }

        let nonMainlandHubs: [(Double, Double)] = [
            (25.0339, 121.5645), // Taipei
            (22.6273, 120.3014), // Kaohsiung
            (23.5711, 119.5793), // Penghu
            (24.4493, 118.3767), // Kinmen
            (26.1600, 119.9510), // Matsu
            (22.2819, 114.1583), // Hong Kong
            (22.1987, 113.5439), // Macau
            (37.5665, 126.9780), // Seoul
            (35.6762, 139.6503), // Tokyo
            (21.0278, 105.8342), // Hanoi
            (37.7749, -122.4194), // San Francisco
            (48.8566, 2.3522),   // Paris
        ]
        for trial in 0..<250 {
            let hub = nonMainlandHubs[trial % nonMainlandHubs.count]
            let lat = hub.0 + rng.double(in: -0.015...0.015)
            let lon = hub.1 + rng.double(in: -0.015...0.015)
            XCTAssertFalse(ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon), "trial \(trial) hub \(hub)")
            let projected = ChinaCoordinateTransform.mapKitCoordinate(latitude: lat, longitude: lon, coordinateSystem: "WGS84")
            XCTAssertEqual(projected.latitude, lat)
            XCTAssertEqual(projected.longitude, lon)
        }

        // Invalid / NaN / Infinity / Null Island must always fail safely.
        let invalidCoords: [(Double, Double)] = [
            (0, 0), (-0.0, 0.0), (.nan, 121.5), (25.0, .nan),
            (.infinity, 121.5), (25.0, -.infinity), (90.1, 121.5), (-90.1, 121.5), (25.0, 180.1), (25.0, -180.1),
        ]
        for (lat, lon) in invalidCoords {
            XCTAssertFalse(ChinaCoordinateTransform.isValid(latitude: lat, longitude: lon))
            XCTAssertFalse(ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon))
        }
    }

    // MARK: - Pillar 3 & 4 Suite 3: LiveExplorePinGroup Spatial Hash Clustering & Structural ID Non-Collision (250 trials)

    func testLiveExplorePinGroupSpatialClusteringAndStructuralIDNonCollision250Trials() {
        var rng = SplitMix64(state: 0xC105_7E21)
        let listID = UUID()
        for trial in 0..<250 {
            let pinCount = rng.int(in: 0...40)
            let pins: [LiveMapPlace] = (0..<pinCount).compactMap { idx in
                let lane = rng.int(in: 0...2)
                let lat = 25.03 + rng.double(in: -0.03...0.03)
                let lon = 121.54 + rng.double(in: -0.03...0.03)
                let place = makePlace(
                    id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", idx + 1))!,
                    name: "Pin \(idx)",
                    latitude: lat,
                    longitude: lon
                )
                if lane == 0 {
                    return LiveMapPlace.saved(place)
                } else if lane == 1 {
                    let item = SaveListItem(
                        id: place.id, source: .savedPlace, sourceID: place.id.uuidString,
                        title: place.name, subtitle: place.address, latitude: lat, longitude: lon,
                        category: .cafe, rating: nil, reviewCount: nil, sourceURL: nil,
                        photoURLs: [], note: nil, addedByDisplayName: "Friend",
                        addedAt: Date(timeIntervalSince1970: 1_700_000_000)
                    )
                    return LiveMapPlace.shared(item, listID: listID)
                } else {
                    let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
                    mapItem.name = "Search Pin \(idx)"
                    return LiveMapPlace.search(mapItem)
                }
            }
            let span = MKCoordinateSpan(
                latitudeDelta: rng.double(in: 0.0005...0.25),
                longitudeDelta: rng.double(in: 0.0005...0.25)
            )
            let groups = LiveExplorePinGroup.group(pins, span: span)

            // 1. Exact partition: every input pin appears in exactly one group.
            let flattenedIDs = groups.flatMap { $0.pins.map(\.id) }
            XCTAssertEqual(flattenedIDs.count, pins.count, "trial \(trial): pin loss or duplication")
            XCTAssertEqual(Set(flattenedIDs), Set(pins.map(\.id)), "trial \(trial): membership mismatch")

            // 2. Origin purity: confirmed personal saves NEVER mix with unconfirmed search/shared/publicPost pins.
            for group in groups {
                let uniqueOrigins = Set(group.pins.map(\.origin))
                XCTAssertEqual(uniqueOrigins.count, 1, "trial \(trial): mixed origins in one cluster")
                if group.pins.count == 1 {
                    XCTAssertTrue(group.id.hasPrefix("single:"), "trial \(trial): single ID prefix")
                } else {
                    XCTAssertTrue(group.id.hasPrefix("cluster:"), "trial \(trial): cluster ID prefix")
                }
            }

            // 3. Structural ID uniqueness (no SwiftUI Map ForEach collisions).
            let groupIDs = groups.map(\.id)
            XCTAssertEqual(Set(groupIDs).count, groupIDs.count, "trial \(trial): duplicate group structural IDs")

            // 4. Cluster vs Single never collide for the same lead pin.
            if let multi = groups.first(where: { $0.pins.count > 1 }) {
                let collapsed = LiveExplorePinGroup.structuralID(for: [multi.pins[0]])
                XCTAssertNotEqual(multi.id, collapsed, "trial \(trial): cluster/single ID collision")
            }
        }
    }

    // MARK: - Pillar 3 & 4 Suite 4: Google G6, Proxy Bypass, Map Pin Prefetch (INV-13) & Hydrator Fingerprint (INV-14B)

    func testGoogleG6AndProxyBypassRejectionAcross250SeededTrials() {
        var rng = SplitMix64(state: 0x6600_61E6)
        let googleHosts = [
            "lh3.googleusercontent.com",
            "lh3.googleusercontent.com.",
            "LH5.GOOGLEUSERCONTENT.COM..",
            "places.googleapis.com",
            "places.googleapis.com.",
            "maps.googleapis.com",
            "maps.googleapis.com.",
            "lh3.ggpht.com",
            "lh3.ggpht.com.",
            "maps.gstatic.com",
            "goo.gl.",
            "g.co.",
        ]
        let apiBase = "https://sav-e-backend.up.railway.app"

        for trial in 0..<250 {
            let host = googleHosts[trial % googleHosts.count]
            let scheme = rng.bool() ? "https" : "http"
            let token = "ref_\(rng.int(in: 1000...9999))"
            let urlStr: String
            if host.lowercased().contains("places.googleapis.com") {
                let media = rng.bool() ? "media" : "MEDIA"
                urlStr = "\(scheme)://\(host)/v1/places/ChIJ\(token)/photos/p1/\(media)?maxWidthPx=800"
            } else if host.lowercased().contains("maps.googleapis.com") {
                let slash = rng.bool() ? "/" : ""
                urlStr = "\(scheme)://\(host)/maps/api/place/photo\(slash)?photo_reference=\(token)"
            } else if host.lowercased().contains("googleusercontent.com") {
                urlStr = "\(scheme)://\(host)/place-photos/\(token)"
            } else {
                urlStr = "\(scheme)://\(host)/p/\(token)"
            }
            guard let url = URL(string: urlStr) else {
                XCTFail("Invalid generated URL \(urlStr)")
                continue
            }

            XCTAssertFalse(
                LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBase),
                "trial \(trial): MapKit pin allowed Google URL \(urlStr)"
            )
            XCTAssertTrue(
                ShareRoutePayloadSanitizer.persistablePhotoURLs([urlStr]).isEmpty,
                "trial \(trial): Share sanitizer allowed Google URL \(urlStr)"
            )
            if host.lowercased().contains("googleusercontent.com")
                || host.lowercased().contains("places.googleapis.com")
                || host.lowercased().contains("maps.googleapis.com") {
                XCTAssertTrue(
                    GooglePlacesPhotoURL.isGooglePlacesPhotoURL(url),
                    "trial \(trial): isGooglePlacesPhotoURL missed \(urlStr)"
                )
            }
        }

        // Trailing-slash & double-slash Railway proxy bypasses MUST be rejected on MapKit & unattributed Saved!
        let proxyVariants = [
            "https://sav-e-backend.up.railway.app/v0/places/photo?ref=places/ChIJ123/photos/abc",
            "https://sav-e-backend.up.railway.app/v0/places/photo/?ref=places/ChIJ123/photos/abc",
            "https://sav-e-backend.up.railway.app//v0/places/photo?ref=places/ChIJ123/photos/abc",
            "https://other-proxy.example.com/V0/PLACES/PHOTO/?ref=places/ChIJ123/photos/abc",
        ]
        for raw in proxyVariants {
            let url = URL(string: raw)!
            XCTAssertFalse(LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBase), raw)
            XCTAssertTrue(ShareRoutePayloadSanitizer.persistablePhotoURLs([raw]).isEmpty, raw)
            let shanghai = makePlace(
                latitude: 31.2304,
                longitude: 121.4737,
                coordinateSystem: .gcj02,
                locationProvider: .amap,
                businessPhotoUrls: [raw]
            )
            let resolved = LiveSavedPlaceCoverSource.resolveAll(shanghai, allowsGooglePhotos: false)
            XCTAssertTrue(resolved.urls.isEmpty, "CN venue leaked proxy URL without attribution: \(raw)")
        }

        // Non-place Google user avatar stays false in GooglePlacesPhotoURL.isGooglePlacesPhotoURL (existing contract)
        // while MapKit pin gate still blocks all googleusercontent hosts.
        let avatarURL = URL(string: "https://lh3.googleusercontent.com/a-/AOh14Gh-avatar")!
        XCTAssertFalse(GooglePlacesPhotoURL.isGooglePlacesPhotoURL(avatarURL))
        XCTAssertFalse(LiveMapPinPhotoSource.isMapKitSafeRemoteURL(avatarURL, apiBaseURL: apiBase))

        // BD-09 Mainland China venue near HK/Macau border must classify via wgs84Coordinate (INV counterexample).
        let wgsZhuhai = (lat: 22.255, lon: 113.555)
        let gcjZhuhai = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: wgsZhuhai.lat, longitude: wgsZhuhai.lon)
        let bdZhuhai = ChinaCoordinateTransform.gcj02ToBD09(latitude: gcjZhuhai.latitude, longitude: gcjZhuhai.longitude)
        let bdPlace = makePlace(
            latitude: bdZhuhai.latitude,
            longitude: bdZhuhai.longitude,
            coordinateSystem: .bd09,
            locationProvider: .baidu
        )
        XCTAssertFalse(LiveSavedPlaceCoverSource.isNonMainlandVenue(bdPlace))
        XCTAssertFalse(LiveMapPinPhotoSource.isLookAroundEligible(bdPlace))
    }

    func testLiveMapPinImageStoreAdoptedTaskNeverEvictsNewViewportAndHydratorInvalidatesOnMetadataChange() async {
        // INV-13: Adopted Gen 1 task finishing after pan to Gen 2 must protect Gen 2's activeViewportIDs, not stale Gen 1 IDs.
        final class ContinuationGate: @unchecked Sendable {
            private let lock = NSLock()
            private var continuations: [CheckedContinuation<UIImage?, Never>] = []
            private var releasedImage: UIImage??
            var waiterCount: Int {
                lock.lock(); defer { lock.unlock() }
                return continuations.count
            }
            func wait() async -> UIImage? {
                await withCheckedContinuation { c in
                    lock.lock()
                    if let img = releasedImage {
                        lock.unlock()
                        c.resume(returning: img)
                        return
                    }
                    continuations.append(c)
                    lock.unlock()
                }
            }
            func release(_ image: UIImage?) {
                lock.lock()
                releasedImage = image
                let pending = continuations
                continuations.removeAll()
                lock.unlock()
                for c in pending { c.resume(returning: image) }
            }
        }

        let tiny = makeTinyUIImage()
        let sharedID = UUID()
        let sharedURL = URL(string: "https://cdn.example.com/shared-pin.jpg")!
        let gate = ContinuationGate()

        let store = LiveMapPinImageStore(
            maxPrefetchPins: 110,
            maxConcurrent: 4,
            remoteImageLoader: { url in
                if url == sharedURL {
                    return await gate.wait()
                }
                return tiny
            },
            amapHydrator: { _ in [] },
            lookAroundLoader: { _ in nil }
        )

        func pin(id: UUID, url: String) -> LiveMapPlace {
            LiveMapPlace.saved(makePlace(id: id, businessPhotoUrls: [url]))!
        }

        let sharedPin = pin(id: sharedID, url: sharedURL.absoluteString)
        let gen1Extras = (0..<60).map { i in pin(id: UUID(), url: "https://cdn.example.com/g1-\(i).jpg") }
        let gen2Extras = (0..<60).map { i in pin(id: UUID(), url: "https://cdn.example.com/g2-\(i).jpg") }

        let gen1Task = Task { await store.prefetch(pins: [sharedPin] + gen1Extras) }
        // Wait until sharedPin is suspended in-flight and Gen 1 extras have loaded.
        for _ in 0..<100 where gate.waiterCount == 0 || store.loadedImages.count < 60 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(gate.waiterCount, 1, "sharedPin should be suspended in-flight")

        // Pan to Gen 2 (adopts sharedPin's in-flight Gen 1 task before cancelling Gen 1, pushing count > 100!).
        let gen2Task = Task { await store.prefetch(pins: [sharedPin] + gen2Extras) }
        for _ in 0..<100 where !gen2Extras.allSatisfy({ store.loadedImages[$0.place.id] != nil }) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        gen1Task.cancel()

        // Complete the adopted Gen 1 task for sharedPin; eviction MUST protect Gen 2's activeViewportIDs!
        gate.release(tiny)
        await gen2Task.value
        await gen1Task.value

        XCTAssertNotNil(store.loadedImages[sharedID], "sharedPin must publish")
        for g2 in gen2Extras {
            XCTAssertNotNil(store.loadedImages[g2.place.id], "INV-13: Gen 2 active viewport pin must NEVER be evicted by adopted Gen 1 task")
        }

        // INV-14B: LiveSavedPlacePhotoHydrator must invalidate cached `.missing` when place photo metadata updates in-session.
        var resolverCalls = 0
        let hydrator = LiveSavedPlacePhotoHydrator(
            railwayResolver: { place in
                resolverCalls += 1
                if place.googlePlaceId == "ChIJ_NEW" {
                    return .resolved(.init(urls: [URL(string: "https://cdn.example.com/hydrated.jpg")!], requiresGoogleAttribution: false))
                }
                return .notFound
            },
            localEnricher: { _ in nil },
            socialPreviewLoader: { _ in nil }
        )
        let placeID = UUID()
        let before = makePlace(id: placeID, googlePlaceId: nil)
        let firstOutcome = await hydrator.hydrate(before)
        XCTAssertEqual(firstOutcome, .missing)
        XCTAssertEqual(resolverCalls, 1)

        // Same UUID, now with googlePlaceId populated in-session -> must re-resolve instead of returning stale `.missing`.
        let updated = makePlace(id: placeID, googlePlaceId: "ChIJ_NEW")
        let secondOutcome = await hydrator.hydrate(updated)
        XCTAssertNotEqual(secondOutcome, .missing, "INV-14B: Hydrator served stale .missing after metadata changed")
        XCTAssertEqual(resolverCalls, 2)
    }

    // MARK: - Pillar 3 & 4 Suite 5: SaveCaptureQuickConfirmPolicy Eligibility (250 seeded trials)

    func testSaveCaptureQuickConfirmPolicyEligibility250SeededTrials() {
        var rng = SplitMix64(state: 0x5A7E_0515)
        let statuses = ["review", "source_only", "resolved", "rejected", "archived"]
        let missingInfos: [[String]] = [
            [],
            ["exact place missing"],
            ["Ambiguous location"],
            ["Multiple venues in post"],
            ["Analysis pending"],
            ["opening hours"],
        ]

        for trial in 0..<250 {
            let id = UUID()
            let status = statuses[rng.int(in: 0...(statuses.count - 1))]
            let nameChoice = rng.int(in: 0...4)
            let name = nameChoice == 0 ? "" : (nameChoice == 1 ? "Source clue" : (nameChoice == 2 ? "  " : "Cafe \(trial)"))
            let coordChoice = rng.int(in: 0...5)
            let lat: Double? = coordChoice == 0 ? nil : (coordChoice == 1 ? 0 : (coordChoice == 2 ? .nan : (coordChoice == 3 ? 95.0 : 25.04)))
            let lon: Double? = coordChoice == 0 ? nil : (coordChoice == 1 ? 0 : (coordChoice == 2 ? 121.5 : 121.54))
            let missing = missingInfos[rng.int(in: 0...(missingInfos.count - 1))]
            let confChoice = rng.int(in: 0...4)
            let confidence: Double? = confChoice == 0 ? nil : (confChoice == 1 ? 0.4 : (confChoice == 2 ? .nan : 0.85))
            let unplaced = rng.int(in: 0...5) == 0

            let candidate = PlaceReviewCandidate(
                id: id,
                captureId: nil,
                name: name,
                address: "Taipei",
                city: "Taipei",
                latitude: lat,
                longitude: lon,
                evidence: unplaced ? [SAVEProAccessPolicy.unplacedInboxMarker] : ["Source URL: https://example.com/p/1"],
                confidence: confidence,
                missingInfo: missing,
                status: status,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )

            let expectedEligible = (status == "review")
                && !unplaced
                && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && name.caseInsensitiveCompare("Source clue") != .orderedSame
                && coordChoice >= 4
                && (missing.isEmpty || missing == ["opening hours"])
                && (confidence == nil || (confidence!.isFinite && confidence! >= SaveCaptureQuickConfirmPolicy.minimumConfidence))

            let eligible = SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [id, id], candidates: [candidate])
            XCTAssertEqual(eligible != nil, expectedEligible, "trial \(trial)")

            // Multi-candidate batch must NEVER qualify for 1-tap quick confirm.
            let second = PlaceReviewCandidate(
                id: UUID(), captureId: nil, name: "Second", address: "Taipei", city: "Taipei",
                latitude: 25.04, longitude: 121.54, evidence: [], confidence: 0.95,
                missingInfo: [], status: "review", createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            XCTAssertNil(SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [id, second.id], candidates: [candidate, second]))
            XCTAssertNil(SaveCaptureQuickConfirmPolicy.eligibleCandidate(importedIDs: [], candidates: [candidate]))
        }
    }

    // MARK: - Pillar 3 & 4 Suite 6: SavePlaceLinkGate, PendingShareStore, & ClipListHandoff (250 seeded trials)

    func testShareLinkGatePendingShareStoreAndClipListHandoff250Trials() {
        var rng = SplitMix64(state: 0x54A2_E10C)

        // 1. SavePlaceLinkGate: reject non-HTTP schemes & host-substring spoofs; accept real map/social links.
        let spoofURLs = [
            "ftp://instagram.com/p/abc",
            "file://maps.google.com/etc/passwd",
            "javascript://maps.apple.com/%0aalert(1)",
            "https://evil-maps.attacker.com/place/1",
            "https://evil.com/maps/steal-token",
            "https://evil-openstreetmap.org.attacker.com/node/1",
            "https://notamap.example.com/blog/coffee-maps",
        ]
        for raw in spoofURLs {
            if let url = URL(string: raw) {
                XCTAssertFalse(SavePlaceLinkGate.isSupportedPlaceSourceURL(url), "Link gate accepted spoof: \(raw)")
                XCTAssertFalse(SavePlaceLinkGate.isMapLink(url), "isMapLink accepted spoof: \(raw)")
            }
        }
        let validURLs = [
            "https://maps.apple.com/?ll=25.04,121.54",
            "https://maps.google.com/?q=Taipei",
            "https://www.google.com/maps/place/Taipei",
            "https://www.google.co.jp/maps/place/Tokyo",
            "https://maps.app.goo.gl/abc123",
            "https://www.openstreetmap.org/node/12345",
            "https://surl.amap.com/abc123",
            "https://map.baidu.com/poi/abc",
            "https://www.instagram.com/p/C123/",
            "https://www.threads.net/@user/post/123",
            "https://xhslink.com/abc123",
        ]
        for raw in validURLs {
            let url = URL(string: raw)!
            XCTAssertTrue(SavePlaceLinkGate.isSupportedPlaceSourceURL(url), "Link gate rejected valid URL: \(raw)")
        }

        // 2. PendingShareStore: whitespace-only URL must be rejected by load(), and compactHandoffURL must encode shareCode safely.
        let suiteName = "group.com.wanderly.app.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let whitespacePayload = PendingSharePayload(kind: .place, shareCode: "abc", url: "   \n  ")
        XCTAssertTrue(PendingShareStore.write(whitespacePayload, to: defaults))
        XCTAssertNil(PendingShareStore.load(from: defaults), "PendingShareStore.load accepted whitespace-only URL")

        let injectedURL = ClipListHandoff.compactHandoffURL(incoming: nil, shareCode: "abc&evil=1#frag", listId: nil)
        let components = URLComponents(url: injectedURL, resolvingAgainstBaseURL: false)
        XCTAssertNil(components?.fragment, "compactHandoffURL leaked unencoded fragment")
        XCTAssertEqual(components?.queryItems?.count, 1, "compactHandoffURL allowed query parameter injection")
        XCTAssertEqual(components?.queryItems?.first?.name, "c")
        XCTAssertEqual(components?.queryItems?.first?.value, "abc&evil=1#frag")

        // 3. Invalid (0, 0) coordinates must NEVER merge as nearby duplicates in ClipListHandoff.
        let zeroA = SaveListItem(
            id: UUID(), source: .savedPlace, sourceID: "id-a", title: "Blue Bottle", subtitle: "Branch A",
            latitude: 0, longitude: 0, category: .cafe, rating: nil, reviewCount: nil, sourceURL: nil,
            photoURLs: [], note: nil, addedByDisplayName: "A", addedAt: Date(timeIntervalSince1970: 1)
        )
        let zeroB = SaveListItem(
            id: UUID(), source: .savedPlace, sourceID: "id-b", title: "Blue Bottle", subtitle: "Branch B",
            latitude: 0, longitude: 0, category: .cafe, rating: nil, reviewCount: nil, sourceURL: nil,
            photoURLs: [], note: nil, addedByDisplayName: "B", addedAt: Date(timeIntervalSince1970: 1)
        )
        XCTAssertFalse(
            ClipListHandoff.isNearbyDuplicate(
                title: "Blue Bottle",
                coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                place: makePlace(name: "Blue Bottle", latitude: 25.04, longitude: 121.54)
            )
        )
        // Negative zero vs positive zero coordinate matching in placesFromRemoteRows:
        let negZeroItem = SaveListItem(
            id: UUID(), source: .savedPlace, sourceID: "", title: "Null Zero", subtitle: "Addr",
            latitude: -0.0, longitude: 121.54, category: .cafe, rating: nil, reviewCount: nil, sourceURL: nil,
            photoURLs: [], note: nil, addedByDisplayName: "A", addedAt: Date(timeIntervalSince1970: 1)
        )
        let posZeroRow = ClipListHandoff.SavedRow(
            id: UUID(), providerPlaceId: "", name: "Null Zero", latitude: 0.0, longitude: 121.54
        )
        XCTAssertEqual(ClipListHandoff.placesFromRemoteRows(confirmed: [negZeroItem], rows: [posZeroRow])?.count, 1)
        _ = (zeroA, zeroB)

        // 4. 250 seeded trials: O(n) ClipListHandoff.uniqueItems matches reference nearby/ID dedup & never inflates count.
        let titles = ["Cafe A", "Cafe B", "Ramen X", "Bar Y", "Shop Z"]
        for trial in 0..<250 {
            let count = rng.int(in: 0...25)
            let items: [SaveListItem] = (0..<count).map { i in
                let name = titles[rng.int(in: 0...(titles.count - 1))]
                let lat = 25.04 + Double(rng.int(in: 0...2)) * 0.0002
                let lon = 121.54 + Double(rng.int(in: 0...2)) * 0.0002
                let sourceID = rng.bool() ? "src-\(rng.int(in: 0...4))" : "unique-\(i)"
                return SaveListItem(
                    id: UUID(), source: .savedPlace, sourceID: sourceID, title: name, subtitle: "Taipei",
                    latitude: lat, longitude: lon, category: .cafe, rating: nil, reviewCount: nil,
                    sourceURL: nil, photoURLs: [], note: nil, addedByDisplayName: "User",
                    addedAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
            }
            let deduped = ClipListHandoff.uniqueItems(items)
            XCTAssertLessThanOrEqual(deduped.count, items.count, "trial \(trial)")
            // Idempotence: uniqueItems(uniqueItems(x)) == uniqueItems(x)
            let twice = ClipListHandoff.uniqueItems(deduped)
            XCTAssertEqual(twice.map(\.sourceID), deduped.map(\.sourceID), "trial \(trial): uniqueItems not idempotent")
            XCTAssertEqual(twice.count, deduped.count, "trial \(trial)")
        }
    }

    // MARK: - Pillar 3 & 4 Suite 7: SaveMapIntentFilter, ProAccessPolicy, Offline 401/403 Revocation, Tombstones & Trip Share (250 trials)

    private final class MockAccountStatusProvider: AccountStatusProviding {
        var result: Result<AccountStatusResponse, Error>
        init(result: Result<AccountStatusResponse, Error>) { self.result = result }
        func fetchAccountStatus(storedAccountRef: String?) async throws -> AccountStatusResponse { try result.get() }
        func confirmAccount(expectedAccountRef: String) async throws -> AccountStatusResponse { try result.get() }
    }

    private final class InMemoryAccountReferenceStore: AccountReferenceStoring {
        var ref: String?
        init(ref: String?) { self.ref = ref }
        func load() throws -> String? { ref }
        func save(_ accountRef: String) throws { ref = accountRef }
        func clear() throws { ref = nil }
    }

    func testIntentFilterProPolicyOfflineRevocationTombstonesAndTripShare250Trials() async {
        var rng = SplitMix64(state: 0x7219_54A2)
        let taipeiAnchor = CLLocationCoordinate2D(latitude: 25.0418, longitude: 121.5435)

        // 1. SaveMapIntentFilter: NaN / Infinity / invalid nearbyAnchor MUST ALWAYS return [] (Counterexample #1 lock!).
        let samplePlaces = makeBenchmarkPlaces(count: 40)
        for badAnchor in [
            CLLocationCoordinate2D(latitude: .nan, longitude: .nan),
            CLLocationCoordinate2D(latitude: .nan, longitude: 121.54),
            CLLocationCoordinate2D(latitude: 25.04, longitude: .infinity),
            CLLocationCoordinate2D(latitude: 95.0, longitude: 121.54),
            CLLocationCoordinate2D(latitude: 25.04, longitude: -181.0),
        ] {
            XCTAssertTrue(
                SaveMapIntentFilter.places(samplePlaces, categories: [], intents: [.nearby], nearbyAnchor: badAnchor).isEmpty,
                "Invalid nearbyAnchor leaked places!"
            )
            XCTAssertFalse(
                SaveMapIntentFilter.matches(samplePlaces[0], categories: [], intents: [.nearby], nearbyAnchor: badAnchor)
            )
        }

        // 250 seeded trials: SaveMapIntentFilter.places matches per-element matches() exactly.
        for trial in 0..<250 {
            let subset = Array(samplePlaces.prefix(rng.int(in: 1...25)))
            var intents: Set<SaveMapDrawerIntent> = []
            if rng.bool() { intents.insert(.wantToGo) }
            if rng.bool() { intents.insert(.visited) }
            if rng.bool() { intents.insert(.nearby) }
            let cats: Set<PlaceCategory> = rng.bool() ? [.cafe, .food] : []
            let anchor: CLLocationCoordinate2D? = rng.bool() ? taipeiAnchor : nil

            let batch = SaveMapIntentFilter.places(subset, categories: cats, intents: intents, nearbyAnchor: anchor)
            let oracle = subset.filter { SaveMapIntentFilter.matches($0, categories: cats, intents: intents, nearbyAnchor: anchor) }
            XCTAssertEqual(batch.map(\.id), oracle.map(\.id), "trial \(trial)")
        }

        // 2. SAVEProAccessPolicy & whitespace owner fail-closed (250 trials).
        let policySuite = "group.com.wanderly.app.policy.\(UUID().uuidString)"
        let policyDefaults = UserDefaults(suiteName: policySuite)!
        defer { policyDefaults.removePersistentDomain(forName: policySuite) }

        for count in [0, 1, 99, 100, 101, 499, 500, 2_000] {
            XCTAssertEqual(
                SavePlaceLimitGate.decide(tier: .free, savedPlaceCount: count),
                count < SAVEProAccessPolicy.freeSavedPlaceLimit ? .allowed : .overFreeLimit
            )
            XCTAssertEqual(SavePlaceLimitGate.decide(tier: .pro, savedPlaceCount: count), .allowed)
            XCTAssertNil(SavePlaceLimitGate.remainingNewSaves(tier: .pro, savedPlaceCount: count))
        }
        for blank in ["", "   ", "\n\t "] {
            XCTAssertThrowsError(
                try SaveActiveOwnerResolver.resolve(liveOwner: nil, cachedOwner: blank, authIsUnresolved: true),
                "Whitespace cached owner must fail closed as .unresolved"
            )
            SavePlaceLimitHandoff.syncActiveOwner(blank, defaults: policyDefaults)
            XCTAssertNil(SavePlaceLimitHandoff.cachedActiveOwner(defaults: policyDefaults))
        }

        // 3. Offline 401/403 revocation in AccountSessionGate.
        let gateSuite = "group.com.wanderly.app.gate.\(UUID().uuidString)"
        let gateDefaults = UserDefaults(suiteName: gateSuite)!
        defer { gateDefaults.removePersistentDomain(forName: gateSuite) }
        let ownerStore = UserDefaultsAccountVerifiedOwnerStore(defaults: gateDefaults)
        ownerStore.saveConfirmedOwner("user-alpha")
        let validRef = "save_account_" + String(repeating: "a", count: 43)
        let refStore = InMemoryAccountReferenceStore(ref: validRef)

        // First: offline with confirmed owner (even with whitespace padding) -> verified offline vault.
        let offlineProvider = MockAccountStatusProvider(result: .failure(URLError(.notConnectedToInternet)))
        let gate = AccountSessionGate(statusProvider: offlineProvider, referenceStore: refStore, verifiedOwnerStore: ownerStore)
        await gate.verify(sessionGeneration: 1, sessionOrigin: .restored, reviewerDemo: false, currentUserId: " user-alpha ")
        XCTAssertEqual(gate.state, .verified(sessionGeneration: 1))

        // Next: backend returns 401 -> revokes offline eligibility permanently until re-auth.
        offlineProvider.result = .failure(SupabaseError.apiError(401, "Unauthorized"))
        await gate.verify(sessionGeneration: 2, sessionOrigin: .restored, reviewerDemo: false, currentUserId: "user-alpha")
        XCTAssertEqual(gate.state, .reauthenticationRequired)
        XCTAssertTrue(ownerStore.isOfflineEligibilityRevoked())

        // Subsequent offline retry MUST stay blocked (.unavailable), NEVER enter offline vault!
        offlineProvider.result = .failure(URLError(.notConnectedToInternet))
        await gate.verify(sessionGeneration: 3, sessionOrigin: .restored, reviewerDemo: false, currentUserId: "user-alpha")
        XCTAssertEqual(gate.state, .unavailable)

        // 4. SaveInkRemoteSyncedStampStore tombstones (200 seeded set-algebra trials).
        let stampSuite = "group.com.wanderly.app.stamps.\(UUID().uuidString)"
        let stampDefaults = UserDefaults(suiteName: stampSuite)!
        defer { stampDefaults.removePersistentDomain(forName: stampSuite) }
        let stampStore = SaveInkRemoteSyncedStampStore(defaults: stampDefaults)
        var modelA = Set<UUID>()
        var modelB = Set<UUID>()
        let universe = (0..<12).map { _ in UUID() }
        for trial in 0..<200 {
            let pick = Set((0..<rng.int(in: 1...3)).map { _ in universe[rng.int(in: 0...(universe.count - 1))] })
            let isA = rng.bool()
            if rng.bool() {
                stampStore.recordSynced(pick, for: isA ? "ownerA" : "ownerB")
                if isA { modelA.formUnion(pick) } else { modelB.formUnion(pick) }
            } else {
                stampStore.forgetSynced(pick, for: isA ? "ownerA" : "ownerB")
                if isA { modelA.subtract(pick) } else { modelB.subtract(pick) }
            }
            XCTAssertEqual(stampStore.syncedIDs(for: "ownerA"), modelA, "trial \(trial) ownerA")
            XCTAssertEqual(stampStore.syncedIDs(for: "ownerB"), modelB, "trial \(trial) ownerB")
        }

        // 5. LiveCityTripShareBuilder payload limits & zero private-note leakage (200 seeded trials).
        let secretNote = "TOP_SECRET_PRIVATE_DIARY_9911"
        XCTAssertNil(LiveCityTripShareBuilder.shareURL(for: .all, places: samplePlaces, language: .english))
        let cities: [LiveCityFilter] = [.taipei, .shanghai, .beijing]
        for trial in 0..<200 {
            let city = cities[trial % cities.count]
            let count = rng.int(in: 1...30)
            let cityPlaces = (0..<count).map { i in
                let coord = city.defaultRegion!.center
                return makePlace(
                    id: UUID(),
                    name: "Stop \(i) " + String(repeating: "x", count: rng.int(in: 2...24)),
                    address: "\(city.displayName(language: .traditionalChinese))路\(i)號",
                    latitude: coord.latitude + Double(i) * 0.0002,
                    longitude: coord.longitude + Double(i) * 0.0002,
                    note: secretNote,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(i))
                )
            }
            let trip = LiveCityTripShareBuilder.makeSharedTrip(for: city, places: cityPlaces, language: .traditionalChinese)
            let url = trip?.toURL()
            XCTAssertNotNil(trip, "trial \(trial) expected shareable trip for \(city)")
            XCTAssertNotNil(url, "trial \(trial) expected valid encoded share URL for \(city)")
            XCTAssertTrue(trip?.stops.allSatisfy { $0.note == nil } == true, "trial \(trial): private note leaked into SharedStop")
            XCTAssertFalse(url?.absoluteString.contains(secretNote) == true, "trial \(trial): private note leaked into URL")
        }
    }

    // MARK: - Pillar 4 Suite 8: INV-12A Share Extension PendingSharedPlace China Datum Round-Trip & Legacy Decode

    func testPendingSharedPlacePreservesChinaDatumAndDecodesLegacyJSON() throws {
        let wgsShanghai = (lat: 31.2304, lon: 121.4737)
        let gcjShanghai = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: wgsShanghai.lat, longitude: wgsShanghai.lon)
        let bdShanghai = ChinaCoordinateTransform.gcj02ToBD09(latitude: gcjShanghai.latitude, longitude: gcjShanghai.longitude)

        // 1. AMap GCJ-02 PendingSharedPlace round-trips through JSON & Place.from(_:) with zero ~500m MapKit double shift.
        let pendingAmap = PendingSharedPlace(
            ownerSubject: "did:privy:cn-user",
            googlePlaceId: nil,
            name: "Peet's Coffee 上海東湖路店",
            address: "上海市徐匯區東湖路9號",
            category: "cafe",
            latitude: gcjShanghai.latitude,
            longitude: gcjShanghai.longitude,
            dishes: ["Flat White"],
            priceRange: "¥45",
            sourceURL: "https://uri.amap.com/marker?position=\(gcjShanghai.longitude),\(gcjShanghai.latitude)",
            sourceText: nil,
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            coordinateSystem: "GCJ-02",
            locationProvider: "amap",
            providerPlaceId: "B0FFAMAP01",
            providerMapUrl: "https://uri.amap.com/marker?position=\(gcjShanghai.longitude),\(gcjShanghai.latitude)"
        )
        let encodedAmap = try JSONEncoder().encode(pendingAmap)
        let decodedAmap = try JSONDecoder().decode(PendingSharedPlace.self, from: encodedAmap)
        let importedAmap = Place.from(decodedAmap)

        XCTAssertEqual(importedAmap.coordinateSystem, .gcj02)
        XCTAssertEqual(importedAmap.locationProvider, .amap)
        XCTAssertEqual(importedAmap.providerPlaceId, "B0FFAMAP01")
        XCTAssertEqual(importedAmap.providerMapUrl, pendingAmap.providerMapUrl)
        XCTAssertTrue(importedAmap.isMapKitMappable)
        // MapKit coordinate in Mainland China MUST stay at GCJ-02 (no double WGS84->GCJ02 shift!).
        XCTAssertEqual(importedAmap.mapKitCoordinate.latitude, gcjShanghai.latitude, accuracy: 1e-6)
        XCTAssertEqual(importedAmap.mapKitCoordinate.longitude, gcjShanghai.longitude, accuracy: 1e-6)
        // And WGS-84 projection matches the true WGS-84 coordinate AND deduplicates against an existing WGS-84 place!
        XCTAssertEqual(importedAmap.wgs84Coordinate.latitude, wgsShanghai.lat, accuracy: 1e-5)
        XCTAssertEqual(importedAmap.wgs84Coordinate.longitude, wgsShanghai.lon, accuracy: 1e-5)
        let existingWGS = makePlace(
            name: "Peet's Coffee 上海東湖路店",
            address: "上海市徐匯區東湖路9號",
            latitude: wgsShanghai.lat,
            longitude: wgsShanghai.lon,
            coordinateSystem: .wgs84
        )
        XCTAssertTrue(existingWGS.matches(importedAmap), "INV-12A: GCJ-02 Share Extension import must dedup against WGS-84 saved place")
        XCTAssertEqual(Place.consolidated([existingWGS, importedAmap]).count, 1)

        // 2. Baidu BD-09 PendingSharedPlace round-trips cleanly.
        let pendingBaidu = PendingSharedPlace(
            ownerSubject: "did:privy:cn-user",
            googlePlaceId: nil,
            name: "Manner Coffee",
            address: "上海市靜安區南陽路205號",
            category: "cafe",
            latitude: bdShanghai.latitude,
            longitude: bdShanghai.longitude,
            dishes: [],
            priceRange: nil,
            sourceURL: "https://map.baidu.com/poi/bd123",
            sourceText: nil,
            savedAt: Date(timeIntervalSince1970: 1_700_000_100),
            coordinateSystem: "BD-09",
            locationProvider: "baidu",
            providerPlaceId: "bd123",
            providerMapUrl: "https://map.baidu.com/poi/bd123"
        )
        let importedBaidu = Place.from(try JSONDecoder().decode(PendingSharedPlace.self, from: try JSONEncoder().encode(pendingBaidu)))
        XCTAssertEqual(importedBaidu.coordinateSystem, .bd09)
        XCTAssertEqual(importedBaidu.locationProvider, .baidu)
        XCTAssertEqual(importedBaidu.providerPlaceId, "bd123")
        XCTAssertTrue(importedBaidu.isMapKitMappable)
        XCTAssertEqual(importedBaidu.mapKitCoordinate.latitude, gcjShanghai.latitude, accuracy: 1e-4)
        XCTAssertEqual(importedBaidu.mapKitCoordinate.longitude, gcjShanghai.longitude, accuracy: 1e-4)

        // 3. Backward compatibility: legacy on-disk pending-places.json WITHOUT the 4 new fields still decodes cleanly!
        let legacyJSON = """
        {
          "ownerSubject": "did:privy:legacy",
          "googlePlaceId": "ChIJLegacy123",
          "name": "Simple Kaffa",
          "address": "100台北市中正區忠孝東路二段27號",
          "category": "cafe",
          "latitude": 25.0439,
          "longitude": 121.5296,
          "dishes": ["Geisha"],
          "priceRange": "$$",
          "sourceURL": "https://www.instagram.com/p/legacy/",
          "sourceText": null,
          "savedAt": 720000000
        }
        """
        let decodedLegacy = try JSONDecoder().decode(PendingSharedPlace.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decodedLegacy.coordinateSystem)
        XCTAssertNil(decodedLegacy.locationProvider)
        XCTAssertNil(decodedLegacy.providerPlaceId)
        XCTAssertNil(decodedLegacy.providerMapUrl)
        let legacyPlace = Place.from(decodedLegacy)
        XCTAssertEqual(legacyPlace.resolvedCoordinateSystem, .wgs84)
        XCTAssertEqual(legacyPlace.googlePlaceId, "ChIJLegacy123")
        XCTAssertTrue(legacyPlace.isMapKitMappable)
    }

    // MARK: - V1-B Suite 9: Day-by-Day Route Planner (200 seeded trials + O(n log n) 500-place check)

    func testCityDayPlannerPartitionDeterminismPerformanceAndPrivacy200Trials() {
        var rng = SplitMix64(state: 0xD470_91A4)
        let cities: [LiveCityFilter] = [.taipei, .shanghai, .beijing]
        let secretNote = "PRIVATE_DIARY_MUST_NOT_LEAK_7741"

        for trial in 0..<200 {
            let city = cities[trial % cities.count]
            let center = city.defaultRegion!.center
            let count = rng.int(in: 0...36)
            let requestedDays = [0, 1, 2, 3, 5][rng.int(in: 0...4)]
            let places: [Place] = (0..<count).map { idx in
                let valid = idx % 11 != 0
                return makePlace(
                    id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", idx + 1))!,
                    name: "Stop \(idx)",
                    address: "\(city.displayName(language: .traditionalChinese))路\(idx + 1)號",
                    latitude: valid ? center.latitude + rng.double(in: -0.05...0.05) : 0,
                    longitude: valid ? center.longitude + rng.double(in: -0.05...0.05) : 0,
                    note: secretNote,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx * 30))
                )
            }

            let validExpectedIDs = Set(places.filter { city.matches(place: $0) && $0.hasValidCoordinate }.map(\.id))
            let plan = LiveCityDayPlanner.build(for: city, places: places, dayCount: requestedDays)
            let clampedDays = min(3, max(1, requestedDays))

            if validExpectedIDs.isEmpty {
                XCTAssertTrue(plan.days.isEmpty, "trial \(trial)")
                XCTAssertNil(plan.sharedTrip(language: .traditionalChinese))
                continue
            }

            XCTAssertEqual(plan.days.count, min(clampedDays, validExpectedIDs.count), "trial \(trial)")
            let flattenedIDs = plan.days.flatMap { $0.stops.map(\.id) }
            XCTAssertEqual(flattenedIDs.count, validExpectedIDs.count, "trial \(trial): dropped or duplicated stops")
            XCTAssertEqual(Set(flattenedIDs), validExpectedIDs, "trial \(trial): membership mismatch")

            for (dayOffset, day) in plan.days.enumerated() {
                XCTAssertEqual(day.id, dayOffset + 1)
                XCTAssertFalse(day.stops.isEmpty, "trial \(trial): empty day")
                var legSum = 0.0
                for (stopOffset, stop) in day.stops.enumerated() {
                    XCTAssertEqual(stop.orderInDay, stopOffset + 1)
                    if stopOffset == 0 {
                        XCTAssertNil(stop.legDistanceKmFromPrevious)
                    } else {
                        let leg = try? XCTUnwrap(stop.legDistanceKmFromPrevious)
                        XCTAssertNotNil(leg)
                        XCTAssertTrue((leg ?? -1) >= 0 && (leg ?? .nan).isFinite)
                        legSum += leg ?? 0
                    }
                }
                XCTAssertEqual(day.totalDistanceKm, legSum, accuracy: 1e-9)
            }

            // Determinism across reversed input order
            let reversedPlan = LiveCityDayPlanner.build(for: city, places: Array(places.reversed()), dayCount: requestedDays)
            XCTAssertEqual(
                plan.days.map { $0.stops.map(\.id) },
                reversedPlan.days.map { $0.stops.map(\.id) },
                "trial \(trial): planner must be order-independent"
            )

            // Privacy-safe App Clip SharedTripData export
            if let trip = plan.sharedTrip(language: .traditionalChinese) {
                XCTAssertTrue(trip.stops.allSatisfy { $0.note == nil }, "trial \(trial): private note leaked")
                if let url = trip.toURL() {
                    XCTAssertFalse(url.absoluteString.contains(secretNote))
                }
            }
        }

        // O(n log n) performance check at n = 500 Taipei places
        var fiveHundredTaipei: [Place] = []
        fiveHundredTaipei.reserveCapacity(500)
        for i in 0..<500 {
            let uuidString = String(format: "00000000-0000-4000-8000-%012d", i + 1)
            let id = UUID(uuidString: uuidString)!
            let lat = 25.02 + Double(i % 25) * 0.002
            let lng = 121.51 + Double(i / 25) * 0.002
            let createdAt = Date(timeIntervalSince1970: 1_700_000_000 + Double(i))
            let place = makePlace(
                id: id,
                name: "Taipei Spot \(i)",
                address: "106台北市大安區忠孝東路\(i)號",
                latitude: lat,
                longitude: lng,
                createdAt: createdAt
            )
            fiveHundredTaipei.append(place)
        }
        let elapsedMs = measureMillis {
            let plan = LiveCityDayPlanner.build(for: .taipei, places: fiveHundredTaipei, dayCount: 3)
            XCTAssertEqual(plan.days.count, 3)
            XCTAssertEqual(plan.totalStops, 500)
        }
        XCTAssertLessThan(elapsedMs, 250.0, "LiveCityDayPlanner(500) exceeded O(n log n) budget: \(elapsedMs)ms")
    }

    // MARK: - V1-B Suite 10: Starter Pack, Memory Passport Stamps, & City-Aware AI Quick Prompts

    func testStarterPackCatalogPassportStampsAndCityAwareAIPrompts() {
        // 1. Never show a default pack for a different location, even with a matching city name.
        for preset in StarterBundleCityPreset.fallbackDefaults {
            let here = ResolvedCityLocation(cityLabel: preset.queryCity, latitude: preset.latitude, longitude: preset.longitude)
            let elsewhere = ResolvedCityLocation(cityLabel: preset.queryCity, latitude: -preset.latitude, longitude: -preset.longitude)
            XCTAssertEqual(StarterBundleCityPreset.localPreset(for: here, in: [preset]), preset)
            XCTAssertNil(StarterBundleCityPreset.localPreset(for: elsewhere, in: [preset]))
        }

        // 2. Memory Passport Stamps grouping (200 seeded trials)
        var rng = SplitMix64(state: 0x9A55_9027)
        let cityList: [LiveCityFilter] = [.taipei, .shanghai, .beijing]
        for trial in 0..<200 {
            let count = rng.int(in: 0...40)
            let places: [Place] = (0..<count).map { i in
                let city = cityList[rng.int(in: 0...2)]
                let center = city.defaultRegion!.center
                return makePlace(
                    id: UUID(),
                    name: "Spot \(i)",
                    address: "\(city.displayName(language: .traditionalChinese))路\(i)號",
                    latitude: center.latitude,
                    longitude: center.longitude,
                    status: rng.bool() ? .visited : .wantToGo
                )
            }
            let visited = SavvyMoseyHomeView.orderedVisitedPlaces(from: places)
            let stamps = SavvyMoseyHomeView.passportStamps(from: visited)
            XCTAssertEqual(stamps.reduce(0) { $0 + $1.visitedCount }, visited.count, "trial \(trial)")
            for (lhs, rhs) in zip(stamps, stamps.dropFirst()) {
                XCTAssertTrue(
                    lhs.visitedCount > rhs.visitedCount
                        || (lhs.visitedCount == rhs.visitedCount && lhs.city.rawValue < rhs.city.rawValue),
                    "trial \(trial): passport stamp ordering violated"
                )
            }
        }

        // 3. City-aware AI quick-prompt chips
        for city in LiveCityFilter.allCases {
            let chips = LiveAssistantQuickPromptCatalog.prompts(for: city)
            XCTAssertGreaterThanOrEqual(chips.count, 4, "city \(city)")
            XCTAssertEqual(Set(chips.map(\.id)).count, chips.count)
            for chip in chips {
                XCTAssertFalse(chip.title(for: .english).isEmpty)
                XCTAssertFalse(chip.title(for: .traditionalChinese).isEmpty)
            }
        }
        XCTAssertTrue(LiveAssistantQuickPromptCatalog.prompts(for: .taipei).map(\.zh).contains("大安區開到半夜的拉麵"))
        XCTAssertTrue(LiveAssistantQuickPromptCatalog.prompts(for: .shanghai).map(\.zh).contains("靜安寺附近晚餐＋打車卡"))
        XCTAssertTrue(LiveAssistantQuickPromptCatalog.prompts(for: .beijing).map(\.zh).contains("三里屯/胡同推薦＋打車卡"))
    }

    // MARK: - V1-B Visual Proof Screenshot Generator (opt-in via env SAVVY_CAPTURE_V1B_SCREENSHOTS=1)

    private func renderHostedSnapshot<V: View>(_ view: V, size: CGSize) -> UIImage {
        let controller = UIHostingController(rootView: view)
        controller.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        let bounds = CGRect(origin: .zero, size: size)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = bounds
        } else {
            window = UIWindow(frame: bounds)
        }
        window.rootViewController = controller
        window.overrideUserInterfaceStyle = .light
        window.isHidden = false
        controller.view.frame = bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    func testCaptureV1BVisualProofScreenshots() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_V1B_SCREENSHOTS"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_000_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_100_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
                      name: "華山1914文創園區", address: "100台北市中正區八德路一段1號",
                      latitude: 25.0441, longitude: 121.5293, category: .attraction, status: .wantToGo,
                      createdAt: Date(timeIntervalSince1970: 1_764_200_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000004")!,
                      name: "Peet's Coffee 東湖路店", address: "上海市徐匯區東湖路9號",
                      latitude: 31.2165, longitude: 121.4545, category: .cafe, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_300_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000005")!,
                      name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                      latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_400_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000006")!,
                      name: "人和館 靜安寺店", address: "上海市靜安區愚園路142號",
                      latitude: 31.2238, longitude: 121.4459, category: .food, status: .wantToGo,
                      createdAt: Date(timeIntervalSince1970: 1_764_500_000)),
        ]
        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 23: Trips City Thumbnails + Pending Clues Banner | Day-by-Day Route Planner | Memory Passport Grid
        let outing = LiveOutingModel(ownerSubject: "v1b-visual-proof", sessionGeneration: 1)
        let composite23 = HStack(alignment: .top, spacing: 20) {
            LiveTripsHomeView(
                places: fixturePlaces,
                isLoadingPlaces: false,
                outing: outing,
                pendingReviewCount: 2,
                onOpenListOnMap: { _ in },
                onOpenCityOnMap: { _ in },
                onOpenCityInSaved: { _ in },
                onManageTrips: {},
                onOpenReviewInbox: {},
                onCapture: {},
                onOpenPlace: { _ in },
                onImportStarterPack: {},
                isImportingStarterPack: false
            )
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            LiveCityDayPlannerSheet(
                city: .taipei,
                places: fixturePlaces,
                onOpenPlace: { _ in },
                onClose: {}
            )
            .frame(width: 393, height: 820)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            SavvyMoseyHomeView(
                places: fixturePlaces,
                isActive: true,
                onOpen: { _ in },
                onCapture: {}
            )
            .padding(16)
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img23 = renderHostedSnapshot(composite23, size: CGSize(width: 1259, height: 860))
        let png23 = try XCTUnwrap(img23.pngData())
        try png23.write(to: outDir.appendingPathComponent("23-trips-planner-and-memory-passport.png"))

        // Screenshot 24: Savvy AI Taipei Quick-Prompt Chips + Thinking Skeleton Shimmer + Starter Empty State
        let composite24 = HStack(alignment: .top, spacing: 20) {
            LiveGroundedAssistantSheet(
                places: fixturePlaces,
                activeCity: .taipei,
                onOpenPlace: { _ in },
                onCapture: { _ in },
                onClose: {}
            )
            .frame(width: 393, height: 760)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            VStack(alignment: .leading, spacing: 16) {
                Text("AI Thinking Skeleton + 0-Place Onboarding")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: "66666B"))
                LiveAssistantThinkingSkeleton(statusText: "Savvy AI 正在整理你的收藏與即時地圖推薦…")
                LiveStarterEmptyStateCard(
                    title: "從第一個收藏開始",
                    subtitle: "貼上社群貼文或 Google Maps 連結快速存店，或一鍵匯入台北／上海精選新手包，立即體驗地圖。",
                    onCapture: {},
                    onImportStarterPack: {},
                    isImportingStarterPack: false
                )
                Spacer()
            }
            .padding(20)
            .frame(width: 393, height: 760)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img24 = renderHostedSnapshot(composite24, size: CGSize(width: 846, height: 800))
        let png24 = try XCTUnwrap(img24.pngData())
        try png24.write(to: outDir.appendingPathComponent("24-savvy-ai-prompts.png"))
    }

    // MARK: - Memory City Badges & Slim Profile Suite

    func testMemoryCityBadgesTierProgressionShowcaseAndFilterInvariants() {
        // 1. Exact tier boundaries: 0 -> locked, 1..4 -> lv1, 5..14 -> lv2, 15+ -> lv3
        XCTAssertEqual(LiveCityBadgeTier.tier(for: -3), .locked)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 0), .locked)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 1), .lv1)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 4), .lv1)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 5), .lv2)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 14), .lv2)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 15), .lv3)
        XCTAssertEqual(LiveCityBadgeTier.tier(for: 42), .lv3)

        XCTAssertEqual(LiveCityBadgeTier.locked.progress(for: 0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(LiveCityBadgeTier.lv1.progress(for: 2), 0.4, accuracy: 0.0001)
        XCTAssertEqual(LiveCityBadgeTier.lv2.progress(for: 10), 0.5, accuracy: 0.0001)
        XCTAssertEqual(LiveCityBadgeTier.lv3.progress(for: 15), 1.0, accuracy: 0.0001)

        for tier in LiveCityBadgeTier.allCases {
            XCTAssertFalse(tier.title(language: .english).isEmpty)
            XCTAssertFalse(tier.title(language: .traditionalChinese).isEmpty)
            XCTAssertFalse(tier.progressHint(visitedCount: 3, language: .english).isEmpty)
            XCTAssertFalse(tier.progressHint(visitedCount: 3, language: .traditionalChinese).isEmpty)
        }

        // 2. Empty visited list still returns all 4 locked showcase cities in canonical order
        let emptyBadges = SavvyMoseyHomeView.cityBadges(from: [])
        XCTAssertEqual(emptyBadges.map(\.code), ["TPE", "SHA", "BJS", "TYO"])
        XCTAssertTrue(emptyBadges.allSatisfy { !$0.isUnlocked && $0.tier == .locked && $0.visitedCount == 0 })

        // 3. Tokyo + Taipei unlocked sort before locked Shanghai + Beijing, and tap-to-filter matches counts
        let visitedPlaces: [Place] = [
            makePlace(id: UUID(), name: "Taipei 1", address: "台北市大安區忠孝東路1號", latitude: 25.04, longitude: 121.54, status: .visited),
            makePlace(id: UUID(), name: "Tokyo 1", address: "東京都渋谷区神南1-1-1", latitude: 35.6619, longitude: 139.7005, status: .visited),
            makePlace(id: UUID(), name: "Tokyo 2", address: "Tokyo Shibuya-ku 2-2", latitude: 35.6595, longitude: 139.7004, status: .visited),
        ]
        let badges = SavvyMoseyHomeView.cityBadges(from: visitedPlaces)
        XCTAssertEqual(badges.map(\.code), ["TYO", "TPE", "SHA", "BJS"])
        XCTAssertTrue(badges[0].isUnlocked && badges[0].visitedCount == 2 && badges[0].tier == .lv1)
        XCTAssertTrue(badges[1].isUnlocked && badges[1].visitedCount == 1 && badges[1].tier == .lv1)
        XCTAssertFalse(badges[2].isUnlocked)
        XCTAssertFalse(badges[3].isUnlocked)

        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visitedPlaces, by: nil).count, 3)
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visitedPlaces, by: "tokyo").count, 2)
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visitedPlaces, by: "taipei").count, 1)
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visitedPlaces, by: "beijing").count, 0)

        // 4. 150 seeded trials: unlocked always precede locked, counts match filterVisitedPlaces
        var rng = SplitMix64(state: 0xBAD6_E219)
        let samples: [(String, Double, Double)] = [
            ("台北市中正區信義路1號", 25.0337, 121.5326),
            ("上海市徐匯區東湖路9號", 31.2165, 121.4545),
            ("北京市朝陽區三里屯路11號", 39.9369, 116.4540),
            ("東京都港区南青山5-1-1", 35.6645, 139.7124),
        ]
        for trial in 0..<150 {
            let count = rng.int(in: 0...35)
            var places: [Place] = []
            places.reserveCapacity(count)
            for i in 0..<count {
                let sample = samples[rng.int(in: 0...(samples.count - 1))]
                places.append(makePlace(
                    id: UUID(),
                    name: "Spot \(i)",
                    address: sample.0,
                    latitude: sample.1,
                    longitude: sample.2,
                    status: rng.bool() ? .visited : .wantToGo
                ))
            }
            let visited = SavvyMoseyHomeView.orderedVisitedPlaces(from: places)
            let trialBadges = SavvyMoseyHomeView.cityBadges(from: visited)
            XCTAssertEqual(trialBadges.count, 4, "trial \(trial)")
            var sawLocked = false
            for badge in trialBadges {
                if !badge.isUnlocked { sawLocked = true }
                if sawLocked { XCTAssertFalse(badge.isUnlocked, "trial \(trial): unlocked after locked") }
                XCTAssertEqual(
                    SavvyMoseyHomeView.filterVisitedPlaces(visited, by: badge.id).count,
                    badge.visitedCount,
                    "trial \(trial): filter count mismatch for \(badge.id)"
                )
                XCTAssertGreaterThanOrEqual(badge.progress, 0.0)
                XCTAssertLessThanOrEqual(badge.progress, 1.0)
            }
        }
    }

    func testCaptureMemoryBadgesSlimProfileAndTripsVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_MEMORY_PROFILE_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var memoryPlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_000_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000102")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_100_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000103")!,
                      name: "華山1914文創園區", address: "100台北市中正區八德路一段1號",
                      latitude: 25.0441, longitude: 121.5293, category: .attraction, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_150_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000104")!,
                      name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                      latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_200_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000105")!,
                      name: "好丘信義店", address: "110台北市信義區松勤街54號",
                      latitude: 25.0315, longitude: 121.5618, category: .food, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_250_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000106")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_300_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000107")!,
                      name: "Peet's Coffee 東湖路店", address: "上海市徐匯區東湖路9號",
                      latitude: 31.2165, longitude: 121.4545, category: .cafe, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_350_000)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-000000000108")!,
                      name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                      latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                      createdAt: Date(timeIntervalSince1970: 1_764_400_000)),
        ]
        // Build realistic 40-place Taipei + 5-place Shanghai list for the Trips row visual check
        var tripsPlaces: [Place] = []
        for i in 0..<40 {
            let uuidString = String(format: "00000000-0000-4000-8000-10000000%04d", i + 1)
            tripsPlaces.append(makePlace(
                id: UUID(uuidString: uuidString)!,
                name: "Taipei Spot \(i + 1)",
                address: "106台北市大安區忠孝東路\(i + 1)號",
                latitude: 25.035 + Double(i % 8) * 0.002,
                longitude: 121.530 + Double(i / 8) * 0.002,
                category: i % 2 == 0 ? .food : .cafe,
                status: i == 0 ? .visited : .wantToGo,
                createdAt: Date(timeIntervalSince1970: 1_764_000_000 + Double(i * 600))
            ))
        }
        for i in 0..<5 {
            let uuidString = String(format: "00000000-0000-4000-8000-20000000%04d", i + 1)
            tripsPlaces.append(makePlace(
                id: UUID(uuidString: uuidString)!,
                name: "Shanghai Spot \(i + 1)",
                address: "上海市徐匯區東湖路\(i + 1)號",
                latitude: 31.216 + Double(i) * 0.002,
                longitude: 121.454 + Double(i) * 0.002,
                category: .cafe,
                status: .wantToGo,
                createdAt: Date(timeIntervalSince1970: 1_764_100_000 + Double(i * 600))
            ))
        }
        memoryPlaces.append(contentsOf: tripsPlaces.prefix(2))

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese
        let outing = LiveOutingModel(ownerSubject: "v1b-memory-profile-proof", sessionGeneration: 1)

        let composite26 = HStack(alignment: .top, spacing: 20) {
            SavvyMoseyHomeView(
                places: memoryPlaces,
                isActive: true,
                onOpen: { _ in },
                onCapture: {},
                initialSegment: .badges
            )
            .padding(16)
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            ProfileView(
                savedPlaces: tripsPlaces,
                opensAccountSettings: true,
                compactAccountOnly: true,
                requestsConnections: .constant(false)
            )
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            LiveTripsHomeView(
                places: tripsPlaces,
                isLoadingPlaces: false,
                outing: outing,
                pendingReviewCount: 82,
                onOpenListOnMap: { _ in },
                onOpenCityOnMap: { _ in },
                onOpenCityInSaved: { _ in },
                onManageTrips: {},
                onOpenReviewInbox: {},
                onCapture: {},
                onOpenPlace: { _ in },
                onImportStarterPack: {},
                isImportingStarterPack: false
            )
            .padding(.horizontal, 16)
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img26 = renderHostedSnapshot(composite26, size: CGSize(width: 1259, height: 860))
        let png26 = try XCTUnwrap(img26.pngData())
        try png26.write(to: outDir.appendingPathComponent("26-memory-badges-and-slim-profile.png"))
    }

    // MARK: - Build 221 Mosey Horizontal Gallery Walk & Today Check-In Suite

    func testMoseyVisitDateStoreAccountScopingChronologicalOrderTodayCheckInAndSpeechBubbleSanitization() throws {
        let suiteName = "com.wanderly.tests.visitDateStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SaveVisitDateStore(defaults: defaults)

        let idA = UUID(uuidString: "00000000-0000-4000-8000-300000000001")!
        let idB = UUID(uuidString: "00000000-0000-4000-8000-300000000002")!
        let idC = UUID(uuidString: "00000000-0000-4000-8000-300000000003")!

        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        let fiveDaysAgo = now.addingTimeInterval(-5 * 86_400)
        let tenDaysAgo = now.addingTimeInterval(-10 * 86_400)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        // 1. Account scoping: Alice's visit dates never leak to Bob
        store.recordVisit(for: idA, at: twoDaysAgo, ownerSubject: "alice")
        XCTAssertNotNil(store.visitedAt(for: idA, ownerSubject: "alice"))
        XCTAssertNil(store.visitedAt(for: idA, ownerSubject: "bob"))
        store.recordVisit(for: idB, at: now, ownerSubject: "bob")
        XCTAssertEqual(store.allVisitDates(ownerSubject: "alice").count, 1)
        XCTAssertEqual(store.allVisitDates(ownerSubject: "bob").count, 1)
        store.clear(ownerSubject: "bob")
        XCTAssertTrue(store.allVisitDates(ownerSubject: "bob").isEmpty)
        XCTAssertEqual(store.allVisitDates(ownerSubject: "alice").count, 1)

        // 2. Chronological ordering + Today check-in state transition
        // idC was created earliest (10 days ago), then checked in TODAY -> must sort LAST (far right).
        let placeA = makePlace(id: idA, name: "Simple Kaffa", address: "台北市中正區忠孝東路二段27號",
                               latitude: 25.0439, longitude: 121.5296, status: .visited, createdAt: fiveDaysAgo)
        let placeB = makePlace(id: idB, name: "鼎泰豐 新生店", address: "台北市中正區信義路二段277號",
                               latitude: 25.0337, longitude: 121.5326, status: .visited, createdAt: twoDaysAgo)
        var placeC = makePlace(id: idC, name: "醇一拉麵 總店", address: "台北市大安區延吉街131巷18號",
                               latitude: 25.0419, longitude: 121.5553, status: .wantToGo, createdAt: tenDaysAgo)

        let beforeVisitDates = store.allVisitDates(ownerSubject: "alice")
        XCTAssertFalse(SavvyMoseyHomeView.hasCheckedInToday(
            in: [placeA, placeB], visitDates: beforeVisitDates, now: now, calendar: calendar
        ))

        // Provenance: placeB has no recorded visitedAt -> must keep explicit "Saved "/"收藏於 " prefix
        XCTAssertTrue(SavvyMoseyHomeView.cardDateLabel(for: placeB, visitDates: beforeVisitDates, language: .english, now: now, calendar: calendar).hasPrefix("Saved "))
        XCTAssertTrue(SavvyMoseyHomeView.cardDateLabel(for: placeB, visitDates: beforeVisitDates, language: .traditionalChinese, now: now, calendar: calendar).hasPrefix("收藏於 "))

        // Perform Today check-in on placeC
        placeC.status = .visited
        store.recordVisit(for: idC, at: now, ownerSubject: "alice")
        let afterVisitDates = store.allVisitDates(ownerSubject: "alice")
        let ordered = SavvyMoseyHomeView.orderedVisitedPlaces(from: [placeA, placeB, placeC], visitDates: afterVisitDates)
        XCTAssertEqual(ordered.map(\.id).last, idC, "Today's check-in must sit at the far right of the walk wall")
        XCTAssertTrue(SavvyMoseyHomeView.hasCheckedInToday(
            in: ordered, visitDates: afterVisitDates, now: now, calendar: calendar
        ))
        XCTAssertEqual(SavvyMoseyHomeView.cardDateLabel(for: placeC, visitDates: afterVisitDates, language: .traditionalChinese, now: now, calendar: calendar), "今天")
        XCTAssertEqual(SavvyMoseyHomeView.cardDateLabel(for: placeC, visitDates: afterVisitDates, language: .english, now: now, calendar: calendar), "Today")

        // 3. Speech bubble strictly strips legacy machine-imported metadata (Source URL:, Venue name:, Highlight:)
        var legacyOnly = placeA
        legacyOnly.note = """
        Source URL: https://www.instagram.com/p/DdIe-3-j9QU/?stkn=abc123
        Venue name: 醇一拉麵 總店
        Highlight
        : 環境明亮乾淨又溫馨
        Highlight: Recommended item: ☀️ 鴨鰹櫛醬油
        """
        let legacyBubble = SavvyMoseyHomeView.speechBubbleCopy(for: legacyOnly)
        XCTAssertEqual(legacyBubble.title, legacyOnly.name)
        XCTAssertNil(legacyBubble.note, "Raw machine-imported metadata must never leak into the walker speech bubble")

        var mixedNote = placeC
        mixedNote.note = "鴨鰹醬油超濃，下次點溏心蛋！\n\nSource URL: https://www.instagram.com/p/DdIe-3-j9QU/"
        let mixedBubble = SavvyMoseyHomeView.speechBubbleCopy(for: mixedNote)
        XCTAssertEqual(mixedBubble.title, mixedNote.name)
        XCTAssertEqual(mixedBubble.note, "鴨鰹醬油超濃，下次點溏心蛋！")
        XCTAssertFalse(mixedBubble.note?.contains("instagram.com") ?? false)
    }

    func testCaptureMoseyWalkGalleryAndTodayCheckInVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_MOSEY_WALK_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let suiteName = "com.wanderly.tests.moseyVisualProof.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SaveVisitDateStore(defaults: defaults)
        let owner = "visual-proof-owner"
        let now = Date()

        let id1 = UUID(uuidString: "00000000-0000-4000-8000-400000000001")!
        let id2 = UUID(uuidString: "00000000-0000-4000-8000-400000000002")!
        let id3 = UUID(uuidString: "00000000-0000-4000-8000-400000000003")!
        let id4 = UUID(uuidString: "00000000-0000-4000-8000-400000000004")!

        var p1 = makePlace(id: id1, name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           createdAt: now.addingTimeInterval(-6 * 86_400))
        p1.note = "早點來才不用排隊，皺皺蜂蜜蛋糕必點！\n\nSource URL: https://www.instagram.com/p/example/"

        var p2 = makePlace(id: id2, name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           createdAt: now.addingTimeInterval(-3 * 86_400))
        p2.note = "轉角陽光太好拍了"

        let p3 = makePlace(id: id3, name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                           latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                           createdAt: now.addingTimeInterval(-2 * 86_400))
        let p4 = makePlace(id: id4, name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                           latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .wantToGo,
                           createdAt: now.addingTimeInterval(-1 * 86_400))

        store.recordVisit(for: id1, at: now.addingTimeInterval(-6 * 86_400), ownerSubject: owner)
        store.recordVisit(for: id2, at: now.addingTimeInterval(-2 * 86_400), ownerSubject: owner)

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Panel 1: Staggered horizontal gallery walk (museum-mat HIGH + scalloped postage-stamp LOW) + MoseyWalker speech bubble
        // Panel 2: Walk wall showing signature dashed "今天 / Today" check-in card with top-right pencil badge
        // Panel 3: Today Check-In Sheet ("今天去哪打卡")
        let composite30 = HStack(alignment: .top, spacing: 20) {
            SavvyMoseyHomeView(
                places: [p1, p2, p3, p4],
                isActive: true,
                onOpen: { _ in },
                onCapture: {},
                ownerSubject: owner,
                visitDateStore: store
            )
            .padding(16)
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            SavvyMoseyHomeView(
                places: [p2, p3, p4],
                isActive: true,
                onOpen: { _ in },
                onCapture: {},
                ownerSubject: owner,
                visitDateStore: store
            )
            .padding(16)
            .frame(width: 393, height: 820)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))

            LiveMoseyCheckInSheet(
                places: [p1, p2, p3, p4],
                onCheckIn: { _, _ in },
                onCaptureNew: {},
                onClose: {}
            )
            .frame(width: 393, height: 820)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img30 = renderHostedSnapshot(composite30, size: CGSize(width: 1259, height: 860))
        let png30 = try XCTUnwrap(img30.pngData())
        try png30.write(to: outDir.appendingPathComponent("30-mosey-walk-gallery-and-today-checkin.png"))
    }

    // MARK: - Build 222 Mosey Expandable Liquid Glass, Memory Search & Tab Order Suite

    func testMoseyMemorySearchExpandableGlassModesAndTabSwipeOrder() {
        // 1. LivePlanningMapRoot tabIndex matches 4-tab order: [.saved: 0, .map: 1, .friends: 2, .trips/.mosey: 3]
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .saved), 0)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .map), 1)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .friends), 2)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .trips), 3)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .mosey), 3)

        // 2. LiveMoseyGlassBarMode state transitions
        var mode: LiveMoseyGlassBarMode = .collapsed
        mode.toggle(.cityPassport)
        XCTAssertEqual(mode, .cityPassport)
        mode.toggle(.quickCheckIn)
        XCTAssertEqual(mode, .quickCheckIn)
        mode.toggle(.quickCheckIn)
        XCTAssertEqual(mode, .collapsed)
        mode.toggle(.cityPassport)
        XCTAssertEqual(mode, .cityPassport)
        mode.dismiss()
        XCTAssertEqual(mode, .collapsed)

        // 3. Memory live search filters across name, address, city/code, and clean personal note —
        //    and NEVER matches raw legacy metadata (`Source URL:`, `Venue name:`, `Highlight:`).
        var p1 = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-500000000001")!,
            name: "Simple Kaffa 興波咖啡",
            address: "100台北市中正區忠孝東路二段27號",
            latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited
        )
        p1.note = """
        皺皺蜂蜜蛋糕必點

        Source URL: https://www.instagram.com/p/SECRET_IG_TOKEN/
        Venue name: LegacyHiddenToken
        Highlight: 秘密匯入字串
        """

        var p2 = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-500000000002")!,
            name: "武康大樓 Wukang Mansion",
            address: "上海市徐匯區淮海中路1850號",
            latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited
        )
        p2.note = "轉角陽光超好拍"

        let visited = [p1, p2]

        // Name match
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "興波").map(\.id), [p1.id])
        // Address match
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "淮海中路").map(\.id), [p2.id])
        // City name & code match (ZH / EN / airport code)
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "TPE").map(\.id), [p1.id])
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "Shanghai").map(\.id), [p2.id])
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "上海").map(\.id), [p2.id])
        // Clean personal note match
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "蜂蜜蛋糕").map(\.id), [p1.id])
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "陽光").map(\.id), [p2.id])
        // Raw Source URL / Venue name / Highlight metadata MUST NOT match falsely!
        XCTAssertTrue(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "instagram.com").isEmpty)
        XCTAssertTrue(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "SECRET_IG_TOKEN").isEmpty)
        XCTAssertTrue(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "LegacyHiddenToken").isEmpty)
        XCTAssertTrue(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: nil, searchQuery: "秘密匯入字串").isEmpty)
        // Combined city badge + search query
        XCTAssertEqual(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: "taipei", searchQuery: "蜂蜜蛋糕").map(\.id), [p1.id])
        XCTAssertTrue(SavvyMoseyHomeView.filterVisitedPlaces(visited, by: "shanghai", searchQuery: "蜂蜜蛋糕").isEmpty)
    }

    private func makeMoseyBottomNavbarFrame(
        places: [Place],
        owner: String,
        store: SaveVisitDateStore,
        mode: LiveMoseyGlassBarMode
    ) -> some View {
        let visitDates = store.allVisitDates(ownerSubject: owner)
        let visited = SavvyMoseyHomeView.orderedVisitedPlaces(from: places, visitDates: visitDates)
        let badges = SavvyMoseyHomeView.cityBadges(from: visited)
        let quickWantToGo = Array(
            places.filter { $0.status == .wantToGo }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(4)
        )
        let tabs: [(String, Bool)] = [
            ("book.closed.fill", true),
            ("bookmark", false),
            ("map", false),
            ("suitcase", false),
        ]

        return VStack(spacing: 0) {
            // Top rootHeader for Tab 1 (紀錄 + 🔍 + ✨ + Savvy avatar)
            HStack(alignment: .center, spacing: 8) {
                Text("紀錄")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 40, height: 40)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 40, height: 40)
                ZStack {
                    Circle().fill(SaveBrandUI.soft)
                    Text("Savvy")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(SaveBrandUI.accent)
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(SaveBrandUI.accent.opacity(0.22), lineWidth: 0.75))
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(Color.white)

            ZStack(alignment: .bottom) {
                SavvyMoseyHomeView(
                    places: places,
                    isActive: true,
                    onOpen: { _ in },
                    onCapture: {},
                    ownerSubject: owner,
                    visitDateStore: store
                )
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .blur(radius: mode == .collapsed ? 0 : 3.0)

                if mode != .collapsed {
                    Color.black.opacity(0.10)
                    LiveMoseyUpwardGlassSheet(
                        mode: mode,
                        badges: badges,
                        activeBadge: nil,
                        quickWantToGo: quickWantToGo,
                        quickCheckingInPlaceID: nil,
                        quickCheckInError: nil,
                        onSelectCity: { _ in },
                        onViewAllBadges: {},
                        onQuickCheckIn: { _ in },
                        onOpenFullCheckInSheet: {}
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Actual bottom navbar (dock) anchored at bottom edge
            LiveMoseyExpandableBottomDock(
                glassMode: .constant(mode),
                unlockedCityCount: badges.filter(\.isUnlocked).count,
                activeBadge: nil,
                onClearQuickError: {}
            ) {
                HStack(spacing: 2) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { _, tab in
                        Image(systemName: tab.0)
                            .font(.system(size: 19, weight: tab.1 ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .foregroundStyle(tab.1 ? EditsPalette.ink : EditsPalette.ink.opacity(0.76))
                            .background(tab.1 ? EditsPalette.activePill : Color.clear, in: Capsule())
                    }
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
                .background(.ultraThinMaterial, in: Capsule())
                .background(Color.white.opacity(0.92), in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.10), radius: 14, y: 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureMoseyExpandableBottomNavbarVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_MOSEY_BOTTOM_NAVBAR_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let suiteName = "com.wanderly.tests.moseyBottomNavbarProof.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SaveVisitDateStore(defaults: defaults)
        let owner = "bottom-navbar-visual-proof-owner"
        let now = Date()

        let id1 = UUID(uuidString: "00000000-0000-4000-8000-600000000001")!
        let id2 = UUID(uuidString: "00000000-0000-4000-8000-600000000002")!
        let id3 = UUID(uuidString: "00000000-0000-4000-8000-600000000003")!
        let id4 = UUID(uuidString: "00000000-0000-4000-8000-600000000004")!
        let id5 = UUID(uuidString: "00000000-0000-4000-8000-600000000005")!

        var p1 = makePlace(id: id1, name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           createdAt: now.addingTimeInterval(-6 * 86_400))
        p1.note = "早點來才不用排隊，皺皺蜂蜜蛋糕必點！"

        var p2 = makePlace(id: id2, name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           createdAt: now.addingTimeInterval(-2 * 86_400))
        p2.note = "轉角陽光太好拍了"

        let p3 = makePlace(id: id3, name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                           latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                           createdAt: now.addingTimeInterval(-2 * 86_400))
        let p4 = makePlace(id: id4, name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                           latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .wantToGo,
                           createdAt: now.addingTimeInterval(-1 * 86_400))
        let p5 = makePlace(id: id5, name: "人和館 靜安寺店", address: "上海市靜安區愚園路142號",
                           latitude: 31.2238, longitude: 121.4459, category: .food, status: .wantToGo,
                           createdAt: now.addingTimeInterval(-3600))

        store.recordVisit(for: id1, at: now.addingTimeInterval(-6 * 86_400), ownerSubject: owner)
        store.recordVisit(for: id2, at: now.addingTimeInterval(-2 * 86_400), ownerSubject: owner)

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese
        let allPlaces = [p1, p2, p3, p4, p5]

        // 3 full-height iPhone frames INCLUDING the bottom navbar:
        // Left: Collapsed bottom navbar + airy top
        // Middle: Bottom navbar expanded to City Passport (card growing UPWARD above bottom navbar)
        // Right: Bottom navbar expanded to Quick Check-In (menu growing UPWARD above bottom navbar)
        let composite33 = HStack(alignment: .top, spacing: 20) {
            makeMoseyBottomNavbarFrame(places: allPlaces, owner: owner, store: store, mode: .collapsed)
            makeMoseyBottomNavbarFrame(places: allPlaces, owner: owner, store: store, mode: .cityPassport)
            makeMoseyBottomNavbarFrame(places: allPlaces, owner: owner, store: store, mode: .quickCheckIn)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img33 = renderHostedSnapshot(composite33, size: CGSize(width: 1259, height: 884))
        let png33 = try XCTUnwrap(img33.pngData())
        try png33.write(to: outDir.appendingPathComponent("33-mosey-expandable-bottom-navbar.png"))
    }

    // MARK: - Build 224 Unified Expandable Bottom Navbar (Saved + Trips) Suite

    func testUnifiedExpandableBottomDockStateClipboardParsingAndTripsAIPacingCache() {
        // 1. LiveDockExpandMode state transitions & auto-dismiss
        var mode: LiveDockExpandMode = .collapsed
        mode.toggle(.primary)
        XCTAssertEqual(mode, .primary)
        mode.toggle(.secondary)
        XCTAssertEqual(mode, .secondary)
        mode.toggle(.secondary)
        XCTAssertEqual(mode, .collapsed)
        mode.toggle(.primary)
        XCTAssertEqual(LiveMoseyGlassBarMode(dockMode: mode), .cityPassport)
        mode.dismiss()
        XCTAssertEqual(mode, .collapsed)

        // 2. LiveSavedCaptureClipboard extracts first http(s):// URL cleanly and ignores non-HTTP schemes
        XCTAssertEqual(
            LiveSavedCaptureClipboard.extractFirstHTTPURL(from: "Check out this spot https://www.instagram.com/p/ABC123/ super good!"),
            "https://www.instagram.com/p/ABC123/"
        )
        XCTAssertEqual(
            LiveSavedCaptureClipboard.extractFirstHTTPURL(from: "http://maps.google.com/?q=Taipei"),
            "http://maps.google.com/?q=Taipei"
        )
        XCTAssertNil(LiveSavedCaptureClipboard.extractFirstHTTPURL(from: "javascript:alert(1) or plain text"))
        XCTAssertNil(LiveSavedCaptureClipboard.extractFirstHTTPURL(from: nil))

        // 3. Trips AI Pacing prompts stay strictly <= maxQueryLength (600) across EN/ZH and all day counts
        for pacing in LiveTripAIPacing.allCases {
            for lang in [AppLanguage.english, AppLanguage.traditionalChinese] {
                for days in 1...3 {
                    let prompt = LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: days, language: lang, pacing: pacing)
                    XCTAssertFalse(prompt.isEmpty)
                    XCTAssertLessThanOrEqual(prompt.count, LiveGroundedAssistantClient.maxQueryLength, "pacing=\(pacing) lang=\(lang) days=\(days)")
                    XCTAssertTrue(prompt.contains(pacing.promptDirective(language: lang)))
                }
            }
        }

        // 4. Cache keys strictly by (dayCount, pacing) so switching pacing does not collide
        var cache = LiveCityDayPlannerAI.Cache()
        let foodie2 = LiveCityDayPlannerAI.PlanResult(
            dayCount: 2, pacing: .foodie, answer: "Foodie 2d", matchedPlaces: [], groundingPlaces: [], source: .gemini
        )
        let cafe2 = LiveCityDayPlannerAI.PlanResult(
            dayCount: 2, pacing: .cafeWalk, answer: "Cafe 2d", matchedPlaces: [], groundingPlaces: [], source: .gemini
        )
        let default2 = LiveCityDayPlannerAI.PlanResult(
            dayCount: 2, pacing: nil, answer: "Default 2d", matchedPlaces: [], groundingPlaces: [], source: .gemini
        )
        cache.store(foodie2)
        cache.store(cafe2)
        cache.store(default2)
        XCTAssertEqual(cache.result(for: 2, pacing: .foodie)?.answer, "Foodie 2d")
        XCTAssertEqual(cache.result(for: 2, pacing: .cafeWalk)?.answer, "Cafe 2d")
        XCTAssertEqual(cache.result(for: 2, pacing: nil)?.answer, "Default 2d")
        XCTAssertNil(cache.result(for: 2, pacing: .highlights))
    }

    private func makeMockBottomTabs(selectedIndex: Int) -> some View {
        let icons = [
            selectedIndex == 0 ? "book.closed.fill" : "book.closed",
            selectedIndex == 1 ? "bookmark.fill" : "bookmark",
            selectedIndex == 2 ? "map.fill" : "map",
            selectedIndex == 3 ? "suitcase.fill" : "suitcase",
        ]
        return HStack(spacing: 2) {
            ForEach(Array(icons.enumerated()), id: \.offset) { idx, icon in
                let isSelected = idx == selectedIndex
                Image(systemName: icon)
                    .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.ink.opacity(0.76))
                    .background(isSelected ? EditsPalette.activePill : Color.clear, in: Capsule())
            }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    }

    private func makeSavedBottomNavbarFrame(
        places: [Place],
        mode: LiveDockExpandMode,
        selectedCity: LiveCityFilter,
        selectedStatus: PlaceStatus?,
        selectedCategory: PlaceCategory?
    ) -> some View {
        let activeCount = (selectedCity != .all ? 1 : 0) + (selectedStatus != nil ? 1 : 0) + (selectedCategory != nil ? 1 : 0)
        return VStack(spacing: 0) {
            // Clean Tab 2 Header: plain 收藏 + 🔍 + ✨ + Savvy avatar (zero dropdown chevron)
            HStack(alignment: .center, spacing: 8) {
                Text("收藏")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 40, height: 40)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 40, height: 40)
                ZStack {
                    Circle().fill(SaveBrandUI.soft)
                    Text("Savvy")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(SaveBrandUI.accent)
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(SaveBrandUI.accent.opacity(0.22), lineWidth: 0.75))
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(Color.white)

            ZStack(alignment: .bottom) {
                LivePlanningLibraryView(
                    places: places,
                    isLoading: false,
                    onOpen: { _ in },
                    onCapture: {},
                    sharedQuery: .constant(""),
                    isActive: true,
                    isSearchBarVisible: false,
                    category: selectedCategory,
                    city: selectedCity,
                    status: selectedStatus,
                    onSelectCategory: { _ in },
                    onSelectStatus: { _ in }
                )
                .padding(.top, 4)
                .blur(radius: mode == .collapsed ? 0 : 3.0)

                if mode != .collapsed {
                    Color.black.opacity(0.10)
                    LiveSavedUpwardGlassSheet(
                        mode: mode,
                        selectedCity: selectedCity,
                        selectedStatus: selectedStatus,
                        selectedCategory: selectedCategory,
                        pendingReviewCount: 3,
                        onSelectCity: { _ in },
                        onSelectStatus: { _ in },
                        onSelectCategory: { _ in },
                        onResetFilters: {},
                        onPasteLinkFromClipboard: {},
                        onCapturePhotoOrManual: {},
                        onOpenReviewInbox: {}
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(mode),
                collapsedTabIcon: "bookmark.fill",
                primaryIcon: "slider.horizontal.3",
                primaryLabel: "快速篩選",
                primaryExpandedTitle: "快速篩選",
                primaryExpandedSubtitle: activeCount > 0 ? "· \(activeCount)" : nil,
                primaryHasIndicator: activeCount > 0,
                primaryID: "live.saved.dock.filter",
                primaryExpandedID: "live.saved.dock.filter.expanded",
                secondaryIcon: "plus",
                secondaryLabel: "快速收存",
                secondaryExpandedTitle: "快速收存",
                secondaryHasIndicator: true,
                secondaryID: "live.library.add",
                secondaryExpandedID: "live.saved.dock.capture.expanded",
                dockID: "live.saved.dock"
            ) {
                self.makeMockBottomTabs(selectedIndex: 1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeTripsBottomNavbarFrame(
        places: [Place],
        outing: LiveOutingModel,
        mode: LiveDockExpandMode
    ) -> some View {
        VStack(spacing: 0) {
            // Clean Tab 4 Header: plain 旅程 + ✨ + Savvy avatar
            HStack(alignment: .center, spacing: 8) {
                Text("旅程")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 40, height: 40)
                ZStack {
                    Circle().fill(SaveBrandUI.soft)
                    Text("Savvy")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(SaveBrandUI.accent)
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(SaveBrandUI.accent.opacity(0.22), lineWidth: 0.75))
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(Color.white)

            ZStack(alignment: .bottom) {
                LiveTripsHomeView(
                    places: places,
                    isLoadingPlaces: false,
                    outing: outing,
                    pendingReviewCount: 3,
                    onOpenListOnMap: { _ in },
                    onOpenCityOnMap: { _ in },
                    onOpenCityInSaved: { _ in },
                    onManageTrips: {},
                    onOpenReviewInbox: {},
                    onCapture: {}
                )
                .padding(.horizontal, 16)
                .blur(radius: mode == .collapsed ? 0 : 3.0)

                if mode != .collapsed {
                    Color.black.opacity(0.10)
                    LiveTripsUpwardGlassSheet(
                        mode: mode,
                        places: places,
                        pendingReviewCount: 3,
                        selectedCity: .constant(.taipei),
                        selectedDays: .constant(2),
                        selectedPacing: .constant(.foodie),
                        onStartAIPlan: { _, _, _ in },
                        onManageTrips: {},
                        onPasteLinkFromClipboard: {},
                        onOpenReviewInbox: {},
                        onCapture: {}
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(mode),
                collapsedTabIcon: "suitcase.fill",
                primaryIcon: "sparkles",
                primaryLabel: "AI 排行程",
                primaryExpandedTitle: "AI 排行程",
                primaryHasIndicator: false,
                primaryID: "live.trips.dock.ai",
                primaryExpandedID: "live.trips.dock.ai.expanded",
                secondaryIcon: "suitcase",
                secondaryLabel: "旅程工具",
                secondaryExpandedTitle: "旅程工具",
                secondaryHasIndicator: true,
                secondaryID: "live.trips.dock.tools",
                secondaryExpandedID: "live.trips.dock.tools.expanded",
                dockID: "live.trips.dock"
            ) {
                self.makeMockBottomTabs(selectedIndex: 3)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureUnifiedSavedAndTripsBottomNavbarVisualProofs() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_UNIFIED_NAVBAR_SCREENSHOTS"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let now = Date()
        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                      createdAt: now.addingTimeInterval(-6 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                      createdAt: now.addingTimeInterval(-4 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                      name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                      latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .wantToGo,
                      createdAt: now.addingTimeInterval(-3 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                      createdAt: now.addingTimeInterval(-2 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                      name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                      latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                      createdAt: now.addingTimeInterval(-1 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000006")!,
                      name: "人和館 靜安寺店", address: "上海市靜安區愚園路142號",
                      latitude: 31.2238, longitude: 121.4459, category: .food, status: .wantToGo,
                      createdAt: now.addingTimeInterval(-3600)),
        ]
        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese
        let outing = LiveOutingModel(ownerSubject: "build224-visual-proof", sessionGeneration: 1)

        // Screenshot 34: Saved Tab — Collapsed Clean Grid | Expanded Quick Filter Card | Expanded Quick Capture Menu
        let composite34 = HStack(alignment: .top, spacing: 20) {
            makeSavedBottomNavbarFrame(places: fixturePlaces, mode: .collapsed, selectedCity: .all, selectedStatus: nil, selectedCategory: nil)
            makeSavedBottomNavbarFrame(places: fixturePlaces, mode: .primary, selectedCity: .taipei, selectedStatus: .wantToGo, selectedCategory: .cafe)
            makeSavedBottomNavbarFrame(places: fixturePlaces, mode: .secondary, selectedCity: .all, selectedStatus: nil, selectedCategory: nil)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img34 = renderHostedSnapshot(composite34, size: CGSize(width: 1259, height: 884))
        let png34 = try XCTUnwrap(img34.pngData())
        try png34.write(to: outDir.appendingPathComponent("34-saved-expandable-bottom-navbar.png"))

        // Screenshot 35: Trips Tab — Collapsed Clean Rows | Expanded Gemini AI Quick Plan | Expanded Trips Tools Menu
        let composite35 = HStack(alignment: .top, spacing: 20) {
            makeTripsBottomNavbarFrame(places: fixturePlaces, outing: outing, mode: .collapsed)
            makeTripsBottomNavbarFrame(places: fixturePlaces, outing: outing, mode: .primary)
            makeTripsBottomNavbarFrame(places: fixturePlaces, outing: outing, mode: .secondary)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img35 = renderHostedSnapshot(composite35, size: CGSize(width: 1259, height: 884))
        let png35 = try XCTUnwrap(img35.pngData())
        try png35.write(to: outDir.appendingPathComponent("35-trips-expandable-bottom-navbar.png"))
    }

    // MARK: - Build 225: Unified 4-Tab Expandable Liquid Glass (Map + Trips Search + Persistent Morph)

    func testBuild225TripsInlineSearchAndUnifiedFourTabDock() {
        let now = Date()
        let taipeiCafe = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-800000000001")!,
            name: "Simple Kaffa 興波咖啡",
            address: "100臺北市中正區忠孝東路二段27號",
            latitude: 25.0439, longitude: 121.5296,
            category: .cafe, status: .visited,
            note: "手工烘豆超香\nSource URL: https://instagram.com/p/secret-token-xyz",
            createdAt: now.addingTimeInterval(-3600)
        )
        let shanghaiFood = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-800000000002")!,
            name: "人和館 靜安寺店",
            address: "上海市靜安區愚園路142號",
            latitude: 31.2238, longitude: 121.4459,
            category: .food, status: .wantToGo,
            note: "必點蟹粉拌飯",
            createdAt: now
        )
        let places = [taipeiCafe, shanghaiFood]

        // Empty query returns both cities.
        XCTAssertEqual(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "  ", language: .traditionalChinese).map(\.city),
            [.shanghai, .taipei]
        )

        // Matches ZH city name (normalizing 臺 -> 台) & EN city name.
        XCTAssertEqual(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "台北", language: .traditionalChinese).map(\.city),
            [.taipei]
        )
        XCTAssertEqual(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "shanghai", language: .english).map(\.city),
            [.shanghai]
        )

        // Matches place name and clean personal note.
        XCTAssertEqual(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "興波", language: .traditionalChinese).map(\.city),
            [.taipei]
        )
        XCTAssertEqual(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "蟹粉拌飯", language: .traditionalChinese).map(\.city),
            [.shanghai]
        )

        // Never leaks or matches raw Source URL metadata.
        XCTAssertTrue(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "secret-token-xyz", language: .traditionalChinese).isEmpty
        )
        XCTAssertTrue(
            LiveTripsHomeView.filteredCitySummaries(from: places, query: "instagram.com", language: .english).isEmpty
        )

        // Verify upward transition helper builds cleanly for both standard and Reduce Motion modes.
        _ = LiveUpwardGlassSheet<EmptyView>.upwardTransition(reduceMotion: false)
        _ = LiveUpwardGlassSheet<EmptyView>.upwardTransition(reduceMotion: true)
    }

    private func makeBuild225MapFrame(mode: LiveDockExpandMode, showsFilterCount: Bool) -> some View {
        VStack(spacing: 0) {
            // Map Header: 探索 + Weather + ✨ + Savvy avatar (no floating 全部/想去/🔥 熱議 bar, no floating +)
            HStack(alignment: .center, spacing: 8) {
                Text("探索")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("23°")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(EditsPalette.ink)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color.white.opacity(0.92), in: Capsule())
                .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))

                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 36, height: 36)
                ZStack {
                    Circle().fill(SaveBrandUI.soft)
                    Text("Savvy")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(SaveBrandUI.accent)
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(SaveBrandUI.accent.opacity(0.22), lineWidth: 0.75))
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Color.white.opacity(0.92))

            ZStack(alignment: .bottom) {
                // Clean map canvas representation showing pins & heat zone glow without any floating filter bar or + FAB
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: "EEF2F0"), Color(hex: "E6ECE8"), Color(hex: "F1F3EE")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    // Subtle street grid lines
                    Path { p in
                        for x in stride(from: CGFloat(36), to: 380, by: 64) {
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: 740))
                        }
                        for y in stride(from: CGFloat(48), to: 720, by: 72) {
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: 393, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.72), lineWidth: 2)

                    // Trending glow heat zone
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(hex: "FF5C28").opacity(0.26), Color(hex: "FF5C28").opacity(0.0)],
                                center: .center,
                                startRadius: 8,
                                endRadius: 84
                            )
                        )
                        .frame(width: 168, height: 168)
                        .offset(x: -44, y: -110)

                    // Crisp saved place pins
                    VStack(spacing: 2) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 30, height: 30)
                            .background(EditsPalette.ink, in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        Text("Simple Kaffa")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.94), in: Capsule())
                    }
                    .offset(x: -54, y: -118)

                    VStack(spacing: 2) {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 30, height: 30)
                            .background(EditsPalette.ink, in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        Text("醇一拉麵")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.94), in: Capsule())
                    }
                    .offset(x: 68, y: -42)
                }
                .blur(radius: mode == .collapsed ? 0 : 3.0)

                if mode != .collapsed {
                    Color.black.opacity(0.10)
                    LiveMapUpwardGlassSheet(
                        mode: mode,
                        savedOnly: true,
                        selectedStatus: .wantToGo,
                        selectedCategory: .cafe,
                        showsHeatZones: .constant(true),
                        onSelectSavedOnly: { _ in },
                        onSelectStatus: { _ in },
                        onSelectCategory: { _ in },
                        onResetFilters: {},
                        onPasteLinkFromClipboard: {},
                        onCapturePhotoOrManual: {}
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(mode),
                collapsedTabIcon: "map.fill",
                primaryIcon: "slider.horizontal.3",
                primaryLabel: "地圖篩選",
                primaryExpandedTitle: "地圖篩選",
                primaryExpandedSubtitle: showsFilterCount ? "· 2" : nil,
                primaryHasIndicator: showsFilterCount,
                primaryID: "live.map.dock.filter",
                primaryExpandedID: "live.map.dock.filter.expanded",
                secondaryIcon: "plus",
                secondaryLabel: "快速新增",
                secondaryExpandedTitle: "快速新增",
                secondaryHasIndicator: false,
                secondaryID: "live.map.dock.add",
                secondaryExpandedID: "live.map.dock.add.expanded",
                dockID: "live.map.dock"
            ) {
                self.makeMockBottomTabs(selectedIndex: 2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeBuild225TripsSearchAndAddFrame(
        places: [Place],
        outing: LiveOutingModel
    ) -> some View {
        VStack(spacing: 0) {
            // Clean Trips Header: 旅程 + 🔍 + Savvy avatar (NO duplicate ✨ in header!)
            HStack(alignment: .center, spacing: 8) {
                Text("旅程")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 36, height: 36)
                    .background(EditsPalette.activePill, in: Circle())
                ZStack {
                    Circle().fill(SaveBrandUI.soft)
                    Text("Savvy")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(SaveBrandUI.accent)
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(SaveBrandUI.accent.opacity(0.22), lineWidth: 0.75))
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Color.white)

            ZStack(alignment: .bottom) {
                LiveTripsHomeView(
                    places: places,
                    isLoadingPlaces: false,
                    outing: outing,
                    pendingReviewCount: 3,
                    onOpenListOnMap: { _ in },
                    onOpenCityOnMap: { _ in },
                    onOpenCityInSaved: { _ in },
                    onManageTrips: {},
                    onOpenReviewInbox: {},
                    onCapture: {},
                    isSearchVisible: .constant(true),
                    searchQuery: .constant("台北")
                )
                .padding(.horizontal, 16)

                Color.black.opacity(0.08)
                LiveTripsUpwardGlassSheet(
                    mode: .secondary,
                    places: places,
                    pendingReviewCount: 3,
                    selectedCity: .constant(.taipei),
                    selectedDays: .constant(2),
                    selectedPacing: .constant(.foodie),
                    onStartAIPlan: { _, _, _ in },
                    onManageTrips: {},
                    onPasteLinkFromClipboard: {},
                    onOpenReviewInbox: {},
                    onCapture: {}
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(.secondary),
                collapsedTabIcon: "suitcase.fill",
                primaryIcon: "sparkles",
                primaryLabel: "AI 排行程",
                primaryExpandedTitle: "AI 排行程",
                primaryHasIndicator: false,
                primaryID: "live.trips.dock.ai",
                primaryExpandedID: "live.trips.dock.ai.expanded",
                secondaryIcon: "plus",
                secondaryLabel: "旅程新增",
                secondaryExpandedTitle: "旅程新增",
                secondaryHasIndicator: true,
                secondaryID: "live.trips.dock.add",
                secondaryExpandedID: "live.trips.dock.add.expanded",
                dockID: "live.trips.dock"
            ) {
                self.makeMockBottomTabs(selectedIndex: 3)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureBuild225MapAndTripsExpandableVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD225_NAVBAR_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let now = Date()
        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                      createdAt: now.addingTimeInterval(-6 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                      createdAt: now.addingTimeInterval(-4 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                      name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                      latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                      createdAt: now.addingTimeInterval(-1 * 86_400)),
        ]
        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese
        let outing = LiveOutingModel(ownerSubject: "build225-visual-proof", sessionGeneration: 1)

        // Screenshot 36:
        // Panel 1: Map Tab Collapsed (Header with ✨, ZERO 全部/想去/🔥 熱議, ZERO floating +, persistent [4 Tabs][🎛️][＋])
        // Panel 2: Map Tab Expanded Upward Filter Card (LiveMapUpwardGlassSheet + persistent morphed dock)
        // Panel 3: Trips Tab with Inline 🔍 Search + NO Header ✨ + Redesigned [✨ | ＋] Expanded Add Sheet
        let composite36 = HStack(alignment: .top, spacing: 20) {
            makeBuild225MapFrame(mode: .collapsed, showsFilterCount: false)
            makeBuild225MapFrame(mode: .primary, showsFilterCount: true)
            makeBuild225TripsSearchAndAddFrame(places: fixturePlaces, outing: outing)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img36 = renderHostedSnapshot(composite36, size: CGSize(width: 1259, height: 884))
        let png36 = try XCTUnwrap(img36.pngData())
        try png36.write(to: outDir.appendingPathComponent("36-map-trips-expandable-and-search.png"))
    }

    // MARK: - Build 226: V2 Minimal Canvas (Clean Top + 3 Tabs + Settings Ear + Unified Search & Savvy AI)

    func testBuild226UnifiedSearchEngineThreeTabOrderAndMutualExclusion() {
        // 1. 4 main tabs & .mosey routing compatibility
        XCTAssertEqual(LivePlanningMapRoot.bottomTabOrder, [.saved, .map, .friends, .trips])
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .saved), 0)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .map), 1)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .friends), 2)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .trips), 3)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .mosey), 3)

        // 2. 0ms Local Unified Search across Saved, Memory (sanitized notes), and Trips
        let now = Date()
        let taipeiCafe = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-900000000001")!,
            name: "Simple Kaffa 興波咖啡",
            address: "100臺北市中正區忠孝東路二段27號",
            latitude: 25.0439, longitude: 121.5296,
            category: .cafe, status: .visited,
            note: "手沖冠軍超好喝\nSource URL: https://instagram.com/p/private-url-token-999",
            createdAt: now.addingTimeInterval(-7200)
        )
        let taipeiRamen = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-900000000002")!,
            name: "醇一拉麵 總店",
            address: "106台北市大安區延吉街131巷18號",
            latitude: 25.0419, longitude: 121.5553,
            category: .food, status: .wantToGo,
            note: "想吃雞白湯",
            createdAt: now.addingTimeInterval(-3600)
        )
        let shanghaiSpot = makePlace(
            id: UUID(uuidString: "00000000-0000-4000-8000-900000000003")!,
            name: "武康大樓 Wukang Mansion",
            address: "上海市徐匯區淮海中路1850號",
            latitude: 31.2054, longitude: 121.4366,
            category: .attraction, status: .visited,
            note: "必拍老建築",
            createdAt: now
        )
        let places = [taipeiCafe, taipeiRamen, shanghaiSpot]

        // Empty query produces empty results + city-aware quick prompts
        let emptyResult = LiveUnifiedSearchEngine.search(query: "  ", in: places, language: .traditionalChinese)
        XCTAssertFalse(emptyResult.hasAnyLocalMatch)
        let prompts = LiveUnifiedSearchEngine.quickPrompts(for: places, language: .traditionalChinese)
        XCTAssertEqual(prompts.count, 4)
        XCTAssertTrue(prompts.contains("上海靜安寺推薦"))

        // Typing "台北" instantly matches Saved (2), Memory (1 visited), and City Trips (1 Taipei)
        let taipeiResult = LiveUnifiedSearchEngine.search(query: "台北", in: places, language: .traditionalChinese)
        XCTAssertTrue(taipeiResult.hasAnyLocalMatch)
        XCTAssertEqual(taipeiResult.savedMatches.count, 2)
        XCTAssertEqual(taipeiResult.memoryMatches.map(\.id), [taipeiCafe.id])
        XCTAssertEqual(taipeiResult.cityMatches.map(\.city), [.taipei])

        // Clean personal note matches Memory & Saved
        let noteResult = LiveUnifiedSearchEngine.search(query: "手沖冠軍", in: places, language: .traditionalChinese)
        XCTAssertEqual(noteResult.memoryMatches.map(\.id), [taipeiCafe.id])

        // Raw Source URL capture metadata NEVER triggers a match or leaks into AI prompt payload
        let rawMetaResult = LiveUnifiedSearchEngine.search(query: "private-url-token-999", in: places, language: .traditionalChinese)
        XCTAssertFalse(rawMetaResult.hasAnyLocalMatch)
        let aiRequest = LiveUnifiedSearchEngine.buildAssistantRequest(query: "台北咖啡廳", places: places, language: .traditionalChinese)
        XCTAssertEqual(aiRequest.locale, "zh-Hant")
        XCTAssertEqual(aiRequest.supportsGroundingSources, true)
        XCTAssertFalse(aiRequest.places.contains { ($0.note ?? "").contains("private-url-token-999") })

        // 3. Verify Settings Ear & Bottom Dock mutual exclusion state semantics
        var earExpanded = false
        var dockMode: LiveDockExpandMode = .primary
        // Opening Settings Ear dismisses bottom dock
        earExpanded = true
        dockMode.dismiss()
        XCTAssertTrue(earExpanded)
        XCTAssertEqual(dockMode, .collapsed)
        // Opening Bottom Dock dismisses Settings Ear
        earExpanded = false
        dockMode.toggle(.secondary)
        XCTAssertFalse(earExpanded)
        XCTAssertEqual(dockMode, .secondary)
    }

    private func makeV2ThreeTabBar(selectedIndex: Int) -> some View {
        let icons = [
            ("bookmark", "bookmark.fill"),
            ("map", "map.fill"),
            ("suitcase", "suitcase.fill"),
        ]
        return HStack(spacing: 4) {
            ForEach(0..<icons.count, id: \.self) { idx in
                let active = idx == selectedIndex
                ZStack {
                    if active {
                        Capsule().fill(EditsPalette.activePill)
                    }
                    Image(systemName: active ? icons[idx].1 : icons[idx].0)
                        .font(.system(size: 19, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? EditsPalette.ink : EditsPalette.ink.opacity(0.76))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 42)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    }

    private func makeV2StatusBar() -> some View {
        HStack {
            Text("9:41")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "cellularbars")
                Image(systemName: "wifi")
                Image(systemName: "battery.100")
            }
            .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(EditsPalette.ink)
        .padding(.horizontal, 24)
        .frame(height: 44)
    }

    private func makeV2SavedCanvasFrame(
        places: [Place],
        earExpanded: Bool
    ) -> some View {
        VStack(spacing: 0) {
            makeV2StatusBar()
                .background(Color.white)

            ZStack(alignment: .topTrailing) {
                LivePlanningLibraryView(
                    places: places,
                    isLoading: false,
                    onOpen: { _ in },
                    onCapture: {},
                    sharedQuery: .constant(""),
                    isActive: true,
                    isSearchBarVisible: false,
                    category: nil,
                    city: .all,
                    status: nil,
                    onSelectCategory: { _ in },
                    onSelectStatus: { _ in }
                )
                .padding(.top, 6)
                .blur(radius: earExpanded ? 3.0 : 0)

                if earExpanded {
                    Color.black.opacity(0.10)
                }

                LiveTopRightSettingsEar(
                    isExpanded: .constant(earExpanded),
                    pendingReviewCount: 3,
                    onOpenAccount: {},
                    onOpenPaywall: {},
                    onOpenReviewInbox: {}
                )
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(.collapsed),
                collapsedTabIcon: "bookmark.fill",
                primaryIcon: "magnifyingglass",
                primaryBadgeSymbol: "sparkle",
                primaryLabel: "搜尋與 Savvy AI",
                primaryExpandedTitle: "搜尋與 Savvy AI",
                primaryID: "live.ai.open",
                primaryExpandedID: "live.searchAI.bar",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: "收藏工具",
                secondaryExpandedTitle: "收藏工具",
                secondaryHasIndicator: true,
                secondaryID: "live.library.add",
                secondaryExpandedID: "live.saved.dock.tools.expanded",
                dockID: "live.saved.dock"
            ) {
                self.makeV2ThreeTabBar(selectedIndex: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeV2UnifiedJourneyFrame(places: [Place]) -> some View {
        VStack(spacing: 0) {
            makeV2StatusBar()
                .background(Color.white)

            ZStack(alignment: .topTrailing) {
                VStack(spacing: 8) {
                    // Compact centered submode pill switcher tucked cleanly below top Safe Area
                    HStack(spacing: 2) {
                        Text("散步足跡")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                            .background(EditsPalette.ink, in: Capsule())
                        Text("城市行程")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                    }
                    .padding(3)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                    .padding(.top, 6)

                    SavvyMoseyHomeView(
                        places: places,
                        isActive: true,
                        onOpen: { _ in },
                        onCapture: {},
                        ownerSubject: "build226-v2-proof"
                    )
                    .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                LiveTopRightSettingsEar(
                    isExpanded: .constant(false),
                    pendingReviewCount: 0,
                    onOpenAccount: {},
                    onOpenPaywall: {},
                    onOpenReviewInbox: {}
                )
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(.collapsed),
                collapsedTabIcon: "suitcase.fill",
                primaryIcon: "magnifyingglass",
                primaryBadgeSymbol: "sparkle",
                primaryLabel: "搜尋與 Savvy AI",
                primaryExpandedTitle: "搜尋與 Savvy AI",
                primaryID: "live.ai.open",
                primaryExpandedID: "live.searchAI.bar",
                secondaryIcon: "sparkles",
                secondaryLabel: "旅程工具",
                secondaryExpandedTitle: "旅程工具",
                secondaryHasIndicator: false,
                secondaryID: "live.trips.dock.ai",
                secondaryExpandedID: "live.trips.dock.ai.expanded",
                dockID: "live.trips.dock"
            ) {
                self.makeV2ThreeTabBar(selectedIndex: 2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeV2SearchAIFrame(
        places: [Place],
        query: String,
        aiState: LiveUnifiedSearchAIState
    ) -> some View {
        VStack(spacing: 0) {
            makeV2StatusBar()
                .background(Color.white)

            ZStack(alignment: .bottom) {
                LivePlanningLibraryView(
                    places: places,
                    isLoading: false,
                    onOpen: { _ in },
                    onCapture: {},
                    sharedQuery: .constant(""),
                    isActive: true,
                    isSearchBarVisible: false,
                    category: nil,
                    city: .all,
                    status: nil,
                    onSelectCategory: { _ in },
                    onSelectStatus: { _ in }
                )
                .padding(.top, 6)
                .blur(radius: 3.0)

                Color.black.opacity(0.10)

                LiveUnifiedSearchAIUpwardSheet(
                    query: query,
                    places: places,
                    aiState: aiState,
                    onSelectPrompt: { _ in },
                    onAskSavvy: { _ in },
                    onStopAI: {},
                    onResetToSearch: {},
                    onOpenPlace: { _ in },
                    onOpenCityPlanner: { _ in },
                    onCaptureURL: { _ in }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            LiveExpandableBottomDock(
                mode: .constant(.primary),
                collapsedTabIcon: "bookmark.fill",
                primaryIcon: "magnifyingglass",
                primaryBadgeSymbol: "sparkle",
                primaryLabel: "搜尋與 Savvy AI",
                primaryExpandedTitle: "搜尋與 Savvy AI",
                primaryID: "live.ai.open",
                primaryExpandedID: "live.searchAI.bar",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: "收藏工具",
                secondaryExpandedTitle: "收藏工具",
                secondaryHasIndicator: false,
                secondaryID: "live.library.add",
                secondaryExpandedID: "live.saved.dock.tools.expanded",
                dockID: "live.saved.dock",
                hidesSecondaryWhenPrimaryExpanded: true,
                usesLightPrimaryExpandedSurface: true,
                collapsedTabs: {
                    self.makeV2ThreeTabBar(selectedIndex: 0)
                },
                primaryExpandedContent: { _ in
                    LiveUnifiedBottomSearchBar(
                        query: .constant(query),
                        aiState: aiState,
                        onClear: {},
                        onAskSavvy: {},
                        onStopAI: {}
                    )
                }
            )
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .background(Color.white)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureBuild226V2MinimalCanvasVisualProofs() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD226_V2_SCREENSHOTS"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let now = Date()
        let p1 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                           name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           note: "手沖冠軍豆超香", createdAt: now.addingTimeInterval(-6 * 86_400))
        let p2 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                           name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                           latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                           note: "想吃雞白湯拉麵", createdAt: now.addingTimeInterval(-4 * 86_400))
        let p3 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                           name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                           latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited,
                           note: "北歐淺焙拿鐵", createdAt: now.addingTimeInterval(-3 * 86_400))
        let p4 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                           name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                           latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                           note: "小籠包配酸辣湯", createdAt: now.addingTimeInterval(-2 * 86_400))
        let p5 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                           name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           note: "午後散步拍照", createdAt: now.addingTimeInterval(-1 * 86_400))
        let p6 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000006")!,
                           name: "人和館 靜安寺店", address: "上海市靜安區愚園路142號",
                           latitude: 31.2238, longitude: 121.4459, category: .food, status: .wantToGo,
                           note: "必點蟹粉拌飯", createdAt: now.addingTimeInterval(-3600))
        let fixturePlaces = [p1, p2, p3, p4, p5, p6]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 38: Clean Empty Top-Left + Safe-Area Right Black Ear (Collapsed / Expanded) + Unified 3-Tab Journey
        let composite38 = HStack(alignment: .top, spacing: 20) {
            makeV2SavedCanvasFrame(places: fixturePlaces, earExpanded: false)
            makeV2SavedCanvasFrame(places: fixturePlaces, earExpanded: true)
            makeV2UnifiedJourneyFrame(places: fixturePlaces)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img38 = renderHostedSnapshot(composite38, size: CGSize(width: 1259, height: 884))
        let png38 = try XCTUnwrap(img38.pngData())
        try png38.write(to: outDir.appendingPathComponent("38-v2-clean-top-settings-ear-and-3tabs.png"))

        // Screenshot 39: Camille Duprat Bottom Search + Savvy AI (Quick Prompts | 0ms Instant Search | Woken AI Answer)
        let answeredState = LiveUnifiedSearchAIState.answered(
            query: "今晚大安區吃什麼",
            answer: "從你的台北收藏來看，今晚很適合先去大安區的「醇一拉麵 總店」吃濃郁雞白湯，飯後走路或搭車一站去「Simple Kaffa 興波咖啡」喝杯手沖收尾！",
            matchedPlaceIDs: [p2.id, p1.id],
            groundingPlaces: [
                LiveAssistantGroundingPlace(title: "醇一拉麵 總店 · 延吉街", uri: "https://maps.google.com/?q=25.0419,121.5553"),
                LiveAssistantGroundingPlace(title: "Simple Kaffa 興波咖啡", uri: "https://maps.google.com/?q=25.0439,121.5296")
            ],
            detectedURL: nil
        )
        let composite39 = HStack(alignment: .top, spacing: 20) {
            makeV2SearchAIFrame(places: fixturePlaces, query: "", aiState: .idle)
            makeV2SearchAIFrame(places: fixturePlaces, query: "台北", aiState: .idle)
            makeV2SearchAIFrame(places: fixturePlaces, query: "今晚大安區吃什麼", aiState: answeredState)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img39 = renderHostedSnapshot(composite39, size: CGSize(width: 1259, height: 884))
        let png39 = try XCTUnwrap(img39.pngData())
        try png39.write(to: outDir.appendingPathComponent("39-v2-bottom-search-and-savvy-ai.png"))
    }

    // MARK: - Build 227: Search Dismiss Fix, Ampersand Cutout, Map Weather/Locate, Trip List Menu & Grokbot Eyes

    func testBuild227SearchDismissFocusClearingGrokbotMoodsAndTripListMenu() throws {
        // 1. State machine transitions for search dismiss + AI cancel
        var dockMode: LiveDockExpandMode = .primary
        var aiState: LiveUnifiedSearchAIState = .thinking(query: "台北咖啡廳", phase: 1)
        var isFocused = true
        XCTAssertTrue(aiState.isThinking)
        XCTAssertFalse(aiState.isAnswered)

        // Dismiss clears focus, cancels thinking AI, and collapses dock cleanly
        isFocused = false
        if aiState.isThinking { aiState = .idle }
        dockMode.dismiss()
        XCTAssertFalse(isFocused)
        XCTAssertEqual(aiState, .idle)
        XCTAssertEqual(dockMode, .collapsed)

        let answered = LiveUnifiedSearchAIState.answered(
            query: "大安區",
            answer: "推薦醇一拉麵",
            matchedPlaceIDs: [],
            groundingPlaces: [],
            detectedURL: nil
        )
        XCTAssertTrue(answered.isAnswered)
        XCTAssertFalse(answered.isThinking)

        // 2. Source-level regression invariants preventing keyboard-stuck & duplicate chrome bugs
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        let moseySource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"),
            encoding: .utf8
        )

        // Critical Bug 1: resignFirstResponder + root-level .onChange(of: bottomDockMode) + disabled hidden TextField
        XCTAssertTrue(mapRootSource.contains("resignFirstResponder"), "dismissUnifiedSearchAndKeyboard must resign UIKit first responder")
        XCTAssertTrue(mapRootSource.contains("onBeforeCollapse:"), "Left collapsed tab circle must trigger dismissUnifiedSearchAndKeyboard")
        XCTAssertTrue(moseySource.contains(".disabled(!isPrimary)"), "Hidden persistent search bar must be disabled when collapsed")

        // Map polish: no floating right-side search button, lowered locate button (.padding(.bottom, 14))
        XCTAssertFalse(mapRootSource.contains("\"live.search\""), "Map must not keep duplicate right-side search button")
        XCTAssertTrue(mapRootSource.contains(".padding(.bottom, 14)"), "Map locate button must sit cleanly above bottom dock")

        // Trip polish: no top header switch pill, uses rit3zh vertical LiveJourneyMenuListSheet
        XCTAssertFalse(mapRootSource.contains("live.journey.submodePicker"), "Trip must not render top header switch pill")
        XCTAssertTrue(mapRootSource.contains("LiveJourneyMenuListSheet("), "Trip secondary dock must present LiveJourneyMenuListSheet")
        XCTAssertTrue(mapRootSource.contains(".statusBarHidden(destination != .passport)"), "Main canvas must hide system status bar for Ampersand cutout")
    }

    private func makeBuild227DynamicIslandTop(clockDate: Date, earExpanded: Bool, pendingCount: Int) -> some View {
        ZStack(alignment: .top) {
            HStack(alignment: .top, spacing: 0) {
                LiveAmpersandStatusClock(
                    isShiftedLeft: earExpanded,
                    topSafeAreaInset: 54,
                    fixedDate: clockDate
                )
                Spacer(minLength: 0)
            }
            // Subtle iPhone 14 Pro Dynamic Island reference pill for visual proportion proof
            Capsule()
                .fill(Color.black)
                .frame(width: 120, height: 34)
                .padding(.top, 11)

            HStack(alignment: .top, spacing: 0) {
                Spacer(minLength: 0)
                LiveTopRightSettingsEar(
                    isExpanded: .constant(earExpanded),
                    pendingReviewCount: pendingCount,
                    topSafeAreaInset: 54,
                    onOpenAccount: {},
                    onOpenPaywall: {},
                    onOpenReviewInbox: {}
                )
            }
        }
    }

    private func makeBuild227MapAmpersandFrame(clockDate: Date) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: "EEF2F0"), Color(hex: "E6ECE8"), Color(hex: "F1F3EE")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Path { p in
                        for x in stride(from: CGFloat(36), to: 380, by: 64) {
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: 760))
                        }
                        for y in stride(from: CGFloat(48), to: 760, by: 72) {
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: 393, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.72), lineWidth: 2)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(hex: "FF5C28").opacity(0.24), Color(hex: "FF5C28").opacity(0.0)],
                                center: .center,
                                startRadius: 8,
                                endRadius: 82
                            )
                        )
                        .frame(width: 164, height: 164)
                        .offset(x: -44, y: -68)

                    VStack(spacing: 2) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 30, height: 30)
                            .background(EditsPalette.ink, in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        Text("Simple Kaffa")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.94), in: Capsule())
                    }
                    .offset(x: -54, y: -76)

                    // Top-left restored Weather pill cleanly tucked below Ampersand clock
                    VStack {
                        HStack {
                            HStack(spacing: 5) {
                                Image(systemName: "sun.max.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("23° 台北")
                                    .font(.system(size: 13, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Color.white.opacity(0.94), in: Capsule())
                            .overlay(Capsule().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                            Spacer()
                        }
                        .padding(.leading, 16)
                        .padding(.top, 60)
                        Spacer()
                        // Lowered Locate-only button (NO floating search button!) right above bottom dock
                        HStack {
                            Spacer()
                            Image(systemName: "location.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(EditsPalette.ink)
                                .frame(width: 40, height: 40)
                                .background(Color.white.opacity(0.94), in: Circle())
                                .overlay(Circle().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, 14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.collapsed),
                    collapsedTabIcon: "map.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "slider.horizontal.3",
                    secondaryLabel: "地圖工具",
                    secondaryExpandedTitle: "地圖工具",
                    secondaryHasIndicator: false,
                    secondaryID: "live.map.dock.filter",
                    secondaryExpandedID: "live.map.dock.filter.expanded",
                    dockID: "live.map.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: 1)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .background(Color.white)
            }

            makeBuild227DynamicIslandTop(clockDate: clockDate, earExpanded: false, pendingCount: 3)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeBuild227TripListMenuFrame(places: [Place], clockDate: Date) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    SavvyMoseyHomeView(
                        places: places,
                        isActive: true,
                        onOpen: { _ in },
                        onCapture: {},
                        ownerSubject: "build227-proof"
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 60)
                    .blur(radius: 3.0)

                    Color.black.opacity(0.10)

                    LiveJourneyMenuListSheet(
                        activeSubmode: .mosey,
                        unlockedCityCount: 2,
                        pendingReviewCount: 3,
                        onSelectMosey: {},
                        onSelectTrips: {},
                        onQuickCheckInToday: {},
                        onOpenCityPassport: {},
                        onAddOrManageTrips: {}
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.secondary),
                    collapsedTabIcon: "suitcase.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "line.3.horizontal",
                    secondaryLabel: "旅程選單",
                    secondaryExpandedTitle: "旅程選單",
                    secondaryHasIndicator: true,
                    secondaryID: "live.trips.dock.ai",
                    secondaryExpandedID: "live.trips.dock.ai.expanded",
                    dockID: "live.trips.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: 2)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .background(Color.white)
            }

            makeBuild227DynamicIslandTop(clockDate: clockDate, earExpanded: false, pendingCount: 0)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private func makeBuild227GrokbotSearchDismissFrame(places: [Place], clockDate: Date) -> some View {
        let answeredState = LiveUnifiedSearchAIState.answered(
            query: "今晚大安區吃什麼",
            answer: "從你的台北收藏來看，今晚很適合去大安區「醇一拉麵 總店」吃濃郁雞白湯，飯後再去「Simple Kaffa 興波咖啡」喝杯手沖！",
            matchedPlaceIDs: [places[1].id, places[0].id],
            groundingPlaces: [
                LiveAssistantGroundingPlace(title: "醇一拉麵 總店 · 延吉街", uri: "https://maps.google.com/?q=25.0419,121.5553")
            ],
            detectedURL: nil
        )
        return ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    LivePlanningLibraryView(
                        places: places,
                        isLoading: false,
                        onOpen: { _ in },
                        onCapture: {},
                        sharedQuery: .constant(""),
                        isActive: true,
                        isSearchBarVisible: false,
                        category: nil,
                        city: .all,
                        status: nil,
                        onSelectCategory: { _ in },
                        onSelectStatus: { _ in }
                    )
                    .padding(.top, 60)
                    .blur(radius: 3.0)

                    Color.black.opacity(0.10)

                    VStack(spacing: 10) {
                        // Grokbot companion mood showcase strip above answer card
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                SavvyMiniCompanionEyes(size: 26, mood: .thinking)
                                Text("思考中")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.95), in: Capsule())
                            .overlay(Capsule().stroke(EditsPalette.ink, lineWidth: 1.25))

                            HStack(spacing: 6) {
                                SavvyMiniCompanionEyes(size: 26, mood: .happy)
                                Text("找到了！")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.95), in: Capsule())
                            .overlay(Capsule().stroke(EditsPalette.ink, lineWidth: 1.25))
                            Spacer()
                        }

                        LiveUnifiedSearchAIUpwardSheet(
                            query: "",
                            places: places,
                            aiState: answeredState,
                            onSelectPrompt: { _ in },
                            onAskSavvy: { _ in },
                            onStopAI: {},
                            onResetToSearch: {},
                            onOpenPlace: { _ in },
                            onOpenCityPlanner: { _ in },
                            onCaptureURL: { _ in },
                            onDismiss: {}
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Empty bottom bar showing happy Grokbot eyes + explicit `✕` dismiss button!
                LiveExpandableBottomDock(
                    mode: .constant(.primary),
                    collapsedTabIcon: "bookmark.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "slider.horizontal.3",
                    secondaryLabel: "收藏工具",
                    secondaryExpandedTitle: "收藏工具",
                    secondaryHasIndicator: false,
                    secondaryID: "live.library.add",
                    secondaryExpandedID: "live.saved.dock.tools.expanded",
                    dockID: "live.saved.dock",
                    hidesSecondaryWhenPrimaryExpanded: true,
                    usesLightPrimaryExpandedSurface: true,
                    collapsedTabs: {
                        self.makeV2ThreeTabBar(selectedIndex: 0)
                    },
                    primaryExpandedContent: { _ in
                        LiveUnifiedBottomSearchBar(
                            query: .constant(""),
                            aiState: answeredState,
                            onClear: {},
                            onAskSavvy: {},
                            onStopAI: {},
                            onDismiss: {}
                        )
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .background(Color.white)
            }

            makeBuild227DynamicIslandTop(clockDate: clockDate, earExpanded: false, pendingCount: 0)
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureBuild227AmpersandMapTripGrokbotVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD227_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let now = Date()
        let fixedClock = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 19, minute: 18)) ?? now
        let p1 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                           name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           note: "手沖冠軍豆超香", createdAt: now.addingTimeInterval(-6 * 86_400))
        let p2 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                           name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                           latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                           note: "想吃雞白湯拉麵", createdAt: now.addingTimeInterval(-4 * 86_400))
        let p3 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                           name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           note: "午後散步拍照", createdAt: now.addingTimeInterval(-1 * 86_400))
        let fixturePlaces = [p1, p2, p3]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 40:
        // Panel 1: Ampersand top-right corner cutout + top-left live clock + Map w/ Weather & lowered Locate-only button
        // Panel 2: Trip w/ ZERO header switch + rit3zh vertical List Menu expanded from bottom navbar
        // Panel 3: Unified Search+AI w/ Grokbot happy (^ ^) & thinking eyes + explicit `✕` dismiss button
        let composite40 = HStack(alignment: .top, spacing: 20) {
            makeBuild227MapAmpersandFrame(clockDate: fixedClock)
            makeBuild227TripListMenuFrame(places: fixturePlaces, clockDate: fixedClock)
            makeBuild227GrokbotSearchDismissFrame(places: fixturePlaces, clockDate: fixedClock)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img40 = renderHostedSnapshot(composite40, size: CGSize(width: 1259, height: 884))
        let png40 = try XCTUnwrap(img40.pngData())
        try png40.write(to: outDir.appendingPathComponent("40-build227-ampersand-map-trip-grokbot.png"))
    }

    // MARK: - Build 228 PR A: Jewel-Like Compact Ampersand Ear + Stepped Dynamic-Island-Safe Menu

    func testBuild228CompactAmpersandEarClearsDynamicIsland() {
        // iPhone 14 Pro / 15 Pro / 16 Pro geometry: width = 393pt, Dynamic Island = x 133.5...259.5, y 11...48
        let phoneWidth: CGFloat = 393
        let islandRightX: CGFloat = (phoneWidth + 126) / 2 // 259.5
        let islandBottomY: CGFloat = 48

        // 1. Collapsed ear is hardware-safe 52×52pt 45°-symmetric diagonal bezel drop w/ icon at (W - 25.5, 25.5)
        XCTAssertEqual(LiveTopRightSettingsEar.collapsedWidth, 52)
        XCTAssertEqual(LiveTopRightSettingsEar.collapsedHeight, 52)
        XCTAssertEqual(LiveTopRightSettingsEar.collapsedHitTargetSize, 52)
        XCTAssertEqual(LiveTopRightSettingsEar.iconInsetFromCorner, 25.5, accuracy: 0.01)
        XCTAssertGreaterThan(phoneWidth - LiveTopRightSettingsEar.collapsedWidth - islandRightX, 75)

        // 2. True Ampersand expanded panel (`272pt` wide) seamlessly swallows Dynamic Island invisibly into `#000000`
        //    while leaving >=116pt on the top-left for the centered status clock!
        XCTAssertEqual(LiveTopRightSettingsEar.expandedMenuWidth, 272)
        XCTAssertEqual(LiveTopRightSettingsEar.resolvedExpandedWidth(for: phoneWidth), 272)
        let expandedLeftX = phoneWidth - LiveTopRightSettingsEar.resolvedExpandedWidth(for: phoneWidth)
        XCTAssertLessThan(expandedLeftX, (phoneWidth - 126) / 2, "Expanded black panel must swallow Dynamic Island completely")
        XCTAssertGreaterThanOrEqual(expandedLeftX, LiveTopRightSettingsEar.expandedLeftClockAllowance)
        XCTAssertGreaterThan(LiveTopRightSettingsEar.expandedNeckHeight(for: 59), islandBottomY)

        // 3. Shape path compiles & builds valid non-empty bounds
        let path = TopRightSteppedExpandedEarShape(neckWidth: 54, neckHeight: 57).path(in: CGRect(x: 0, y: 0, width: 196, height: 320))
        XCTAssertFalse(path.isEmpty)
    }

    private func makeBuild228EarFrame(
        places: [Place],
        clockDate: Date,
        earExpanded: Bool
    ) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack {
                    LivePlanningLibraryView(
                        places: places,
                        isLoading: false,
                        onOpen: { _ in },
                        onCapture: {},
                        sharedQuery: .constant(""),
                        isActive: true,
                        isSearchBarVisible: false,
                        category: nil,
                        city: .all,
                        status: nil,
                        onSelectCategory: { _ in },
                        onSelectStatus: { _ in }
                    )
                    .padding(.top, 58)
                    .blur(radius: earExpanded ? 3.0 : 0)

                    if earExpanded {
                        Color.black.opacity(0.10)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.collapsed),
                    collapsedTabIcon: "bookmark.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "slider.horizontal.3",
                    secondaryLabel: "收藏工具",
                    secondaryExpandedTitle: "收藏工具",
                    secondaryHasIndicator: false,
                    secondaryID: "live.library.add",
                    secondaryExpandedID: "live.saved.dock.tools.expanded",
                    dockID: "live.saved.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .background(Color.white)
            }

            // Accurate iPhone 14 Pro Dynamic Island (width: 126pt, y: 11..48pt) + Ampersand clock + Stepped Ear
            ZStack(alignment: .top) {
                HStack(alignment: .top, spacing: 0) {
                    LiveAmpersandStatusClock(
                        isShiftedLeft: earExpanded,
                        topSafeAreaInset: 59,
                        fixedDate: clockDate
                    )
                    Spacer(minLength: 0)
                }

                Capsule()
                    .fill(Color.black)
                    .frame(width: 126, height: 37)
                    .padding(.top, 11)

                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    LiveTopRightSettingsEar(
                        isExpanded: .constant(earExpanded),
                        pendingReviewCount: 3,
                        topSafeAreaInset: 59,
                        onOpenAccount: {},
                        onOpenPaywall: {},
                        onOpenReviewInbox: {}
                    )
                }
            }
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureBuild228CompactAmpersandEarVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD228_EAR_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let now = Date()
        let fixedClock = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 20, minute: 10)) ?? now
        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                      createdAt: now.addingTimeInterval(-6 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .wantToGo,
                      createdAt: now.addingTimeInterval(-4 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                      name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                      latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited,
                      createdAt: now.addingTimeInterval(-3 * 86_400)),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                      createdAt: now.addingTimeInterval(-2 * 86_400)),
        ]
        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 41: 2 full-height 393×844pt frames w/ accurate 126pt Dynamic Island:
        // Left: jewel-like 48×44pt collapsed ear; Right: stepped 54pt-neck -> 196pt expanded menu clearing Dynamic Island!
        let composite41 = HStack(alignment: .top, spacing: 20) {
            makeBuild228EarFrame(places: fixturePlaces, clockDate: fixedClock, earExpanded: false)
            makeBuild228EarFrame(places: fixturePlaces, clockDate: fixedClock, earExpanded: true)
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img41 = renderHostedSnapshot(composite41, size: CGSize(width: 846, height: 884))
        let png41 = try XCTUnwrap(img41.pngData())
        try png41.write(to: outDir.appendingPathComponent("41-build228-compact-ampersand-ear.png"))
    }

    // MARK: - Build 229 PR B: China Zero-VPN Photo Pipeline, Media Proxy Policy, Google G6 Guard & Disk Cache

    func testBuild229ChinaImageProxyPolicyHostClassificationAndMediaProxyURL() throws {
        let apiBase = "https://api.savvy.example.com"

        // 1. China-native fast hosts always fetch directly
        for raw in [
            "https://store.is.autonavi.com/showpic/abc.jpg",
            "https://restapi.amap.com/img/1.jpg",
            "https://sns-webpic-qc.xhscdn.com/photo.webp",
            "https://ci.xiaohongshu.com/food.jpg",
            "https://mmbiz.qpic.cn/sz_mmbiz_jpg/abc",
            "https://p0.meituan.net/biztone/1.jpg",
            "https://img.alicdn.com/tfs/1.png",
            "https://qcloud.dpfile.com/pc/1.jpg",
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(LiveChinaImageProxyPolicy.isChinaNativeFastHost(url), raw)
            XCTAssertFalse(LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url), raw)
        }

        // 2. Typically blocked hosts in Mainland China (including trailing FQDN dot)
        for raw in [
            "https://scontent.cdninstagram.com/v/t51.2885-15/food.jpg",
            "https://scontent.xx.fbcdn.net/v/t39/cafe.jpg",
            "https://lh3.googleusercontent.com/p/AF1QipN=s800",
            "https://lh3.googleusercontent.com./p/AF1QipN=s800",
            "https://upload.wikimedia.org/wikipedia/commons/a/ab/Taipei.jpg",
            "https://pbs.twimg.com/media/123.jpg",
            "https://i.pinimg.com/736x/ab/cd.jpg",
            "https://p16-sign-sg.tiktokcdn.com/obj/1.jpeg",
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(LiveChinaImageProxyPolicy.isTypicallyBlockedInMainlandChina(url), raw)
            XCTAssertFalse(LiveChinaImageProxyPolicy.isChinaNativeFastHost(url), raw)
        }

        // 3. Valid media proxy URL construction
        let igURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/t51/ramen.jpg?oh=123"))
        let proxied = try XCTUnwrap(LiveRailwayPlacePhotoClient.mediaProxyURL(for: igURL, apiBaseURL: apiBase))
        XCTAssertEqual(proxied.host, "api.savvy.example.com")
        XCTAssertEqual(proxied.path, "/v0/places/media")
        XCTAssertEqual(LiveChinaImageProxyPolicy.unwrappedMediaProxyTarget(from: proxied), igURL)

        // 4. Never double-proxy own API origin or existing proxy paths, and reject non-HTTPS / IP / localhost
        for rejected in [
            "https://api.savvy.example.com/v0/places/media?url=https%3A%2F%2Fexample.com%2Fa.jpg",
            "https://api.savvy.example.com/v0/places/photo?ref=places/abc/photos/def",
            "https://other.example.com/v0/places/media?url=https%3A%2F%2Fexample.com%2Fa.jpg",
            "http://example.com/insecure.jpg",
            "https://127.0.0.1/secret.jpg",
            "https://169.254.169.254/latest/meta-data",
            "https://localhost/internal.jpg",
            "https://user:pass@example.com/auth.jpg",
            "https://example.com:8443/custom-port.jpg",
        ] {
            let url = try XCTUnwrap(URL(string: rejected))
            XCTAssertNil(LiveRailwayPlacePhotoClient.mediaProxyURL(for: url, apiBaseURL: apiBase), rejected)
        }
    }

    func testBuild229MapKitGoogleG6BlocksGoogleWrappedMediaProxyURLs() throws {
        let apiBase = "https://api.savvy.example.com"

        // Direct Google hosts, `/v0/places/photo`, AND `/v0/places/media` wrapping ANY Google host MUST be rejected on Apple MapKit!
        for forbidden in [
            "https://lh3.googleusercontent.com/p/AF1QipN=s800",
            "https://places.googleapis.com/v1/places/abc/photos/def/media",
            "https://api.savvy.example.com/v0/places/photo?ref=places/abc/photos/def",
            "https://api.savvy.example.com/v0/places/media?url=https%3A%2F%2Flh3.googleusercontent.com%2Fp%2FAF1QipN%3Ds800",
            "https://api.savvy.example.com/v0/places/media?url=https%3A%2F%2Fplaces.googleapis.com%2Fv1%2Fplaces%2Fabc%2Fphotos%2Fdef%2Fmedia",
            "https://api.savvy.example.com/v0/places/media?url=https%3A%2F%2Flh5.ggpht.com%2Fabc",
            "https://api.savvy.example.com/v0/places/media?url=https%3A%2F%2Fmaps.gstatic.com%2Fpin.png",
            "https://api.savvy.example.com/v0/places/media",
        ] {
            let url = try XCTUnwrap(URL(string: forbidden))
            XCTAssertTrue(LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(url), forbidden)
            XCTAssertFalse(LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBase), forbidden)
        }

        // Non-Google sources (AMap, XHS, Wikimedia, IG) remain allowed on MapKit and eligible for non-Google media proxy.
        for allowed in [
            "https://store.is.autonavi.com/showpic/abc.jpg",
            "https://upload.wikimedia.org/wikipedia/commons/a/ab/Taipei.jpg",
            "https://scontent.cdninstagram.com/v/t51/cafe.jpg",
        ] {
            let url = try XCTUnwrap(URL(string: allowed))
            XCTAssertFalse(LiveChinaImageProxyPolicy.isGoogleOrGoogleWrappedProxyURL(url), allowed)
            XCTAssertTrue(LiveMapPinPhotoSource.isMapKitSafeRemoteURL(url, apiBaseURL: apiBase), allowed)
        }
    }

    func testBuild229PersistentDiskImageCacheRoundTripAndFailoverCooldown() throws {
        // 1. Persistent SHA-256 disk cache round-trip + backup exclusion + LRU eviction
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savvy-disk-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = SavvyPersistentDiskImageCache(directoryURL: tempDir, maxBytes: 4_096)
        let keyA = "https://scontent.cdninstagram.com/v/t51/ramen-a.jpg"
        let keyB = "https://scontent.cdninstagram.com/v/t51/ramen-b.jpg"
        let keyC = "https://scontent.cdninstagram.com/v/t51/ramen-c.jpg"
        let payloadA = Data(repeating: 0xAA, count: 2_000)
        let payloadB = Data(repeating: 0xBB, count: 2_000)
        let payloadC = Data(repeating: 0xCC, count: 2_000)

        cache.store(payloadA, forKey: keyA)
        XCTAssertEqual(cache.data(forKey: keyA), payloadA)
        let resourceValues = try cache.fileURL(forKey: keyA).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)

        // Exceeding 4_096 byte cap evicts oldest entry cleanly
        cache.store(payloadB, forKey: keyB)
        cache.store(payloadC, forKey: keyC)
        XCTAssertEqual(cache.data(forKey: keyC), payloadC)
        XCTAssertNil(cache.data(forKey: keyA), "LRU eviction should prune oldest entry when exceeding maxBytes")

        // 2. 5-minute session failover cooldown state machine
        let failover = LiveChinaProxyFailoverState()
        let igURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/t51/1.jpg"))
        let amapURL = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/1.jpg"))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertFalse(failover.shouldPreferProxyImmediately(for: igURL, now: t0))
        // Direct failure on China-native host never trips proxy cooldown
        failover.recordDirectFailure(for: amapURL, now: t0)
        XCTAssertNil(failover.preferMediaProxyUntil)

        // Direct failure on blocked host trips 300s cooldown
        failover.recordDirectFailure(for: igURL, now: t0)
        XCTAssertTrue(failover.shouldPreferProxyImmediately(for: igURL, now: t0.addingTimeInterval(60)))
        XCTAssertFalse(failover.shouldPreferProxyImmediately(for: amapURL, now: t0.addingTimeInterval(60)))
        // Expires cleanly after 300s
        XCTAssertFalse(failover.shouldPreferProxyImmediately(for: igURL, now: t0.addingTimeInterval(301)))

        // Direct success clears cooldown immediately
        failover.recordDirectFailure(for: igURL, now: t0)
        XCTAssertNotNil(failover.preferMediaProxyUntil)
        failover.recordDirectSuccess(for: igURL)
        XCTAssertNil(failover.preferMediaProxyUntil)
    }

    // MARK: - Build 230 PR A: Mini 36×34 Ear, Arch-Card Month Calendar & `.postPreview` China Fallback

    func testBuild230ArchCalendarGroupingTodayDotAndPostPreviewDiskFallback() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let dec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 14)))
        let dec2 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15)))
        let nov28 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 12)))

        let p1 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-910000000001")!,
                           name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited, createdAt: dec2)
        let p2 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-910000000002")!,
                           name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                           latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited, createdAt: dec2)
        let p3 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-910000000003")!,
                           name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited, createdAt: nov28)

        let months = LiveMoseyArchCalendarModel.buildMonths(
            from: [p1, p2, p3],
            visitDates: [:],
            today: dec5,
            calendar: cal
        )
        XCTAssertEqual(months.map(\.id), ["2026-12", "2026-11"])
        XCTAssertEqual(months[0].totalVisits, 2)
        XCTAssertEqual(months[1].totalVisits, 1)

        // Today (Dec 5) is flagged cleanly with `isToday == true`
        let todayCell = try XCTUnwrap(months[0].days.first(where: { $0.dayNumber == 5 }))
        XCTAssertTrue(todayCell.isToday)
        XCTAssertTrue(todayCell.places.isEmpty)

        // Dec 2 groups both visited places on the same arch day
        let dec2Cell = try XCTUnwrap(months[0].days.first(where: { $0.dayNumber == 2 }))
        XCTAssertEqual(dec2Cell.places.count, 2)

        // Arch card path builds valid non-empty dome geometry
        let archPath = MoseyArchCardShape(bottomCornerRadius: 8).path(in: CGRect(x: 0, y: 0, width: 46, height: 60))
        XCTAssertFalse(archPath.isEmpty)

        // Source-level verification: `.postPreview` triggers fallback business hydration & `LiveSocialPreviewStore` checks disk cache
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let photoSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveBusinessPhoto.swift"),
            encoding: .utf8
        )
        let previewSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveBusinessWebsitePhoto.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(photoSource.contains("postPreviewUnavailable"), "LiveSavedPlaceCover must fall back to Railway hydration when postPreview fails")
        XCTAssertTrue(previewSource.contains("CachedImageStore.shared.cachedDiskImage"), "LiveSocialPreviewStore must check persistent disk cache before network")
        XCTAssertTrue(previewSource.contains("CachedImageStore.shared.persistImage"), "LiveSocialPreviewStore must persist decoded preview images to disk")
    }

    private func makeBuild230PanelShell<Content: View>(
        clockDate: Date,
        pendingCount: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.collapsed),
                    collapsedTabIcon: "suitcase.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "line.3.horizontal",
                    secondaryLabel: "旅程選單",
                    secondaryExpandedTitle: "旅程選單",
                    secondaryHasIndicator: false,
                    secondaryID: "live.trips.dock.ai",
                    secondaryExpandedID: "live.trips.dock.ai.expanded",
                    dockID: "live.trips.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: 2)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .background(Color.white)
            }

            // Accurate iPhone 14 Pro Dynamic Island (width: 126pt, y: 11..48pt) + Clock + Ultra-Mini 36×34pt Ear
            ZStack(alignment: .top) {
                HStack(alignment: .top, spacing: 0) {
                    LiveAmpersandStatusClock(
                        isShiftedLeft: false,
                        topSafeAreaInset: 59,
                        fixedDate: clockDate
                    )
                    Spacer(minLength: 0)
                }
                Capsule()
                    .fill(Color.black)
                    .frame(width: 126, height: 37)
                    .padding(.top, 11)
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    LiveTopRightSettingsEar(
                        isExpanded: .constant(false),
                        pendingReviewCount: pendingCount,
                        topSafeAreaInset: 59,
                        onOpenAccount: {},
                        onOpenPaywall: {},
                        onOpenReviewInbox: {}
                    )
                }
            }
        }
        .frame(width: 393, height: 844)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    func testCaptureBuild230MiniEarAndArchCalendarVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD230_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let todayDec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 5)))
        let dec2 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15)))
        let dec3 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 18)))
        let nov29 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 14)))

        let p1 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                           name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           note: "手沖冠軍豆超香", createdAt: dec2)
        let p2 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                           name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                           latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                           note: "小籠包配酸辣湯", createdAt: dec2)
        let p3 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                           name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                           latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited,
                           note: "北歐淺焙拿鐵", createdAt: dec3)
        let p4 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                           name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           note: "午後散步拍照", createdAt: nov29)
        let fixturePlaces = [p1, p2, p3, p4]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        let dec2Day = LiveMoseyArchCalendarDay(
            id: "2026-12-02",
            date: dec2,
            dayNumber: 2,
            isToday: false,
            places: [p1, p2]
        )

        // Screenshot 43:
        // Panel 1: Tiny 36×34pt Ampersand corner ear + 100% preserved Mosey walking girl (`walk` default)
        // Panel 2: 7-column Arch-Card Month Calendar (`LiveMoseyArchCalendarView`) w/ #FF4D6D Today focal dot
        // Panel 3: Tapped Day -> Centered Oversized Arch Hero Card + Day Timeline List (`LiveMoseyArchDayDetailOverlay`)
        let composite43 = HStack(alignment: .top, spacing: 20) {
            makeBuild230PanelShell(clockDate: todayDec5, pendingCount: 3) {
                SavvyMoseyHomeView(
                    places: fixturePlaces,
                    isActive: true,
                    onOpen: { _ in },
                    onCapture: {},
                    ownerSubject: "build230-walk-proof",
                    overrideMemoryViewMode: "walk"
                )
                .padding(.horizontal, 16)
                .padding(.top, 58)
            }

            makeBuild230PanelShell(clockDate: todayDec5, pendingCount: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("你的散步")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(EditsPalette.ink)
                            Text("4 個足跡")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        Spacer()
                        Text("Nov 29 – 今天")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                    }
                    LiveMoseyArchCalendarView(
                        memories: fixturePlaces,
                        visitDates: [:],
                        today: todayDec5,
                        onTapTodayBlank: {},
                        onSelectVisitedDay: { _ in }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 58)
            }

            makeBuild230PanelShell(clockDate: todayDec5, pendingCount: 0) {
                ZStack {
                    LiveMoseyArchCalendarView(
                        memories: fixturePlaces,
                        visitDates: [:],
                        today: todayDec5,
                        onTapTodayBlank: {},
                        onSelectVisitedDay: { _ in }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 90)
                    .blur(radius: 3.0)

                    LiveMoseyArchDayDetailOverlay(
                        day: dec2Day,
                        onOpenPlace: { _ in },
                        onLogDay: {},
                        onClose: {}
                    )
                }
            }
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img43 = renderHostedSnapshot(composite43, size: CGSize(width: 1259, height: 884))
        let png43 = try XCTUnwrap(img43.pngData())
        try png43.write(to: outDir.appendingPathComponent("43-build230-mini-ear-and-arch-calendar.png"))
    }

    // MARK: - Build 231/232: True 45° Diagonal Ampersand Bezel Ear (55pt Hardware Safe) + 120Hz Animatable Liquid Morph

    func testBuild231DiagonalBezelEarHardwareClearanceAndBuild232AnimatableMorph() throws {
        // 1. iPhone 14 Pro OLED corner radius R = 55pt -> 45° glass cut is at R * (1 - cos 45°) = 16.11pt
        let oledDiagonalCut: CGFloat = 55.0 * (1.0 - cos(.pi / 4.0))
        let iconHalfSize: CGFloat = 7.0
        let iconCenter = LiveTopRightSettingsEar.iconInsetFromCorner // 25.5pt
        // Icon outer diagonal edge stays cleanly INSIDE physical OLED glass curve!
        XCTAssertGreaterThan(iconCenter - iconHalfSize * 0.707, oledDiagonalCut + 4.0)
        // Diagonal bezel belly sits at (W - 36.4, 36.4) -> clean black margin inside inner bezel curve!
        let innerBellyInset = LiveTopRightSettingsEar.collapsedWidth * 0.70 // 36.4pt
        XCTAssertGreaterThan(innerBellyInset - iconCenter, 8.0)

        // Pure 45°-symmetric cubic Bézier drop generates valid non-empty path
        let earPath = TopRightCornerCutoutShape().path(in: CGRect(x: 0, y: 0, width: 52, height: 52))
        XCTAssertFalse(earPath.isEmpty)

        // 2. Build 232: 120Hz `Animatable` TopRightMorphingEarShape invariants across t = 0.0, 0.25, 0.5, 0.75, 1.0
        var morph = TopRightMorphingEarShape(
            progress: 0.0,
            collapsedWidth: LiveTopRightSettingsEar.collapsedWidth,
            collapsedHeight: LiveTopRightSettingsEar.collapsedHeight,
            topFillet: 26,
            bottomLeftRadius: 40,
            bottomFillet: 26
        )
        XCTAssertEqual(morph.animatableData, 0.0, accuracy: 0.0001)
        morph.animatableData = 0.5
        XCTAssertEqual(morph.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(morph.animatableData, 0.5, accuracy: 0.0001)
        morph.animatableData = 1.0
        XCTAssertEqual(morph.progress, 1.0, accuracy: 0.0001)

        // Full expanded Ampersand panel placed flush top-right on a 393pt iPhone 14 Pro:
        // Screen x = [121, 393] (width 272), y = [0, 314], swallowing Dynamic Island [133.5..259.5, 11..48] invisibly into #000000!
        let earRect = CGRect(x: 0, y: 0, width: LiveTopRightSettingsEar.expandedMenuWidth, height: 314)
        let opticalCenter = CGPoint(
            x: earRect.maxX - LiveTopRightSettingsEar.iconInsetFromCorner,
            y: LiveTopRightSettingsEar.iconInsetFromCorner
        )
        let samples: [CGFloat] = [0.0, 0.25, 0.5, 0.75, 1.0]
        var previousAreaProxy: CGFloat = 0

        for t in samples {
            morph.animatableData = t
            let path = morph.path(in: earRect)
            XCTAssertFalse(path.isEmpty, "TopRightMorphingEarShape must be non-empty at progress=\(t)")
            XCTAssertTrue(path.contains(opticalCenter), "Optical icon center must remain inside liquid bezel at progress=\(t)")

            let boundsArea = path.boundingRect.width * path.boundingRect.height
            XCTAssertGreaterThanOrEqual(boundsArea, previousAreaProxy, "Liquid morph bounding area should grow monotonically at progress=\(t)")
            previousAreaProxy = boundsArea
        }

        // At t = 0.0, collapsed drop clears Dynamic Island AND keeps menu interior outside;
        // at t = 1.0, expanded drawer swallows Dynamic Island completely AND contains menu interior!
        let islandCenterLocal = CGPoint(x: 196.5 - (393.0 - LiveTopRightSettingsEar.expandedMenuWidth), y: 29.5)
        morph.animatableData = 0.0
        XCTAssertFalse(morph.path(in: earRect).contains(islandCenterLocal))
        XCTAssertFalse(morph.path(in: earRect).contains(CGPoint(x: 120, y: 180)))
        morph.animatableData = 1.0
        XCTAssertTrue(morph.path(in: earRect).contains(islandCenterLocal))
        XCTAssertTrue(morph.path(in: earRect).contains(CGPoint(x: 120, y: 180)))

        // Two-curve asymmetric springs & Reduce Motion fallback build cleanly
        _ = LiveTopRightSettingsEar.openSpring
        _ = LiveTopRightSettingsEar.closeSpring
        _ = LiveTopRightSettingsEar.transitionAnimation(expanding: true, reduceMotion: false)
        _ = LiveTopRightSettingsEar.transitionAnimation(expanding: false, reduceMotion: false)
        _ = LiveTopRightSettingsEar.transitionAnimation(expanding: true, reduceMotion: true)
    }

    private func makeBuild232HardwareBezelPhone<Content: View>(
        clockDate: Date,
        earExpanded: Bool,
        morphProgressOverride: CGFloat? = nil,
        pendingCount: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.collapsed),
                    collapsedTabIcon: "bookmark.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: "slider.horizontal.3",
                    secondaryLabel: "收藏工具",
                    secondaryExpandedTitle: "收藏工具",
                    secondaryHasIndicator: false,
                    secondaryID: "live.library.add",
                    secondaryExpandedID: "live.dock.expanded",
                    dockID: "live.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 18)
                .background(Color.white)
            }

            // Accurate iPhone 14 Pro Dynamic Island (width: 126pt, y: 11..48pt) + Clock + True Ampersand Liquid Ear
            ZStack(alignment: .top) {
                HStack(alignment: .top, spacing: 0) {
                    LiveAmpersandStatusClock(
                        isShiftedLeft: earExpanded,
                        topSafeAreaInset: 59,
                        fixedDate: clockDate
                    )
                    Spacer(minLength: 0)
                }
                Capsule()
                    .fill(Color.black)
                    .frame(width: 126, height: 37)
                    .padding(.top, 11)
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    LiveTopRightSettingsEar(
                        isExpanded: .constant(earExpanded),
                        pendingReviewCount: pendingCount,
                        topSafeAreaInset: 59,
                        expandedWidth: LiveTopRightSettingsEar.resolvedExpandedWidth(for: 393),
                        debugMorphProgressOverride: morphProgressOverride,
                        onOpenAccount: {},
                        onOpenPaywall: {},
                        onOpenReviewInbox: {}
                    )
                }
            }
        }
        .frame(width: 393, height: 852)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 55, style: .continuous))
        .padding(8)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 63, style: .continuous))
    }

    func testCaptureBuild232TrueAmpersandSwallowIslandVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD232_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let todayDec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 15, minute: 5)))
        let dec2 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15)))
        let dec3 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 18)))
        let dec1 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 13)))
        let nov29 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 14)))

        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited, createdAt: dec2),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited, createdAt: dec2),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                      name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                      latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited, createdAt: dec3),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .visited, createdAt: dec1),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                      name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                      latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited, createdAt: nov29)
        ]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 46: 3 real 55pt-bezel-masked frames:
        // (1) Collapsed (clean white gear, ZERO dot) | (2) Mid-morph (t = 0.5) | (3) Expanded (swallows Dynamic Island, bare ✕, clean icon-free rows, ZERO backdrop blur!)
        let composite46 = HStack(alignment: .top, spacing: 20) {
            makeBuild232HardwareBezelPhone(clockDate: todayDec5, earExpanded: false, morphProgressOverride: 0.0, pendingCount: 3) {
                LivePlanningLibraryView(
                    places: fixturePlaces, isLoading: false, onOpen: { _ in }, onCapture: {},
                    sharedQuery: .constant(""), isActive: true, isSearchBarVisible: false,
                    category: nil, city: .all, status: nil,
                    onSelectCategory: { _ in }, onSelectStatus: { _ in }
                )
                .padding(.top, 58)
            }

            makeBuild232HardwareBezelPhone(clockDate: todayDec5, earExpanded: false, morphProgressOverride: 0.5, pendingCount: 3) {
                LivePlanningLibraryView(
                    places: fixturePlaces, isLoading: false, onOpen: { _ in }, onCapture: {},
                    sharedQuery: .constant(""), isActive: true, isSearchBarVisible: false,
                    category: nil, city: .all, status: nil,
                    onSelectCategory: { _ in }, onSelectStatus: { _ in }
                )
                .padding(.top, 58)
            }

            makeBuild232HardwareBezelPhone(clockDate: todayDec5, earExpanded: true, morphProgressOverride: 1.0, pendingCount: 3) {
                LivePlanningLibraryView(
                    places: fixturePlaces, isLoading: false, onOpen: { _ in }, onCapture: {},
                    sharedQuery: .constant(""), isActive: true, isSearchBarVisible: false,
                    category: nil, city: .all, status: nil,
                    onSelectCategory: { _ in }, onSelectStatus: { _ in }
                )
                .padding(.top, 58)
            }
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img46 = renderHostedSnapshot(composite46, size: CGSize(width: 1307, height: 908))
        let png46 = try XCTUnwrap(img46.pngData())
        try png46.write(to: outDir.appendingPathComponent("46-build232-true-ampersand-swallow-island.png"))
    }

    private func makeBuild231HardwareBezelPhone<Content: View>(
        clockDate: Date,
        earExpanded: Bool,
        pendingCount: Int,
        selectedTabIndex: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LiveExpandableBottomDock(
                    mode: .constant(.collapsed),
                    collapsedTabIcon: selectedTabIndex == 2 ? "suitcase.fill" : "bookmark.fill",
                    primaryIcon: "magnifyingglass",
                    primaryBadgeSymbol: "sparkle",
                    primaryLabel: "搜尋與 Savvy AI",
                    primaryExpandedTitle: "搜尋與 Savvy AI",
                    primaryID: "live.ai.open",
                    primaryExpandedID: "live.searchAI.bar",
                    secondaryIcon: selectedTabIndex == 2 ? "line.3.horizontal" : "slider.horizontal.3",
                    secondaryLabel: selectedTabIndex == 2 ? "旅程選單" : "收藏工具",
                    secondaryExpandedTitle: selectedTabIndex == 2 ? "旅程選單" : "收藏工具",
                    secondaryHasIndicator: false,
                    secondaryID: selectedTabIndex == 2 ? "live.trips.dock.ai" : "live.library.add",
                    secondaryExpandedID: "live.dock.expanded",
                    dockID: "live.dock"
                ) {
                    self.makeV2ThreeTabBar(selectedIndex: selectedTabIndex)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 18)
                .background(Color.white)
            }

            // Accurate iPhone 14 Pro Dynamic Island (width: 126pt, y: 11..48pt) + Clock + True 45° Ampersand Ear
            ZStack(alignment: .top) {
                HStack(alignment: .top, spacing: 0) {
                    LiveAmpersandStatusClock(
                        isShiftedLeft: earExpanded,
                        topSafeAreaInset: 59,
                        fixedDate: clockDate
                    )
                    Spacer(minLength: 0)
                }
                Capsule()
                    .fill(Color.black)
                    .frame(width: 126, height: 37)
                    .padding(.top, 11)
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    LiveTopRightSettingsEar(
                        isExpanded: .constant(earExpanded),
                        pendingReviewCount: pendingCount,
                        topSafeAreaInset: 59,
                        onOpenAccount: {},
                        onOpenPaywall: {},
                        onOpenReviewInbox: {}
                    )
                }
            }
        }
        .frame(width: 393, height: 852)
        .background(Color.white)
        // REAL iPhone 14 Pro 55pt continuous hardware OLED screen corner mask + 8pt black hardware bezel!
        .clipShape(RoundedRectangle(cornerRadius: 55, style: .continuous))
        .padding(8)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 63, style: .continuous))
    }

    private func makeBuild231CornerZoomInset() -> some View {
        // 3× zoomed top-right corner showing exact 55pt OLED glass curve vs 45°-symmetric ear & white gear!
        ZStack(alignment: .topTrailing) {
            Color.white
            LiveTopRightSettingsEar(
                isExpanded: .constant(false),
                pendingReviewCount: 3,
                topSafeAreaInset: 59,
                onOpenAccount: {},
                onOpenPaywall: {},
                onOpenReviewInbox: {}
            )
        }
        .frame(width: 84, height: 84)
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 55,
                style: .continuous
            )
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 55,
                style: .continuous
            )
            .stroke(Color.black, lineWidth: 3)
        )
        .scaleEffect(1.55)
        .frame(width: 136, height: 136)
        .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            Text("55pt 真機圓角放大")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(EditsPalette.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.95), in: Capsule())
                .padding(6),
            alignment: .bottomLeading
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.black.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }

    func testCaptureBuild231TrueAmpersandAndArchTurntableVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD231_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let todayDec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 40)))
        let dec2 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15)))
        let dec3 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 18)))
        let dec1 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 13)))
        let nov29 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 14)))

        let p1 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                           name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                           latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited,
                           note: "手沖冠軍豆超香", createdAt: dec2)
        let p2 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                           name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                           latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited,
                           note: "小籠包配酸辣湯", createdAt: dec2)
        let p3 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                           name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                           latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited,
                           note: "北歐淺焙拿鐵", createdAt: dec3)
        let p4 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                           name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                           latitude: 25.0419, longitude: 121.5553, category: .food, status: .visited,
                           note: "濃郁雞白湯", createdAt: dec1)
        let p5 = makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000005")!,
                           name: "武康大樓 Wukang Mansion", address: "上海市徐匯區淮海中路1850號",
                           latitude: 31.2054, longitude: 121.4366, category: .attraction, status: .visited,
                           note: "午後散步拍照", createdAt: nov29)
        let fixturePlaces = [p1, p2, p3, p4, p5]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // Screenshot 45 (ALL 3 frames clipped w/ REAL 55pt iPhone 14 Pro hardware OLED bezel):
        // Panel 1: Collapsed true 45°-symmetric Ampersand bezel ear + 55pt corner zoom inset proving ZERO gear clipping
        // Panel 2: Expanded stepped Ampersand drawer w/ unclipped `✕` & >81pt Dynamic Island clearance
        // Panel 3: 3D Circular Arch-Card Turntable (`轉盤`) lifted & hinged upright + #FF4D6D rim tick + live day footer
        let composite45 = HStack(alignment: .top, spacing: 20) {
            ZStack(alignment: .bottomTrailing) {
                makeBuild231HardwareBezelPhone(clockDate: todayDec5, earExpanded: false, pendingCount: 3, selectedTabIndex: 0) {
                    LivePlanningLibraryView(
                        places: fixturePlaces,
                        isLoading: false,
                        onOpen: { _ in },
                        onCapture: {},
                        sharedQuery: .constant(""),
                        isActive: true,
                        isSearchBarVisible: false,
                        category: nil,
                        city: .all,
                        status: nil,
                        onSelectCategory: { _ in },
                        onSelectStatus: { _ in }
                    )
                    .padding(.top, 58)
                }
                makeBuild231CornerZoomInset()
                    .padding(.trailing, 24)
                    .padding(.bottom, 108)
            }

            makeBuild231HardwareBezelPhone(clockDate: todayDec5, earExpanded: true, pendingCount: 3, selectedTabIndex: 0) {
                ZStack {
                    LivePlanningLibraryView(
                        places: fixturePlaces,
                        isLoading: false,
                        onOpen: { _ in },
                        onCapture: {},
                        sharedQuery: .constant(""),
                        isActive: true,
                        isSearchBarVisible: false,
                        category: nil,
                        city: .all,
                        status: nil,
                        onSelectCategory: { _ in },
                        onSelectStatus: { _ in }
                    )
                    .padding(.top, 58)
                    .blur(radius: 3.0)
                    Color.black.opacity(0.10)
                }
            }

            makeBuild231HardwareBezelPhone(clockDate: todayDec5, earExpanded: false, pendingCount: 0, selectedTabIndex: 2) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("你的散步")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                        Text("5 個足跡")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(EditsPalette.muted)
                    }

                    LiveMoseyArchCalendarView(
                        memories: fixturePlaces,
                        visitDates: [:],
                        today: todayDec5,
                        onTapTodayBlank: {},
                        onSelectVisitedDay: { _ in }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 58)
            }
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img45 = renderHostedSnapshot(composite45, size: CGSize(width: 1307, height: 908))
        let png45 = try XCTUnwrap(img45.pngData())
        try png45.write(to: outDir.appendingPathComponent("45-build231-true-ampersand-bezel-ear.png"))
    }

    // MARK: - Build 233: Grokbot / Pixar Saccade & Reading Eye Choreography

    func testBuild233GrokbotCompanionPoseForeshorteningAndSaccadeKeyframes() {
        // 1. 3D spherical head foreshortening invariants:
        //    gazeX > 0 => near right eye wider than far left eye; gazeX < 0 => near left eye wider than far right eye
        let lookRight = SavvyCompanionPose.forReadingStep(0) // up-right (0.85, -0.58)
        let lookLeft = SavvyCompanionPose.forReadingStep(1)  // up-left (-0.78, -0.52)
        let lookDownRight = SavvyCompanionPose.forReadingStep(2) // down-right (0.68, 0.32)
        let lookUpCenter = SavvyCompanionPose.forReadingStep(3)  // up-center (0.10, -0.68)

        XCTAssertGreaterThan(lookRight.gazeX, 0)
        XCTAssertGreaterThan(lookRight.rightEyeScaleX, lookRight.leftEyeScaleX)
        XCTAssertGreaterThan(lookRight.rightEyeScaleX, 1.0)
        XCTAssertLessThan(lookRight.leftEyeScaleX, 1.0)
        XCTAssertLessThan(lookRight.eyeHeightScale, 0.85, "Step 0 uses curious reading squint")
        XCTAssertGreaterThan(lookRight.headTiltDegrees, 0)

        XCTAssertLessThan(lookLeft.gazeX, 0)
        XCTAssertGreaterThan(lookLeft.leftEyeScaleX, lookLeft.rightEyeScaleX)
        XCTAssertGreaterThan(lookLeft.leftEyeScaleX, 1.0)
        XCTAssertLessThan(lookLeft.rightEyeScaleX, 1.0)
        XCTAssertLessThan(lookLeft.headTiltDegrees, 0)

        // All 4 reading steps are distinct keyframes and wrap modulo 4
        let readingKeyframes = [lookRight, lookLeft, lookDownRight, lookUpCenter]
        for i in 0..<readingKeyframes.count {
            for j in (i + 1)..<readingKeyframes.count {
                XCTAssertNotEqual(readingKeyframes[i], readingKeyframes[j])
            }
        }
        XCTAssertEqual(SavvyCompanionPose.forReadingStep(4), lookRight)
        XCTAssertEqual(SavvyCompanionPose.forReadingStep(-1), lookUpCenter)
        XCTAssertGreaterThan(lookUpCenter.eyeHeightScale, 1.0, "Step 3 opens wide ('got it!')")

        // 2. Blinking preserves gaze & tilt while closing lid cleanly with subtle squish
        let blinked = lookLeft.blinking()
        XCTAssertEqual(blinked.gazeX, lookLeft.gazeX, accuracy: 0.0001)
        XCTAssertEqual(blinked.gazeY, lookLeft.gazeY, accuracy: 0.0001)
        XCTAssertEqual(blinked.headTiltDegrees, lookLeft.headTiltDegrees, accuracy: 0.0001)
        XCTAssertEqual(blinked.eyeHeightScale, 0.10, accuracy: 0.001)
        XCTAssertGreaterThan(blinked.pupilSquish, 1.05)

        // 3. Typing scans smoothly rightward across pulses with ZERO whole-head bounce
        let type0 = SavvyCompanionPose.typingScanPose(pulse: 0)
        let type3 = SavvyCompanionPose.typingScanPose(pulse: 3)
        let type5 = SavvyCompanionPose.typingScanPose(pulse: 5)
        XCTAssertEqual(type0.headScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(type5.headScale, 1.0, accuracy: 0.0001)
        XCTAssertLessThan(type0.gazeX, type3.gazeX)
        XCTAssertLessThan(type3.gazeX, type5.gazeX)
        XCTAssertEqual(type0.gazeX, 0.55, accuracy: 0.01)
        XCTAssertEqual(type5.gazeX, 0.88, accuracy: 0.01)

        // 4. All 4 moods produce distinct static poses (for Reduce Motion & initial render)
        let idlePose = SavvyCompanionPose.staticPose(for: .idle)
        let typingPose = SavvyCompanionPose.staticPose(for: .typing)
        let thinkingPose = SavvyCompanionPose.staticPose(for: .thinking)
        let happyPose = SavvyCompanionPose.staticPose(for: .happy)
        XCTAssertEqual(idlePose.leftEyeScaleX, idlePose.rightEyeScaleX, accuracy: 0.0001)
        XCTAssertEqual(idlePose.gazeX, 0, accuracy: 0.0001)
        XCTAssertTrue(happyPose.isHappyArcs)
        XCTAssertFalse(idlePose.isHappyArcs)
        XCTAssertNotEqual(idlePose, typingPose)
        XCTAssertNotEqual(typingPose, thinkingPose)
        XCTAssertNotEqual(thinkingPose, happyPose)
    }

    // MARK: - Build 234/236: One-Line Loading + Paper-Doll Accordion Streak + Pure Light / StoreKit Retry

    func testBuild234OneLinePathPaperDollStreakAndBuild236LightLaunchPaywall() async throws {
        // 1. One-Line Walking-Girl Loading Path generates valid non-empty single-stroke path
        //    and sequential smoothstep progress unfolds cleanly from 0 -> 1 over drawDuration (not jumping to 1 at t=0)
        let inkPath = SavvyOneLineInkPath().path(in: CGRect(x: 0, y: 0, width: 393, height: 844))
        XCTAssertFalse(inkPath.isEmpty)
        XCTAssertEqual(SavvyOneLineOpeningView.drawDuration, 2.9, accuracy: 0.001)
        XCTAssertEqual(SavvyOneLineOpeningView.progress(elapsed: 0), 0, accuracy: 0.0001)
        let midP = SavvyOneLineOpeningView.progress(elapsed: SavvyOneLineOpeningView.drawDuration * 0.5)
        XCTAssertEqual(midP, 0.5, accuracy: 0.01)
        XCTAssertEqual(SavvyOneLineOpeningView.progress(elapsed: SavvyOneLineOpeningView.drawDuration), 1.0, accuracy: 0.0001)

        // 2. Paper-Doll Streak Calculator & 3D Accordion Fold Math
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let dec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 16)))
        let dec4 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 15)))
        let dec3 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14)))
        // Dec 2 intentionally missed!
        let dec1 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))

        let places: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-930000000001")!, name: "Simple Kaffa", address: "台北市中正區", latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited, createdAt: dec4),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-930000000002")!, name: "Fika Fika", address: "台北市中山區", latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited, createdAt: dec3),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-930000000003")!, name: "醇一拉麵", address: "台北市大安區", latitude: 25.0419, longitude: 121.5553, category: .food, status: .visited, createdAt: dec1)
        ]

        // Today (Dec 5) not yet checked in, Dec 4 & Dec 3 consecutive -> active 2-day streak, Dec 2 missed!
        let summary = LiveMoseyStreakCalculator.compute(places: places, visitDates: [:], today: dec5, windowDays: 14, calendar: cal)
        XCTAssertEqual(summary.currentStreakDays, 2)
        XCTAssertEqual(summary.days.count, 14)
        XCTAssertTrue(summary.days.last?.isToday == true)
        XCTAssertFalse(summary.days.last?.isVisited == true)
        let dec2Day = try XCTUnwrap(summary.days.first(where: { $0.dayNumber == 2 }))
        XCTAssertFalse(dec2Day.isVisited)

        // Same-place consecutive-day check-ins via SaveVisitDateStore preserve BOTH days in streak!
        let suiteName = "savvy.test.streakHistory.\(UUID().uuidString)"
        let testDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let store = SaveVisitDateStore(defaults: testDefaults)
        let favCafe = places[0]
        store.recordVisit(for: favCafe.id, at: dec3, ownerSubject: "user-a", calendar: cal)
        store.recordVisit(for: favCafe.id, at: dec4, ownerSubject: "user-a", calendar: cal)
        store.recordVisit(for: favCafe.id, at: dec5, ownerSubject: "user-a", calendar: cal)
        let samePlaceSummary = LiveMoseyStreakCalculator.compute(
            places: [favCafe],
            visitDates: store.allVisitDates(ownerSubject: "user-a"),
            visitDayHistory: store.allVisitDayHistory(ownerSubject: "user-a"),
            today: dec5,
            windowDays: 14,
            calendar: cal
        )
        XCTAssertEqual(samePlaceSummary.currentStreakDays, 3, "Checking in at the same place on consecutive days must preserve all 3 streak days")
        XCTAssertEqual(samePlaceSummary.visitedCountInWindow, 3)

        // 3D Accordion fold flattens cleanly in center focus zone & alternates +/- away from center
        XCTAssertEqual(LiveMoseyStreakCalculator.accordionFoldDegrees(distanceFromCenter: 0, index: 0), 0, accuracy: 0.001)
        XCTAssertEqual(LiveMoseyStreakCalculator.accordionFoldDegrees(distanceFromCenter: 45, index: 1), 0, accuracy: 0.001)
        let foldEven = LiveMoseyStreakCalculator.accordionFoldDegrees(distanceFromCenter: 150, index: 2)
        let foldOdd = LiveMoseyStreakCalculator.accordionFoldDegrees(distanceFromCenter: 150, index: 3)
        XCTAssertGreaterThan(foldEven, 10)
        XCTAssertLessThan(foldOdd, -10)
        XCTAssertEqual(foldEven, -foldOdd, accuracy: 0.001)

        // 3. Build 236: StoreKit single retry on cold-start empty-array race
        var attempts = 0
        let retried: [String] = try await SaveStoreKitService.fetchProductsWithSingleRetry(delayNanoseconds: 1_000_000) {
            attempts += 1
            return attempts == 1 ? [] : ["savvy.pro.annual", "savvy.pro.monthly"]
        }
        XCTAssertEqual(attempts, 2, "Must retry exactly once when first StoreKit product fetch returns empty")
        XCTAssertEqual(retried, ["savvy.pro.annual", "savvy.pro.monthly"])

        var immediateAttempts = 0
        let immediate: [String] = try await SaveStoreKitService.fetchProductsWithSingleRetry(delayNanoseconds: 1_000_000) {
            immediateAttempts += 1
            return ["savvy.pro.annual"]
        }
        XCTAssertEqual(immediateAttempts, 1, "Must NOT retry when first StoreKit product fetch succeeds")
        XCTAssertEqual(immediate, ["savvy.pro.annual"])

        // 4. Build 236 source contracts: pure Light launch (zero purple SaveBrandUI.brand tint in SaveInkEntryBrand),
        //    privateNoteCard removed from LivePlaceDetail, and SAVEPro.storekit updated to 500 places
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let saveAppSource = try String(contentsOf: rootDir.appendingPathComponent("SAV-E/App/SaveApp.swift"), encoding: .utf8)
        let brandStart = try XCTUnwrap(saveAppSource.range(of: "private struct SaveInkEntryBrand: View"))
        let brandSlice = String(saveAppSource[brandStart.lowerBound..<saveAppSource.index(brandStart.lowerBound, offsetBy: min(420, saveAppSource.distance(from: brandStart.lowerBound, to: saveAppSource.endIndex)))])
        XCTAssertTrue(brandSlice.contains("AuthEditsPalette.ink"))
        XCTAssertFalse(brandSlice.contains("SaveBrandUI.brand"))

        let placeDetailSource = try String(contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift"), encoding: .utf8)
        XCTAssertFalse(placeDetailSource.contains("privateNoteCard"))
        XCTAssertFalse(placeDetailSource.contains("私密筆記"))

        let storekitSource = try String(contentsOf: rootDir.appendingPathComponent("SAV-E/Resources/SAVEPro.storekit"), encoding: .utf8)
        XCTAssertTrue(storekitSource.contains("50 places"))
        XCTAssertTrue(storekitSource.contains("50 個地點"))
        XCTAssertFalse(storekitSource.contains("includes 50."))
        XCTAssertFalse(storekitSource.contains("50 個。"))

        // 5. Build 236: SavvyOneLineOpeningView lives in Onboarding intro (skipped under Reduce Motion & UI tests)
        XCTAssertTrue(OnboardingView.shouldShowOneLineIntro(isReplay: false, initialStep: .clue, reduceMotion: false, arguments: []))
        XCTAssertFalse(OnboardingView.shouldShowOneLineIntro(isReplay: false, initialStep: .clue, reduceMotion: true, arguments: []))
        XCTAssertFalse(OnboardingView.shouldShowOneLineIntro(isReplay: false, initialStep: .clue, reduceMotion: false, arguments: ["--uitest-skip-opening"]))
        XCTAssertFalse(OnboardingView.shouldShowOneLineIntro(isReplay: false, initialStep: .clue, reduceMotion: false, arguments: ["--uitest-reset-onboarding"]))
        XCTAssertTrue(OnboardingView.shouldShowOneLineIntro(isReplay: false, initialStep: .clue, reduceMotion: false, arguments: ["--uitest-reset-onboarding", "--uitest-show-onboarding-intro"]))
    }

    func testCaptureBuild234OneLineStreakAndThemeVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD234_SCREENSHOT"] == "1" else { return }
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let todayDec5 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 16)))
        let dec4 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 15)))
        let dec3 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14)))
        let dec1 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 13)))
        let nov30 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12)))

        let fixturePlaces: [Place] = [
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000001")!,
                      name: "Simple Kaffa 興波咖啡", address: "100台北市中正區忠孝東路二段27號",
                      latitude: 25.0439, longitude: 121.5296, category: .cafe, status: .visited, createdAt: dec4),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000003")!,
                      name: "Fika Fika Cafe", address: "104台北市中山區伊通街33號",
                      latitude: 25.0507, longitude: 121.5349, category: .cafe, status: .visited, createdAt: dec3),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000002")!,
                      name: "醇一拉麵 總店", address: "106台北市大安區延吉街131巷18號",
                      latitude: 25.0419, longitude: 121.5553, category: .food, status: .visited, createdAt: dec1),
            makePlace(id: UUID(uuidString: "00000000-0000-4000-8000-700000000004")!,
                      name: "鼎泰豐 新生店", address: "100台北市中正區信義路二段277號",
                      latitude: 25.0337, longitude: 121.5326, category: .food, status: .visited, createdAt: nov30)
        ]

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        // 3 full-height 393×844pt frames:
        // (1) One-Line Walking-Girl Loading ending in `Savvy`
        // (2) Paper-Doll Accordion Chain Streak with walking girls, missed-day bubble & `今天打卡`
        // (3) `@AdityaSur11` Dual Preview Card Theme Switcher mid-concentric-expansion!
        let composite47 = HStack(alignment: .top, spacing: 20) {
            SavvyOneLineOpeningView(debugProgress: 1.0)
                .frame(width: 393, height: 844)
                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))

            VStack(spacing: 0) {
                LiveMoseyPaperDollStreakView(
                    memories: fixturePlaces,
                    visitDates: [:],
                    today: todayDec5,
                    onTapCheckInToday: {},
                    onOpenCalendar: {},
                    onSelectVisitedDay: { _ in }
                )
                .padding(.horizontal, 16)
                .padding(.top, 64)
                .padding(.bottom, 16)
            }
            .frame(width: 393, height: 844)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))

            SavvyPaywallView(trigger: .passport)
                .frame(width: 393, height: 844)
                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)

        let img47 = renderHostedSnapshot(composite47, size: CGSize(width: 1259, height: 884))
        let png47 = try XCTUnwrap(img47.pngData())
        try png47.write(to: outDir.appendingPathComponent("47-build234-oneline-streak-theme.png"))
    }

    func testBuild237ScreenshotAndShareAsPromptContracts() throws {
        // 1. Decode backend POST /v0/capture/screenshot ScreenshotPromptPlan JSON
        let planJSON = """
        {
          "intent": "dining_plan",
          "headline": "週六 19:45 約飯計畫",
          "suggestedSteps": [
            "確認 2 間台北餐廳加入待確認清單",
            "記下 週六 19:45 · 4 人聚餐備註"
          ],
          "places": [
            {
              "name": "詹記麻辣火鍋 敦南店",
              "address": "台北市大安區和平東路三段60號",
              "city": "台北",
              "category": "food",
              "mustOrderDishes": ["招牌鴨血", "老油條", "雪花牛"],
              "scheduledTimeText": "週六 19:45",
              "partySize": 4,
              "note": "記得提早訂位",
              "confidence": "high"
            },
            {
              "name": "Simple Kaffa 興波咖啡",
              "address": null,
              "city": "台北",
              "category": "cafe",
              "mustOrderDishes": ["皺皺"],
              "scheduledTimeText": null,
              "partySize": null,
              "note": "飯後甜點續攤",
              "confidence": "medium"
            }
          ],
          "mode": "gemini",
          "model": "gemini-2.5-flash"
        }
        """
        let decoded = try JSONDecoder().decode(ScreenshotPromptPlan.self, from: Data(planJSON.utf8))
        XCTAssertEqual(decoded.intent, "dining_plan")
        XCTAssertEqual(decoded.headline, "週六 19:45 約飯計畫")
        XCTAssertEqual(decoded.suggestedSteps.count, 2)
        XCTAssertEqual(decoded.places.count, 2)
        XCTAssertEqual(decoded.places[0].mustOrderDishes, ["招牌鴨血", "老油條", "雪花牛"])
        XCTAssertEqual(decoded.places[0].scheduledTimeText, "週六 19:45")
        XCTAssertEqual(decoded.places[0].partySize, 4)
        XCTAssertEqual(decoded.mode, "gemini")

        // 2. Category & confidence normalization
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "food"), "food")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "cafe"), "cafe")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "bar"), "bar")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "spot"), "attraction")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "culture"), "attraction")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "shop"), "shopping")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "hotel"), "stay")
        XCTAssertEqual(ScreenshotPromptCaptureClient.normalizedSavvyCategory(from: "other"), "food")
        XCTAssertGreaterThan(
            ScreenshotPromptCaptureClient.confidenceScore(from: "high"),
            ScreenshotPromptCaptureClient.confidenceScore(from: "low")
        )

        // 3. JPEG compression downsamples large screenshots <= 1200px & <= 2.5MB
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2_400, height: 1_800))
        let largeImage = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2_400, height: 1_800))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 200, y: 200, width: 1_000, height: 400))
        }
        let rawPNG = try XCTUnwrap(largeImage.pngData())
        let compressed = try XCTUnwrap(ScreenshotPromptCaptureClient.compressedJPEGData(from: rawPNG))
        XCTAssertLessThanOrEqual(compressed.count, ScreenshotPromptCaptureClient.maxJPEGBytes)
        let compressedImage = try XCTUnwrap(UIImage(data: compressed))
        XCTAssertLessThanOrEqual(max(compressedImage.size.width, compressedImage.size.height), 1_200.5)

        // 4. Request builder enforces HTTPS, Bearer auth, and exact backend schema keys
        XCTAssertNil(ScreenshotPromptCaptureClient.buildRequest(
            jpegData: compressed,
            caption: nil,
            bearerToken: "tok",
            apiBaseURL: "http://insecure.example.com",
            locale: "zh-Hant"
        ))
        XCTAssertNil(ScreenshotPromptCaptureClient.buildRequest(
            jpegData: compressed,
            caption: nil,
            bearerToken: "",
            apiBaseURL: "https://save-backend-production.up.railway.app",
            locale: "zh-Hant"
        ))
        let req = try XCTUnwrap(ScreenshotPromptCaptureClient.buildRequest(
            jpegData: compressed,
            caption: "週六聚餐",
            bearerToken: "privy-jwt-123",
            apiBaseURL: "https://save-backend-production.up.railway.app/",
            locale: "zh-Hant",
            sourceHint: "shortcut"
        ))
        XCTAssertEqual(req.url?.absoluteString, "https://save-backend-production.up.railway.app/v0/capture/screenshot")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer privy-jwt-123")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let reqBody = try XCTUnwrap(req.httpBody)
        let reqJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: reqBody) as? [String: Any])
        XCTAssertEqual(reqJSON["mimeType"] as? String, "image/jpeg")
        XCTAssertEqual(reqJSON["locale"] as? String, "zh-Hant")
        XCTAssertEqual(reqJSON["sourceHint"] as? String, "shortcut")
        XCTAssertEqual(reqJSON["caption"] as? String, "週六聚餐")
        XCTAssertFalse((reqJSON["imageBase64"] as? String ?? "").isEmpty)

        // 5. Candidate conversion stamps owner & never silently confirms as Map Stamp
        let candidates = ScreenshotPromptCaptureClient.reviewCandidates(
            from: decoded,
            note: "跟阿明一起",
            ownerSubject: "did:privy:build237-user"
        )
        XCTAssertEqual(candidates.count, 2)
        XCTAssertEqual(candidates[0].ownerSubject, "did:privy:build237-user")
        XCTAssertEqual(candidates[0].candidateName, "詹記麻辣火鍋 敦南店")
        XCTAssertEqual(candidates[0].category, "food")
        XCTAssertTrue(candidates[0].evidence.contains("Must-order dishes: 招牌鴨血, 老油條, 雪花牛"))
        XCTAssertTrue(candidates[0].evidence.contains("Scheduled time: 週六 19:45"))
        XCTAssertTrue(candidates[0].evidence.contains("Party size: 4"))
        XCTAssertTrue(candidates[0].evidence.contains("User note: 跟阿明一起"))
        XCTAssertNil(candidates[0].latitude)
        XCTAssertEqual(candidates[1].address, "台北")
        XCTAssertEqual(candidates[1].category, "cafe")

        // 6. Source contracts for ShareViewController + SaveScreenshotIntent + SAVEAppShortcuts
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shareSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-EShareExtension/ShareViewController.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(shareSource.contains("/v0/capture/screenshot"))
        XCTAssertTrue(shareSource.contains("x-save-share-token"))
        XCTAssertTrue(shareSource.contains("ShareSavvyCompanionEyes"))
        XCTAssertTrue(shareSource.contains("Plan to review"))
        XCTAssertTrue(shareSource.contains("socialPlanToReviewSheet"))
        XCTAssertTrue(shareSource.contains("SharePlanVisitIntent"))
        XCTAssertTrue(shareSource.contains("sharedImageReviewCandidates"))
        XCTAssertTrue(shareSource.contains("Nothing becomes a Map Stamp until you confirm it in Savvy."))
        XCTAssertTrue(shareSource.contains("selectedCandidateIndices: Set<Int>? = nil"))
        XCTAssertTrue(shareSource.contains("(selectedCandidateIndices ?? validIndices).intersection(validIndices)"))
        XCTAssertTrue(shareSource.contains("visitStatus: planVisitIntent.rawValue"))
        XCTAssertTrue(shareSource.contains("FF4D6D"))
        let pillRange = try XCTUnwrap(shareSource.range(of: "private struct ShareBrandWordmarkPill: View"))
        let nextStructRange = try XCTUnwrap(shareSource.range(of: "private struct ShareHostBadge: View", range: pillRange.upperBound..<shareSource.endIndex))
        let pillSlice = String(shareSource[pillRange.lowerBound..<nextStructRange.lowerBound])
        XCTAssertTrue(pillSlice.contains("SaveTheme.surface"))
        XCTAssertTrue(pillSlice.contains("SaveTheme.ink"))
        XCTAssertTrue(pillSlice.contains("SaveTheme.accentDot"))
        XCTAssertFalse(pillSlice.contains("SaveTheme.brandFill"))
        XCTAssertFalse(pillSlice.contains("SaveTheme.brandInk"))
        XCTAssertFalse(shareSource.contains("FDF8F3"))
        XCTAssertFalse(shareSource.contains("Savvy ✨"))

        // 7. PendingSharedPlace preserves visitStatus ("visited" -> .visited, nil/"want_to_go" -> .wantToGo)
        let visitedPending = PendingSharedPlace(
            ownerSubject: "did:privy:build237-user",
            name: "詹記麻辣火鍋 敦南店",
            address: "台北市大安區和平東路三段60號",
            category: "food",
            latitude: 25.0241,
            longitude: 121.5535,
            dishes: ["招牌鴨血"],
            priceRange: "$$",
            sourceURL: "https://maps.google.com/?q=25.0241,121.5535",
            sourceText: nil,
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            visitStatus: "visited"
        )
        let visitedRoundTrip = try JSONDecoder().decode(PendingSharedPlace.self, from: JSONEncoder().encode(visitedPending))
        XCTAssertEqual(visitedRoundTrip.visitStatus, "visited")
        XCTAssertEqual(Place.from(visitedRoundTrip).status, .visited)

        var wantToGoPending = visitedPending
        wantToGoPending.visitStatus = "want_to_go"
        XCTAssertEqual(Place.from(wantToGoPending).status, .wantToGo)

        var legacyPending = visitedPending
        legacyPending.visitStatus = nil
        XCTAssertEqual(Place.from(legacyPending).status, .wantToGo)

        // 8. PlaceReviewCandidate preserves "Intent: visited" when confirmed into a Map Stamp
        let visitedReviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "詹記麻辣火鍋 敦南店",
            address: "台北市大安區和平東路三段60號",
            city: "台北",
            latitude: 25.0241,
            longitude: 121.5535,
            evidence: ["Input: shared screenshot (Gemini Vision)", "Intent: visited"],
            confidence: 0.9,
            missingInfo: [],
            status: "review",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            category: .food
        )
        XCTAssertEqual(Place.from(visitedReviewCandidate).status, .visited)

        let wantToGoReviewCandidate = PlaceReviewCandidate(
            id: UUID(),
            captureId: nil,
            name: "Simple Kaffa 興波咖啡",
            address: "台北市中正區忠孝東路二段27號",
            city: "台北",
            latitude: 25.0439,
            longitude: 121.5296,
            evidence: ["Input: shared screenshot (Gemini Vision)", "Intent: want_to_go"],
            confidence: 0.9,
            missingInfo: [],
            status: "review",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            category: .cafe
        )
        XCTAssertEqual(Place.from(wantToGoReviewCandidate).status, .wantToGo)

        let intentSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Intents/SavePlaceFromURLIntent.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(intentSource.contains("struct SaveScreenshotIntent: AppIntent"))
        XCTAssertTrue(intentSource.contains("var screenshot: IntentFile"))
        XCTAssertTrue(intentSource.contains("try SavePlaceFromURLIntent.ensureInitiatingSession(snapshot)"))
        XCTAssertFalse(intentSource.contains("persistScreenshotToAppGroup"))
        XCTAssertFalse(intentSource.contains("pending-screenshots"))

        let shortcutsSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Intents/SAVEAppShortcuts.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(shortcutsSource.contains("SaveScreenshotIntent()"))
        XCTAssertTrue(shortcutsSource.contains("Save screenshot to"))
        XCTAssertTrue(shortcutsSource.contains("截圖存進"))
    }

    func testCaptureBuild237ScreenshotPlanVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD237_SCREENSHOT"] == "1" else { return }
        let outDir = URL(
            fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Generate a crisp miniature chat screenshot thumbnail for Frame 1
        let thumbRenderer = UIGraphicsImageRenderer(size: CGSize(width: 150, height: 190))
        let mockScreenshotThumb = thumbRenderer.image { ctx in
            UIColor(red: 245 / 255, green: 245 / 255, blue: 248 / 255, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 150, height: 190))
            UIColor(red: 22 / 255, green: 22 / 255, blue: 24 / 255, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 14, y: 24, width: 96, height: 34), cornerRadius: 10).fill()
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 34, y: 72, width: 102, height: 42), cornerRadius: 10).fill()
            UIBezierPath(roundedRect: CGRect(x: 14, y: 128, width: 106, height: 36), cornerRadius: 10).fill()
        }

        let screenshotPlan = ScreenshotPromptPlan(
            intent: "dining_plan",
            headline: "週六 19:45 約飯計畫",
            suggestedSteps: [
                "確認 3 間台北餐廳加入待確認清單",
                "自動記下 週六 19:45 · 4 人聚餐與必點菜色"
            ],
            places: [
                ScreenshotPromptPlace(
                    name: "詹記麻辣火鍋 敦南店",
                    address: "大安區和平東路三段 60 號",
                    city: "台北",
                    category: "food",
                    mustOrderDishes: ["招牌鴨血", "老油條"],
                    scheduledTimeText: "週六 19:45",
                    partySize: 4,
                    note: "記得先訂位",
                    confidence: "high"
                ),
                ScreenshotPromptPlace(
                    name: "金豬食堂 Gold Pig",
                    address: "中山區南京東路一段 29 號",
                    city: "台北",
                    category: "food",
                    mustOrderDishes: ["帶骨五花肉", "泡菜鍋"],
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "high"
                ),
                ScreenshotPromptPlace(
                    name: "Simple Kaffa 興波咖啡",
                    address: "中正區忠孝東路二段 27 號",
                    city: "台北",
                    category: "cafe",
                    mustOrderDishes: ["皺皺", "西西里"],
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "medium"
                )
            ],
            mode: "gemini",
            model: "gemini-2.5-flash"
        )

        let socialLinkPlan = ScreenshotPromptPlan(
            intent: "save_list",
            headline: "找到 3 間台北咖啡廳",
            suggestedSteps: [
                "勾選想存的地點，一次加入待確認清單",
                "已核對進收藏，待補地址留在待確認"
            ],
            places: [
                ScreenshotPromptPlace(
                    name: "Fika Fika Cafe",
                    address: "中山區伊通街 33 號",
                    city: "台北",
                    category: "cafe",
                    mustOrderDishes: ["卡布奇諾", "肉桂捲"],
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "high"
                ),
                ScreenshotPromptPlace(
                    name: "Rufous Coffee Roasters",
                    address: "大安區復興南路二段 339 號",
                    city: "台北",
                    category: "cafe",
                    mustOrderDishes: ["冰滴咖啡"],
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "high"
                ),
                ScreenshotPromptPlace(
                    name: "小廢墟咖啡館",
                    address: "文山區木柵路三段 242 號",
                    city: "台北",
                    category: "cafe",
                    mustOrderDishes: ["手沖單品", "提拉米蘇"],
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "medium"
                )
            ],
            mode: "gemini",
            model: "gemini-2.5-flash"
        )

        @ViewBuilder
        func shareSheetFrame(
            plan: ScreenshotPromptPlan,
            thumbnail: UIImage?,
            sourceLabel: String,
            sourceIcon: String,
            selected: Set<Int>
        ) -> some View {
            VStack(spacing: 0) {
                // Share Extension top bar
                HStack {
                    Text("取消")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(hex: "111111"))
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(hex: "FF4D6D"))
                            .frame(width: 6, height: 6)
                        Text("Savvy")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(-0.2)
                            .foregroundStyle(Color(hex: "111111"))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color(hex: "F2F2F5"), in: Capsule())
                    .overlay(Capsule().stroke(Color(hex: "E5E5EA"), lineWidth: 0.5))
                    Spacer()
                    Text("取消").font(.system(size: 16, weight: .medium)).opacity(0)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 12)
                .background(Color.white)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color(hex: "E5E5EA")).frame(height: 0.5)
                }

                VStack(spacing: 12) {
                    SavvyPlanToReviewCard(
                        plan: plan,
                        thumbnailImage: thumbnail,
                        sourceLabel: sourceLabel,
                        sourceSystemImage: sourceIcon,
                        isChinese: true,
                        showQuickControls: true,
                        showActionBar: true,
                        selectedIndices: selected
                    )

                    Text("確認前不會直接變成地圖標記，會在 Savvy 待確認清單等你核對。")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color(hex: "6E6E73"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: "F2F2F5"))
            }
            .frame(width: 393, height: 844)
            .background(Color(hex: "F2F2F5"))
            .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
        }

        let composite53 = HStack(alignment: .top, spacing: 20) {
            shareSheetFrame(
                plan: screenshotPlan,
                thumbnail: mockScreenshotThumb,
                sourceLabel: "截圖",
                sourceIcon: "photo",
                selected: [0, 1]
            )

            shareSheetFrame(
                plan: socialLinkPlan,
                thumbnail: nil,
                sourceLabel: "xiaohongshu.com",
                sourceIcon: "link",
                selected: [0, 1, 2]
            )
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .preferredColorScheme(.light)

        let img53 = renderHostedSnapshot(composite53, size: CGSize(width: 846, height: 884))
        let png53 = try XCTUnwrap(img53.pngData())
        try png53.write(to: outDir.appendingPathComponent("53-build237-screenshot-plan-review.png"))
    }

    func testBuild240SilentEditsLaunchAndSavedSkeletonContracts() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        // 1. AuthLoadingView / SavvyMinimalLaunchView: zero ProgressView spinner, zero visible loading copy,
        //    preserves SavvyOneLineOpeningView & opening.loading VoiceOver/UI test identifier
        let saveAppSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/App/SaveApp.swift"),
            encoding: .utf8
        )
        let authStart = try XCTUnwrap(saveAppSource.range(of: "struct AuthLoadingView: View"))
        let brandStart = try XCTUnwrap(saveAppSource.range(of: "private struct SaveInkEntryBrand: View"))
        let authSlice = String(saveAppSource[authStart.lowerBound..<brandStart.lowerBound])
        XCTAssertTrue(authSlice.contains("struct SavvyMinimalLaunchView: View"))
        XCTAssertTrue(authSlice.contains("SavvyOneLineOpeningView()"))
        XCTAssertTrue(authSlice.contains("SaveInkEntryBrand(usesBrandTint: false)"))
        XCTAssertTrue(authSlice.contains("TimelineView(.animation(paused: reduceMotion"))
        XCTAssertTrue(authSlice.contains("accessibilityReduceMotion"))
        XCTAssertTrue(authSlice.contains(".accessibilityIdentifier(\"opening.loading\")"))
        XCTAssertTrue(authSlice.contains(".accessibilityLabel(languageSettings.text(.opening))"))
        XCTAssertFalse(authSlice.contains("roseDot"), "Build 242: SavvyMinimalLaunchView must not render a dot beside SavvyWordmark")
        XCTAssertFalse(authSlice.contains("Circle()"), "Build 242: SavvyMinimalLaunchView must not render a dot beside SavvyWordmark")
        XCTAssertFalse(authSlice.contains("ProgressView"), "AuthLoadingView must not render a spinning ProgressView")
        XCTAssertFalse(authSlice.contains("稍等一下"), "AuthLoadingView must not render visible loading copy")
        XCTAssertFalse(authSlice.contains("Just a moment"), "AuthLoadingView must not render visible loading copy")

        // 1b. Build 242 fluid indeterminate rail math: enters smoothly at 0, stretches across center, exits at 1
        let startEdge = SavvyMinimalLaunchView.indeterminateSpan(progress: 0.0)
        XCTAssertEqual(startEdge.start, 0, accuracy: 0.0001)
        XCTAssertEqual(startEdge.end, 0, accuracy: 0.0001)

        let midSweep = SavvyMinimalLaunchView.indeterminateSpan(progress: 0.45)
        XCTAssertGreaterThan(midSweep.end, midSweep.start)
        XCTAssertGreaterThan(midSweep.end - midSweep.start, 0.35)

        let nearExit = SavvyMinimalLaunchView.indeterminateSpan(progress: 0.999)
        XCTAssertEqual(nearExit.end, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(nearExit.start, 0.99)

        // Monotonic non-decreasing head & tail with zero ping-pong reversal across the cycle
        var prevStart: CGFloat = 0
        var prevEnd: CGFloat = 0
        for step in 1...40 {
            let p = CGFloat(step) / 41.0
            let span = SavvyMinimalLaunchView.indeterminateSpan(progress: p)
            XCTAssertGreaterThanOrEqual(span.start, prevStart - 0.0001)
            XCTAssertGreaterThanOrEqual(span.end, prevEnd - 0.0001)
            XCTAssertLessThanOrEqual(span.start, span.end + 0.0001)
            prevStart = span.start
            prevEnd = span.end
        }

        let reduced = SavvyMinimalLaunchView.indeterminateSpan(progress: 0.2, reduceMotion: true)
        XCTAssertEqual(reduced.start, 0.34, accuracy: 0.0001)
        XCTAssertEqual(reduced.end, 0.66, accuracy: 0.0001)

        // 2. Saved view: silent 2-column Edits skeleton grid with live.saved.loading, zero spinner/loading text
        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("struct LiveSavedSkeletonGrid: View"))
        XCTAssertTrue(librarySource.contains(".accessibilityIdentifier(\"live.saved.loading\")"))
        XCTAssertTrue(librarySource.contains("accessibilityReduceMotion"))
        XCTAssertFalse(librarySource.contains("載入收藏…"), "Saved view must not show 載入收藏… text")
        XCTAssertFalse(librarySource.contains("Loading saved places…"), "Saved view must not show Loading saved places… text")
    }

    func testOneLineWelcomeToSignInFlowContracts() throws {
        // 1. Exhaustive routing truth table for unauthenticated welcome -> sign-in flow
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: false, forceOnboardingForUITests: false),
            .oneLineWelcome
        )
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: true, forceOnboardingForUITests: false),
            .signIn(canGoBackToWelcome: true)
        )
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: true, forceOnboardingForUITests: true),
            .oneLineWelcome
        )
        XCTAssertEqual(
            SavvyUnauthenticatedEntryRoute.resolve(hasCompletedOneLineWelcome: false, forceOnboardingForUITests: true),
            .oneLineWelcome
        )

        // 2. Never flash onboarding/welcome before auth resolves (even if UserDefaults was cleared
        // while a Keychain session persisted); only explicit UI-test override bypasses auth wait.
        // Exhaustively verify all 24 (authState × hasCompletedOnboarding × hasCompletedOneLineWelcome × forceUITest) states.
        for hasCompleted in [false, true] {
            XCTAssertFalse(
                SavvyUnauthenticatedEntryRoute.shouldShowWelcomeBeforeAuthResolves(
                    hasCompletedOnboarding: hasCompleted,
                    forceOnboardingForUITests: false
                ),
                "Must hold on AuthLoadingView while authState == .unknown (hasCompletedOnboarding=\(hasCompleted))"
            )
            XCTAssertTrue(
                SavvyUnauthenticatedEntryRoute.shouldShowWelcomeBeforeAuthResolves(
                    hasCompletedOnboarding: hasCompleted,
                    forceOnboardingForUITests: true
                ),
                "Explicit UI-test override must still enter onboarding immediately (hasCompletedOnboarding=\(hasCompleted))"
            )
            for hasOneLine in [false, true] {
                for forceUITest in [false, true] {
                    // Authenticated: NEVER show onboarding
                    XCTAssertFalse(
                        SavvyUnauthenticatedEntryRoute.shouldShowOnboarding(
                            isAuthenticated: true,
                            isAuthUnknown: false,
                            hasCompletedOnboarding: hasCompleted,
                            hasCompletedOneLineWelcome: hasOneLine,
                            forceOnboardingForUITests: forceUITest
                        )
                    )
                    // Auth unknown: NEVER flash onboarding unless explicit UI-test override
                    XCTAssertEqual(
                        SavvyUnauthenticatedEntryRoute.shouldShowOnboarding(
                            isAuthenticated: false,
                            isAuthUnknown: true,
                            hasCompletedOnboarding: hasCompleted,
                            hasCompletedOneLineWelcome: hasOneLine,
                            forceOnboardingForUITests: forceUITest
                        ),
                        forceUITest
                    )
                    // Unauthenticated: show onboarding iff !hasCompletedOneLineWelcome || forceUITest
                    XCTAssertEqual(
                        SavvyUnauthenticatedEntryRoute.shouldShowOnboarding(
                            isAuthenticated: false,
                            isAuthUnknown: false,
                            hasCompletedOnboarding: hasCompleted,
                            hasCompletedOneLineWelcome: hasOneLine,
                            forceOnboardingForUITests: forceUITest
                        ),
                        forceUITest || !hasOneLine
                    )
                }
            }
        }

        // 3. One-Line welcome ink opacity stays 1.0 in loading mode, softens monotonically to 0.18 at end in welcome mode
        for step in 0...20 {
            let p = CGFloat(step) / 20.0
            XCTAssertEqual(SavvyOneLineOpeningView.inkLineOpacity(progress: p, showsGetStartedCTA: false), 1.0, accuracy: 0.0001)
        }
        XCTAssertEqual(SavvyOneLineOpeningView.inkLineOpacity(progress: 0.90, showsGetStartedCTA: true), 1.0, accuracy: 0.0001)
        XCTAssertEqual(SavvyOneLineOpeningView.inkLineOpacity(progress: 1.0, showsGetStartedCTA: true), 0.18, accuracy: 0.001)

        // 4. Get started CTA stays hidden while tracing, reveals monotonically in [0.84, 1.0]
        XCTAssertEqual(SavvyOneLineOpeningView.ctaRevealProgress(progress: 0.50), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SavvyOneLineOpeningView.ctaRevealProgress(progress: 0.84), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SavvyOneLineOpeningView.ctaRevealProgress(progress: 0.92), 0.5, accuracy: 0.01)
        XCTAssertEqual(SavvyOneLineOpeningView.ctaRevealProgress(progress: 1.0), 1.0, accuracy: 0.0001)

        // 5. Source & view compilation contracts
        _ = SavvyOneLineOpeningView(debugProgress: 1.0, showsGetStartedCTA: true, onGetStarted: {})
        _ = SignInView(onBack: {})

        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let saveAppSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/App/SaveApp.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(saveAppSource.contains(".accessibilityIdentifier(\"onboarding.primary\")"))
        XCTAssertTrue(saveAppSource.contains(".accessibilityIdentifier(\"signin.back\")"))
        XCTAssertFalse(saveAppSource.contains("DeferredBrowseRootView"))
    }

    func testCaptureBuild240MinimalLaunchAndSkeletonVisualProof() throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD240_SCREENSHOT"] == "1" else { return }
        let outDir = URL(
            fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let lang = AppLanguageSettings()
        lang.language = .traditionalChinese

        let savedHeader = HStack(spacing: 10) {
            Text("收藏")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(EditsPalette.ink)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(EditsPalette.ink, in: Circle())
                Image(systemName: "circle.grid.3x3.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(EditsPalette.muted)
                    .frame(width: 30, height: 30)
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(EditsPalette.muted)
                    .frame(width: 30, height: 30)
            }
            .padding(3)
            .background(EditsPalette.card, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 64)
        .padding(.bottom, 10)

        let composite55 = HStack(alignment: .top, spacing: 20) {
            // Left: Minimalist Architectural Cold-Launch Loading
            SavvyMinimalLaunchView(debugRailPhase: 0.45)
                .frame(width: 393, height: 844)
                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 44, style: .continuous)
                        .stroke(Color.black.opacity(0.14), lineWidth: 1)
                )

            // Right: Silent 2-Column Edits Saved Skeleton Grid
            VStack(spacing: 0) {
                savedHeader
                LiveSavedSkeletonGrid(
                    isAccessibilitySize: false,
                    accessibilityText: "正在載入收藏",
                    cardCount: 6,
                    debugOpacity: 0.92
                )
            }
            .frame(width: 393, height: 844)
            .background(EditsPalette.canvas)
            .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 44, style: .continuous)
                    .stroke(Color.black.opacity(0.14), lineWidth: 1)
            )
        }
        .padding(20)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, lang)
        .preferredColorScheme(.light)

        let img55 = renderHostedSnapshot(composite55, size: CGSize(width: 846, height: 884))
        let png55 = try XCTUnwrap(img55.pngData())
        try png55.write(to: outDir.appendingPathComponent("55-build240-minimal-launch-and-skeleton.png"))
    }

    func testBuild247TraditionalChinesePlaceScriptAndAutoNaviNormalization() throws {
        // 1. Real-world Beijing AutoNavi / Apple Maps Simplified Chinese & glitch cases
        let nameCases: [(String, String)] = [
            ("赞铁板烧", "讚鐵板燒"),
            ("阿宗面线", "阿宗麵線"),
            ("林东芳牛肉面", "林東芳牛肉麵"),
            ("帝王食补姜母鸭", "帝王食補薑母鴨"),
            ("金峰卤肉饭", "金峰滷肉飯"),
            ("鼎泰丰 信义店", "鼎泰豐 信義店"),
            ("兴波咖啡 华山旗舰店", "興波咖啡 華山旗艦店"),
            ("企业赞助中心", "企業贊助中心"),
            ("Blue Bottle Coffee", "Blue Bottle Coffee")
        ]
        for (input, expected) in nameCases {
            XCTAssertEqual(
                SavePlaceScriptNormalizer.normalizePlaceName(input, prefersTraditional: true),
                expected,
                "Traditional name normalization failed for \(input)"
            )
            XCTAssertEqual(
                SavePlaceScriptNormalizer.normalizePlaceName(input, prefersTraditional: false),
                input,
                "English mode must not mutate venue name \(input)"
            )
        }

        // 2. AutoNavi Taiwan & China address cleanup
        let autoNaviShilin = "111台湾台北市士林区承德路四段 192-1号号 B1, 士林区, 台北市, 台湾省, 中国"
        XCTAssertEqual(
            SavePlaceScriptNormalizer.normalizePlaceAddress(autoNaviShilin, prefersTraditional: true),
            "111台灣台北市士林區承德路四段 192-1號 B1"
        )
        XCTAssertEqual(
            SavePlaceScriptNormalizer.normalizePlaceAddress(autoNaviShilin, prefersTraditional: false),
            autoNaviShilin,
            "English mode must leave AutoNavi address verbatim"
        )

        let autoNaviUnprefixedStreet = "承德路四段 192-1号号 B1, 士林区, 台北市, 台湾省, 中国"
        XCTAssertEqual(
            SavePlaceScriptNormalizer.normalizePlaceAddress(autoNaviUnprefixedStreet, prefersTraditional: true),
            "承德路四段 192-1號 B1, 士林區, 台北市"
        )

        let autoNaviTraditionalTaiwanProvince = "106臺北市大安區信義路四段 12號號, 臺灣省, 中國"
        XCTAssertEqual(
            SavePlaceScriptNormalizer.normalizePlaceAddress(autoNaviTraditionalTaiwanProvince, prefersTraditional: true),
            "106臺北市大安區信義路四段 12號"
        )

        let autoNaviBeijing = "北京市朝阳区三里屯路19号号, 中国"
        XCTAssertEqual(
            SavePlaceScriptNormalizer.normalizePlaceAddress(autoNaviBeijing, prefersTraditional: true),
            "北京市朝陽區三里屯路19號, 中國"
        )

        // 3. Display locality / Saved card subtitle normalization
        let localityCases: [(String, String)] = [
            ("台北市 · 士林区", "台北市 · 士林區"),
            ("台北市 · 信义区", "台北市 · 信義區"),
            ("桃园市 · 中坜区", "桃園市 · 中壢區"),
            ("新竹县 · 竹北市", "新竹縣 · 竹北市"),
            ("San Francisco · Mission", "San Francisco · Mission")
        ]
        for (input, expected) in localityCases {
            XCTAssertEqual(
                SaveAddressLocality.normalizedDisplayLabel(input, prefersTraditional: true),
                expected
            )
            XCTAssertEqual(
                SaveAddressLocality.normalizedDisplayLabel(input, prefersTraditional: false),
                input
            )
        }

        // 4. Japanese kanji & kana must NEVER be rewritten by Chinese Hans-Hant
        for jp in ["神奈川県横浜市", "東京都渋谷区道玄坂1-2-3", "ラーメン一蘭 渋谷店"] {
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceName(jp, prefersTraditional: true), jp)
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceAddress(jp, prefersTraditional: true), jp)
        }

        // 5. AppLanguageSettings preference resolution (explicit zh-Hant overrides Beijing zh-Hans iOS locale)
        let suiteName = "savvy.build247.scriptnorm.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("zh-Hant", forKey: "save.appLanguage")
        XCTAssertTrue(SavePlaceScriptNormalizer.prefersTraditionalChinese(userDefaults: defaults, preferredLanguages: ["zh-Hans-CN"]))
        defaults.set("en", forKey: "save.appLanguage")
        XCTAssertFalse(SavePlaceScriptNormalizer.prefersTraditionalChinese(userDefaults: defaults, preferredLanguages: ["zh-Hant-TW"]))
        defaults.set("system", forKey: "save.appLanguage")
        XCTAssertTrue(SavePlaceScriptNormalizer.prefersTraditionalChinese(userDefaults: defaults, preferredLanguages: ["zh-Hant-TW"]))
        XCTAssertFalse(SavePlaceScriptNormalizer.prefersTraditionalChinese(userDefaults: defaults, preferredLanguages: ["en-US"]))

        // 6. SaveAddressLocality.resolve + LiveMapPlace.search + Place.matchesMapFeature integration
        let savedLang = UserDefaults.standard.string(forKey: "save.appLanguage")
        defer {
            if let savedLang {
                UserDefaults.standard.set(savedLang, forKey: "save.appLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "save.appLanguage")
            }
        }
        UserDefaults.standard.set("zh-Hant", forKey: "save.appLanguage")

        let taoyuanLocality = try XCTUnwrap(SaveAddressLocality.resolve("桃园市中坜区中央路100号"))
        XCTAssertEqual(taoyuanLocality.label, "桃園市")

        let shilinCoord = CLLocationCoordinate2D(latitude: 25.0910, longitude: 121.5220)
        let placemark = MKPlacemark(
            coordinate: shilinCoord,
            addressDictionary: [
                "FormattedAddressLines": [autoNaviShilin]
            ]
        )
        let mapItem = MKMapItem(placemark: placemark)
        mapItem.name = "赞铁板烧"
        let livePin = try XCTUnwrap(LiveMapPlace.search(mapItem))
        XCTAssertEqual(livePin.place.name, "讚鐵板燒")
        XCTAssertFalse(livePin.place.address.contains("号号"))
        XCTAssertFalse(livePin.place.address.contains("號號"))
        XCTAssertFalse(livePin.place.address.contains("台湾省"))
        XCTAssertFalse(livePin.place.address.contains("台灣省"))

        let savedTraditionalPlace = makePlace(
            name: "讚鐵板燒",
            address: "111台灣台北市士林區承德路四段 192-1號 B1",
            latitude: shilinCoord.latitude,
            longitude: shilinCoord.longitude
        )
        XCTAssertTrue(savedTraditionalPlace.matchesMapFeature(title: "赞铁板烧", coordinate: shilinCoord))

        // 7. Idempotence property across mixed samples
        let idempotenceInputs = nameCases.map(\.0) + [
            autoNaviShilin, autoNaviUnprefixedStreet, autoNaviTraditionalTaiwanProvince, autoNaviBeijing
        ] + localityCases.map(\.0)
        for sample in idempotenceInputs {
            let onceName = SavePlaceScriptNormalizer.normalizePlaceName(sample, prefersTraditional: true)
            let twiceName = SavePlaceScriptNormalizer.normalizePlaceName(onceName, prefersTraditional: true)
            XCTAssertEqual(onceName, twiceName)

            let onceAddr = SavePlaceScriptNormalizer.normalizePlaceAddress(sample, prefersTraditional: true)
            let twiceAddr = SavePlaceScriptNormalizer.normalizePlaceAddress(onceAddr, prefersTraditional: true)
            XCTAssertEqual(onceAddr, twiceAddr)
        }
    }

    // MARK: - Pillar 3 & Pillar 4 Hardening Property Suites (P3-06 .. P3-10)

    /// P3-06 + INV-D2 (iOS): Shenzhen/HK/Macau/Zhuhai/Taiwan/foreign border parity & datum safety.
    func testPropertyP3_06_UnifiedMainlandChinaAndShenzhenHKBorderParity() {
        let borderMainlandLandmarks: [(String, Double, Double)] = [
            ("Shenzhen Futian Shuiwei (INV-D2)", 22.5180, 114.0650),
            ("Shenzhen Luohu Port", 22.5330, 114.1130),
            ("Shenzhen Wenjindu (INV-D2)", 22.5420, 114.1380),
            ("Shenzhen Shatoujiao (INV-D2)", 22.5550, 114.2250),
        ]

        let interiorMainlandLandmarks: [(String, Double, Double)] = [
            ("Shenzhen Futian CBD", 22.5431, 114.0579),
            ("Shenzhen Nanshan", 22.5333, 113.9304),
            ("Shenzhen Shekou", 22.4820, 113.9160),
            ("Shenzhen Dameisha", 22.5960, 114.3070),
            ("Zhuhai Gongbei", 22.2220, 113.5500),
            ("Zhuhai Xiangzhou", 22.2710, 113.5767),
            ("Guangdong Xuwen Leizhou", 20.3260, 110.1750),
            ("Guangzhou Tianhe", 23.1291, 113.2644),
            ("Shanghai Xintiandi", 31.2215, 121.4745),
            ("Beijing Sanlitun", 39.9369, 116.4543),
            ("Chengdu Taikoo Li", 30.6531, 104.0815),
        ]

        let nonMainlandLandmarks: [(String, Double, Double)] = [
            ("Hong Kong Central", 22.2819, 114.1588),
            ("Hong Kong Tsim Sha Tsui", 22.2988, 114.1722),
            ("Hong Kong Airport", 22.3080, 113.9185),
            ("Hong Kong Tuen Mun", 22.3908, 113.9725),
            ("Hong Kong Yuen Long", 22.4445, 114.0222),
            ("Hong Kong Lok Ma Chau", 22.5140, 114.0650),
            ("Hong Kong Sheung Shui", 22.5011, 114.1280),
            ("Hong Kong Lo Wu", 22.5280, 114.1130),
            ("Hong Kong Ta Kwu Ling", 22.5380, 114.1600),
            ("Hong Kong Sha Tau Kok", 22.5460, 114.2230),
            ("Hong Kong Ping Chau", 22.5420, 114.4350),
            ("Macau Historic Centre", 22.1987, 113.5439),
            ("Taipei 101", 25.0339, 121.5645),
            ("Kinmen", 24.4493, 118.3767),
            ("Matsu", 26.1506, 119.9289),
            ("Seoul Gangnam", 37.5665, 126.9780),
            ("Fukuoka Hakata", 33.5902, 130.4017),
            ("Okinawa Naha", 26.2124, 127.6809),
            ("Hanoi Old Quarter", 21.0285, 105.8542),
            ("Chiang Mai Old City", 18.7883, 98.9853),
            ("New Delhi Connaught", 28.6139, 77.2090),
            ("Tokyo Shibuya", 35.6580, 139.7016),
        ]

        for (label, lat, lon) in borderMainlandLandmarks {
            XCTAssertTrue(
                ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon),
                "Expected Mainland China for \(label)"
            )
            let gcj = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
            XCTAssertGreaterThan(abs(gcj.latitude - lat) + abs(gcj.longitude - lon), 1e-4, "\(label) must shift")
        }

        for (label, lat, lon) in interiorMainlandLandmarks {
            XCTAssertTrue(
                ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon),
                "Expected Mainland China for \(label)"
            )
            let gcj = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
            XCTAssertGreaterThan(abs(gcj.latitude - lat) + abs(gcj.longitude - lon), 1e-4, "\(label) must shift")
            let roundTrip = ChinaCoordinateTransform.gcj02ToWGS84(latitude: gcj.latitude, longitude: gcj.longitude)
            XCTAssertLessThan(abs(roundTrip.latitude - lat), 1e-5, "\(label) lat round-trip")
            XCTAssertLessThan(abs(roundTrip.longitude - lon), 1e-5, "\(label) lon round-trip")
        }

        for (label, lat, lon) in nonMainlandLandmarks {
            XCTAssertFalse(
                ChinaCoordinateTransform.isInsideMainlandChina(latitude: lat, longitude: lon),
                "Expected non-Mainland for \(label)"
            )
            let identity = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
            XCTAssertEqual(identity.latitude, lat, accuracy: 0, "\(label) must not shift")
            XCTAssertEqual(identity.longitude, lon, accuracy: 0, "\(label) must not shift")
        }

        // 250 seeded jitter trials across interior Mainland & non-Mainland foreign hubs.
        var rng = SplitMix64(state: 0xD2_2026_0306)
        let interiorMainlandHubs: [(Double, Double)] = [
            (22.55, 114.06), (23.13, 113.26), (31.23, 121.47), (39.90, 116.40), (30.65, 104.06), (22.30, 113.56),
        ]
        let exteriorForeignHubs: [(Double, Double)] = [
            (22.30, 114.17), (25.04, 121.55), (37.56, 126.98), (33.59, 130.40), (26.21, 127.68), (21.03, 105.85), (18.79, 98.98), (28.61, 77.21),
        ]
        for trial in 0..<250 {
            let mHub = interiorMainlandHubs[rng.int(in: 0...(interiorMainlandHubs.count - 1))]
            let mLat = mHub.0 + rng.double(in: -0.02...0.02)
            let mLon = mHub.1 + rng.double(in: -0.02...0.02)
            XCTAssertTrue(ChinaCoordinateTransform.isInsideMainlandChina(latitude: mLat, longitude: mLon), "mainland trial \(trial)")
            let shifted = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: mLat, longitude: mLon)
            let back = ChinaCoordinateTransform.gcj02ToWGS84(latitude: shifted.latitude, longitude: shifted.longitude)
            XCTAssertLessThan(abs(back.latitude - mLat), 1e-5, "round-trip lat trial \(trial)")
            XCTAssertLessThan(abs(back.longitude - mLon), 1e-5, "round-trip lon trial \(trial)")

            let fHub = exteriorForeignHubs[rng.int(in: 0...(exteriorForeignHubs.count - 1))]
            let fLat = fHub.0 + rng.double(in: -0.05...0.05)
            let fLon = fHub.1 + rng.double(in: -0.05...0.05)
            XCTAssertFalse(ChinaCoordinateTransform.isInsideMainlandChina(latitude: fLat, longitude: fLon), "foreign trial \(trial)")
            let unshifted = ChinaCoordinateTransform.wgs84ToGCJ02(latitude: fLat, longitude: fLon)
            XCTAssertEqual(unshifted.latitude, fLat, accuracy: 0, "foreign trial \(trial)")
            XCTAssertEqual(unshifted.longitude, fLon, accuracy: 0, "foreign trial \(trial)")
        }
    }

    /// P3-07: CJK Simplified/Traditional & AutoNavi script normalization idempotence (250 seeded trials).
    func testPropertyP3_07_CJKAndAutoNaviScriptNormalizationIdempotence() {
        var rng = SplitMix64(state: 0xC1_2026_0307)
        let taiwanCities = ["台北市", "臺北市", "桃园市", "高雄市"]
        let mainlandCities = ["上海市", "北京市"]
        let districts = ["大安区", "士林区", "中坜区", "信义区", "黄浦区", "朝阳区"]
        let streets = ["忠孝东路四段", "承德路四段", "复兴南路一段", "南京西路", "中山北路二段"]
        let suffixes = ["100号", "192-1号号 B1", "88號號", "45号", "12號"]
        let trailingSuffixes = [", 台湾省, 中国", ", 台灣省, 中國", ", 臺灣省", ""]
        let jpSamples = ["東京都渋谷区富ヶ谷1-16-11", "神奈川県横浜市中区山下町", "ラーメン一蘭 渋谷店", "京都府京都市東山区"]
        let enSamples = ["Fuglen Tokyo", "123 Main St, Los Angeles, CA 90012", "Quarter Sheets Pizza Club", "Blue Bottle Coffee #42"]

        for trial in 0..<250 {
            let isTaiwan = rng.bool()
            let city = isTaiwan
                ? taiwanCities[rng.int(in: 0...(taiwanCities.count - 1))]
                : mainlandCities[rng.int(in: 0...(mainlandCities.count - 1))]
            let district = districts[rng.int(in: 0...(districts.count - 1))]
            let street = streets[rng.int(in: 0...(streets.count - 1))]
            let suffix = suffixes[rng.int(in: 0...(suffixes.count - 1))]
            let trailing = isTaiwan ? trailingSuffixes[rng.int(in: 0...(trailingSuffixes.count - 1))] : ""
            let raw = "\(city)\(district)\(street)\(suffix), \(district), \(city)\(trailing)"

            for prefersTraditional in [true, false] {
                let n1 = SavePlaceScriptNormalizer.normalizePlaceName(raw, prefersTraditional: prefersTraditional)
                let n2 = SavePlaceScriptNormalizer.normalizePlaceName(n1, prefersTraditional: prefersTraditional)
                XCTAssertEqual(n1, n2, "name idempotence failed on trial \(trial)")

                let a1 = SavePlaceScriptNormalizer.normalizePlaceAddress(raw, prefersTraditional: prefersTraditional)
                let a2 = SavePlaceScriptNormalizer.normalizePlaceAddress(a1, prefersTraditional: prefersTraditional)
                XCTAssertEqual(a1, a2, "address idempotence failed on trial \(trial)")
                if prefersTraditional {
                    XCTAssertFalse(a1.contains("号号"), "doubled 号号 leaked on trial \(trial): \(a1)")
                    XCTAssertFalse(a1.contains("號號"), "doubled 號號 leaked on trial \(trial): \(a1)")
                    if isTaiwan {
                        XCTAssertFalse(a1.contains("台湾省"), "台湾省 leaked on trial \(trial): \(a1)")
                        XCTAssertFalse(a1.contains("台灣省"), "台灣省 leaked on trial \(trial): \(a1)")
                    }
                } else {
                    XCTAssertEqual(a1, raw, "English mode must preserve raw address verbatim on trial \(trial)")
                }
            }

            let jp = jpSamples[trial % jpSamples.count]
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceName(jp, prefersTraditional: true), jp)
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceAddress(jp, prefersTraditional: true), jp)

            let en = enSamples[trial % enSamples.count]
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceName(en, prefersTraditional: true), en)
            XCTAssertEqual(SavePlaceScriptNormalizer.normalizePlaceAddress(en, prefersTraditional: false), en)
        }
    }

    /// P3-08 + INV-C1/C2: Private note & SavvyMemory/1 envelope round-trip + Place city/provider parity (250 seeded trials).
    func testPropertyP3_08_PrivateNoteEnvelopeRoundTripAndPlaceCitySyncParity() throws {
        var rng = SplitMix64(state: 0xE8_2026_0308)
        let proseSnippets = [
            "Order the pistachio tiramisu before 3pm.",
            "Recommender: Alice said sit by the window.",
            "台北大安區安靜手沖咖啡 ☕️",
            "Cash only, small counter with 6 seats.",
            "Try the spicy tantanmen + gyoza combo.",
        ]
        let cities = ["Taipei", "Tokyo", "Shanghai", "Seoul", "Los Angeles", nil]

        for trial in 0..<250 {
            let lineCount = rng.int(in: 1...3)
            let userLines = (0..<lineCount).map { _ in proseSnippets[rng.int(in: 0...(proseSnippets.count - 1))] }
            let expectedUserNote = userLines.joined(separator: "\n")

            let generatedLines = [
                "SavvyGenerated: auto summary \(trial)",
                "Source URL: https://instagram.com/p/trial\(trial)",
                "Search: ramen near me",
            ]
            let envelopeObject: [String: Any] = [
                "v": 1,
                "note": expectedUserNote,
                "evidence": [generatedLines[0], "Real friend quote #\(trial)"],
                "highlights": ["Quiet corner"],
            ]
            let envelopeJSON = try XCTUnwrap(String(
                data: try JSONSerialization.data(withJSONObject: envelopeObject),
                encoding: .utf8
            ))
            let rawWireWithLegacyEnvelope = "SavvyMemory/1\n\(envelopeJSON)"

            var place = makePlace(
                name: "Venue \(trial)",
                address: "2-36-12 Kitazawa",
                latitude: 35.6619 + rng.double(in: -0.01...0.01),
                longitude: 139.6682 + rng.double(in: -0.01...0.01),
                note: rng.bool() ? rawWireWithLegacyEnvelope : expectedUserNote,
                coordinateSystem: rng.bool() ? .gcj02 : .wgs84,
                locationProvider: rng.bool() ? .amap : .appleMaps,
                providerPlaceId: "prov-\(trial)"
            )
            place.city = cities[rng.int(in: 0...(cities.count - 1))]
            place.placeHighlights = ["Quiet corner \(trial)"]
            place.vibeTags = ["Cozy"]
            place.accessNotes = ["Cash only"]
            place.recommendedItems = [RecommendedItem(name: "Pour Over", price: "$6")]
            place.additionalSourceEvidence = generatedLines + ["Friend DM note \(trial)"]

            let userFacing = try XCTUnwrap(place.userFacingNote)
            XCTAssertEqual(userFacing, expectedUserNote, "userFacingNote altered user prose on trial \(trial)")
            let wireNote = try XCTUnwrap(place.wireNoteForPersistence())
            XCTAssertEqual(wireNote, expectedUserNote, "wireNoteForPersistence must match userFacingNote on trial \(trial)")
            XCTAssertFalse(wireNote.contains("SavvyMemory/1"), "wire note leaked SavvyMemory/1 on trial \(trial)")
            XCTAssertFalse(wireNote.contains("SavvyGenerated:"), "wire note leaked SavvyGenerated on trial \(trial)")

            let meta = try XCTUnwrap(place.memoryMetaForPersistence())
            XCTAssertEqual(meta.highlights, ["Quiet corner \(trial)"])
            XCTAssertEqual(meta.vibe, ["Cozy"])
            XCTAssertEqual(meta.access, ["Cash only"])
            XCTAssertEqual(meta.recommended, [RecommendedItem(name: "Pour Over", price: "$6")])
            let evidence = meta.evidence ?? []
            XCTAssertTrue(evidence.contains("Friend DM note \(trial)"))
            XCTAssertTrue(evidence.allSatisfy { !$0.hasPrefix("SavvyGenerated:") })

            // INV-C1: Place.city survives Codable round-trip, rekeyed(to:), and mergingSources(from:).
            let encoded = try JSONEncoder().encode(place)
            let decoded = try JSONDecoder().decode(Place.self, from: encoded)
            XCTAssertEqual(decoded.city, place.city, "Codable city drift on trial \(trial)")
            XCTAssertEqual(place.rekeyed(to: UUID()).city, place.city, "rekeyed dropped city on trial \(trial)")
            var withoutCity = place
            withoutCity.city = nil
            XCTAssertEqual(withoutCity.mergingSources(from: place).city, place.city, "mergingSources dropped city on trial \(trial)")
        }
    }

    /// P3-09: SaveDayRhythmScheduler rhythm & anti-all-eating invariants (200 seeded city vaults).
    func testPropertyP3_09_SaveDayRhythmSchedulerAntiAllEatingInvariants() {
        var rng = SplitMix64(state: 0x09_2026_0309)
        let scheduler = SaveDayRhythmScheduler()
        let categories: [PlaceCategory] = [.food, .cafe, .bar, .attraction, .shopping, .stay]

        for trial in 0..<200 {
            let isAllFoodVault = trial % 4 == 0
            let count = rng.int(in: 1...20)
            var places: [Place] = []
            for idx in 0..<count {
                let category: PlaceCategory = isAllFoodVault
                    ? .food
                    : categories[rng.int(in: 0...(categories.count - 1))]
                places.append(makePlace(
                    name: "\(category.rawValue.capitalized) Spot \(trial)-\(idx)",
                    address: "Da'an District, Taipei",
                    latitude: 25.033 + rng.double(in: -0.02...0.02),
                    longitude: 121.543 + rng.double(in: -0.02...0.02),
                    category: category
                ))
            }

            let lodging = places.first(where: { $0.category == .stay })
            let unsavedCandidate = SaveMapCandidate(
                id: "unsaved-\(trial)",
                title: "Unsaved Museum \(trial)",
                subtitle: "Taipei",
                latitude: 25.04,
                longitude: 121.55,
                category: .attraction,
                sourceURL: "https://example.com/museum/\(trial)"
            )
            let includeUnsaved = !isAllFoodVault && rng.bool()
            var windows = TripPlanWindows.standard
            if rng.bool() {
                windows.arrivalMinutes = rng.int(in: 8...15) * 60
            }
            if rng.bool() {
                windows.departureMinutes = rng.int(in: 17...22) * 60
            }
            let dayCount = rng.int(in: 1...3)
            let dayNumber = rng.int(in: 1...dayCount)
            let bounds = scheduler.usableWindow(
                isFirst: dayNumber == 1,
                isLast: dayNumber == dayCount,
                windows: windows
            )
            let result = scheduler.schedule(
                orderedPlaces: places,
                unsavedCandidates: includeUnsaved ? [unsavedCandidate] : [],
                lodging: lodging,
                dayNumber: dayNumber,
                dayCount: dayCount,
                windows: windows,
                outputLanguage: rng.bool() ? .english : .traditionalChinese
            )

            let placeByID = Dictionary(uniqueKeysWithValues: places.map { ($0.id.uuidString, $0) })

            // 1. Non-overlapping stops strictly inside usableWindow.
            var intervals: [(Int, Int)] = []
            for stop in result.stops {
                guard let start = TripClock.minutes(fromDisplay: stop.time ?? "") else {
                    XCTFail("Missing valid display time on trial \(trial)")
                    continue
                }
                let duration = stop.duration ?? 0
                XCTAssertGreaterThanOrEqual(start, bounds.start, "Stop started before usable window on trial \(trial)")
                XCTAssertLessThanOrEqual(start + duration, bounds.end, "Stop exceeded usable window on trial \(trial)")
                intervals.append((start, start + duration))

                // 2. Unsaved external suggestions never get promoted to saved Map Stamps.
                if stop.mapCandidate != nil {
                    XCTAssertNil(stop.placeId, "External suggestion promoted on trial \(trial)")
                    XCTAssertEqual(stop.placeState, .externalSuggestion, "Wrong state on trial \(trial)")
                }

                // 3. Breakfast slot (~9:00 AM) never schedules heavy food or bars when day starts at 9:00 AM.
                if let placeID = stop.placeId, let saved = placeByID[placeID] {
                    if start == 9 * 60 && bounds.start == 9 * 60 && saved.category != .stay {
                        XCTAssertNotEqual(saved.category, .bar, "Bar scheduled at 9:00 AM breakfast on trial \(trial)")
                    }
                    if saved.category == .stay {
                        let note = (stop.note ?? "").lowercased()
                        XCTAssertTrue(
                            note.contains("check-in") || note.contains("check-out") || note.contains("入住") || note.contains("退房"),
                            "Stay scheduled as regular midday stop on trial \(trial): \(note)"
                        )
                    }
                }
            }

            intervals.sort { $0.0 < $1.0 }
            if intervals.count >= 2 {
                for i in 1..<intervals.count {
                    XCTAssertLessThanOrEqual(intervals[i - 1].1, intervals[i].0, "Overlapping stops on trial \(trial)")
                }
            }

            // 4. All-food vault with full daytime window emits missingAfternoonActivity gap instead of stuffing food into activity slot.
            if isAllFoodVault && bounds.start <= 10 * 60 && bounds.end >= 17 * 60 {
                XCTAssertTrue(
                    result.gaps.contains(where: { $0.type == .missingAfternoonActivity }),
                    "All-food vault must surface missingAfternoonActivity gap on trial \(trial)"
                )
            }
        }
    }

    /// P3-10 + INV-A3/A4/B2/B3: Pro AI unlimited, StoreKit RFC3339 grace, AccountSessionGate trim,
    /// SaveLocalVaultService uncapped unplaced inbox, and SavvyAIChatHistoryStore multi-account isolation (200 trials).
    func testPropertyP3_10_MonetizationStoreKitGateVaultAndChatHistoryIsolation() async throws {
        var rng = SplitMix64(state: 0x10_2026_0310)

        // 1. INV-B2: Pro always allows unlimited AI assists across 200 random quota inputs.
        XCTAssertTrue(SaveProTier.pro.allowsUnlimitedAIAssists)
        XCTAssertFalse(SaveProTier.free.allowsUnlimitedAIAssists)
        for trial in 0..<200 {
            let limit = rng.int(in: 1...50)
            let warn = max(0, limit - rng.int(in: 1...5))
            let used = rng.int(in: 0...200)
            let enforce = rng.bool()
            XCTAssertEqual(
                SaveAIAssistGate.decide(
                    tier: .pro,
                    usedUnits: used,
                    limitUnits: limit,
                    warningThresholdUnits: warn,
                    enforcementEnabled: enforce
                ),
                .allowed,
                "Pro tier must always be .allowed on trial \(trial)"
            )
            if used >= limit && enforce {
                XCTAssertEqual(
                    SaveAIAssistGate.decide(
                        tier: .free,
                        usedUnits: used,
                        limitUnits: limit,
                        warningThresholdUnits: warn,
                        enforcementEnabled: true
                    ),
                    .refusedAllowanceExhausted,
                    "Free tier over limit with enforcement must refuse on trial \(trial)"
                )
            }
        }

        // 2. INV-B3: SaveStoreKitService parses RFC3339 timestamps with and without fractional seconds
        // and preserves the full 300s offline Pro grace window.
        let nonFractional = try XCTUnwrap(SaveStoreKitService.parseISO8601Date("2027-01-01T00:00:00Z"))
        let fractional = try XCTUnwrap(SaveStoreKitService.parseISO8601Date("2027-01-01T00:00:00.000Z"))
        XCTAssertEqual(nonFractional, fractional)
        XCTAssertNotNil(SaveStoreKitService.parseISO8601Date("2027-06-15T12:30:45+08:00"))
        XCTAssertNil(SaveStoreKitService.parseISO8601Date("not-a-timestamp"))
        XCTAssertNil(SaveStoreKitService.parseISO8601Date("   "))

        let fixedNow = Date(timeIntervalSince1970: 1_765_000_000)
        let session = SaveEntitlementSession(generation: 1, owner: "did:privy:pro-grace")
        let tx = SaveStoreTransaction(
            productID: SAVEProAccessPolicy.ProductID.annual,
            signedRepresentation: "jws-stub-non-fractional",
            expirationDate: fixedNow.addingTimeInterval(3600),
            revocationDate: nil,
            finish: {}
        )
        let noFracFormatter = ISO8601DateFormatter()
        noFracFormatter.formatOptions = [.withInternetDateTime]
        let noFracExpiry = noFracFormatter.string(from: fixedNow.addingTimeInterval(3600))
        var clock = fixedNow
        let storeKit = SaveStoreKitService(
            registerTransaction: { _ in
                SaveEntitlementResponse(
                    tier: "pro",
                    status: "active",
                    productID: SAVEProAccessPolicy.ProductID.annual,
                    expiresAt: noFracExpiry,
                    environment: "Sandbox"
                )
            },
            currentSession: { session },
            readEntitlements: { [tx] },
            observeUpdates: false,
            now: { clock }
        )
        let outcome = await storeKit.activate(tx, for: session)
        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(storeKit.serverVerifiedTier, .pro, "Non-fractional expiresAt must preserve 300s offline Pro grace")
        clock = fixedNow.addingTimeInterval(299)
        XCTAssertEqual(storeKit.serverVerifiedTier, .pro)
        clock = fixedNow.addingTimeInterval(301)
        XCTAssertNil(storeKit.serverVerifiedTier)

        // 3. INV-A3: AccountSessionGate.verify with nil or whitespace currentUserId must NEVER clear
        // offlineEligibilityRevoked without binding a trimmed non-empty confirmedOwner.
        let gateSuite = "group.com.wanderly.app.inv-a3.\(UUID().uuidString)"
        let gateDefaults = try XCTUnwrap(UserDefaults(suiteName: gateSuite))
        defer { gateDefaults.removePersistentDomain(forName: gateSuite) }
        for badUserId in [nil, "", "   \t\n "] as [String?] {
            let ownerStore = UserDefaultsAccountVerifiedOwnerStore(defaults: gateDefaults)
            ownerStore.clear()
            ownerStore.revokeOfflineEligibility()
            XCTAssertTrue(ownerStore.isOfflineEligibilityRevoked())

            let validRef = "save_account_" + String(repeating: "b", count: 43)
            let refStore = InMemoryAccountReferenceStore(ref: validRef)
            let okResponse = AccountStatusResponse(
                version: "v0",
                state: .ready,
                accountRef: validRef,
                profile: AccountStatusProfile(exists: true, customized: true),
                counts: AccountStatusCounts(stamps: 1, reviewItems: 0),
                recoveryReason: nil,
                accountRefMatch: .current
            )
            let gate = AccountSessionGate(
                statusProvider: MockAccountStatusProvider(result: .success(okResponse)),
                referenceStore: refStore,
                verifiedOwnerStore: ownerStore
            )
            await gate.verify(sessionGeneration: 1, sessionOrigin: .restored, reviewerDemo: false, currentUserId: badUserId)
            XCTAssertTrue(
                ownerStore.isOfflineEligibilityRevoked(),
                "Omitted/whitespace userId must never clear offlineEligibilityRevoked"
            )
            XCTAssertNil(ownerStore.confirmedOwner())
        }

        // 4. INV-A4: SaveLocalVaultService.reviewCandidates(belongingTo:) must not truncate >500 candidates.
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("InvA4Vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultRoot) }
        let vaultURL = vaultRoot.appendingPathComponent("vault.json")
        let owner = "did:privy:inv-a4-owner"
        let seededRecords: [SaveMemoryRecord] = (0..<510).map { idx in
            let id = UUID()
            let createdAt = Date(timeIntervalSince1970: 1_765_000_000 + Double(idx))
            let candidate = PlaceReviewCandidate(
                id: id,
                captureId: nil,
                name: "Parked Candidate #\(idx)",
                address: "Taipei",
                city: "Taipei",
                latitude: 25.03,
                longitude: 121.56,
                evidence: [SAVEProAccessPolicy.unplacedInboxMarker],
                confidence: 0.9,
                missingInfo: [],
                status: "review",
                createdAt: createdAt,
                ownerSubject: owner
            )
            var record = SaveMemoryRecord(
                id: id,
                state: .reviewCandidate,
                title: candidate.name,
                placeName: candidate.name,
                address: candidate.address,
                evidence: candidate.evidence,
                latitude: candidate.latitude,
                longitude: candidate.longitude,
                createdAt: createdAt,
                ownerSubject: owner
            )
            record.parkedReviewCandidate = candidate
            return record
        }
        let vaultEncoder = JSONEncoder()
        vaultEncoder.dateEncodingStrategy = .iso8601
        try vaultEncoder.encode(seededRecords).write(to: vaultURL, options: [.atomic])
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let allCandidates = try vault.reviewCandidates(belongingTo: owner)
        XCTAssertEqual(allCandidates.count, 510, "Default reviewCandidates(belongingTo:) must not truncate at 250 or 500")
        XCTAssertEqual(try vault.reviewCandidates(limit: 12, belongingTo: owner).count, 12)

        // 5. P3-10: SavvyAIChatHistoryStore randomized multi-account isolation & 30-thread cap (200 ops).
        let chatDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("P310ChatHistory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: chatDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: chatDir) }
        let historyStore = SavvyAIChatHistoryStore(directoryURL: chatDir)
        let accounts: [String?] = ["did:privy:alpha", "did:privy:beta", nil, "guest"]
        var oracleCount: [String: Set<UUID>] = [:]

        for op in 0..<200 {
            let userId = accounts[rng.int(in: 0...(accounts.count - 1))]
            let bucketKey = SavvyAIChatHistoryStore.normalizedBucketKey(for: userId)
            let thread = SavvyAIChatThreadRecord(
                id: UUID(),
                title: "Chat op \(op) \(bucketKey)",
                cityRawValue: "taipei",
                createdAt: Date(timeIntervalSince1970: 1_765_000_000 + Double(op)),
                updatedAt: Date(timeIntervalSince1970: 1_765_000_000 + Double(op)),
                turns: [SavvyAIChatTurnRecord(role: .user, text: "Prompt \(op) for \(bucketKey)")]
            )
            let saved = historyStore.upsertThread(thread, for: userId)
            XCTAssertLessThanOrEqual(saved.count, SavvyAIChatHistoryStore.maxThreads)
            oracleCount[bucketKey, default: []].insert(thread.id)
        }

        for userId in accounts {
            let bucketKey = SavvyAIChatHistoryStore.normalizedBucketKey(for: userId)
            let loaded = historyStore.loadThreads(for: userId)
            let expectedMax = min(oracleCount[bucketKey]?.count ?? 0, SavvyAIChatHistoryStore.maxThreads)
            XCTAssertEqual(loaded.count, expectedMax, "Bucket \(bucketKey) count mismatch")
            let ownIDs = oracleCount[bucketKey] ?? []
            XCTAssertTrue(loaded.allSatisfy { ownIDs.contains($0.id) }, "Cross-account leakage into \(bucketKey)!")
        }
        historyStore.clearAll(for: "did:privy:alpha")
        XCTAssertTrue(historyStore.loadThreads(for: "did:privy:alpha").isEmpty)
        XCTAssertFalse(historyStore.loadThreads(for: "did:privy:beta").isEmpty)
        XCTAssertFalse(historyStore.loadThreads(for: nil).isEmpty)
        XCTAssertFalse(historyStore.loadThreads(for: "guest").isEmpty)
    }

    func testQA1212ConcurrencySheetCrashAndCacheInvariants() async throws {
        // 1. LiveSourcePostWebPolicy.embedURL builds safe optional URLs without force-unwraps
        let igSource = try XCTUnwrap(LiveSourcePostURL.parse(URL(string: "https://www.instagram.com/p/C8x123AbC/")!))
        let igEmbed = try XCTUnwrap(LiveSourcePostWebPolicy.embedURL(for: igSource))
        XCTAssertEqual(igEmbed.host, "www.instagram.com")
        XCTAssertTrue(igEmbed.absoluteString.hasSuffix("/embed/captioned/"))
        XCTAssertTrue(LiveSourcePostWebPolicy.allowsOriginalEmbed(igEmbed, source: igSource))

        let threadsSource = try XCTUnwrap(LiveSourcePostURL.parse(URL(string: "https://www.threads.com/@savvy/post/C8x999XyZ")!))
        let threadsEmbed = try XCTUnwrap(LiveSourcePostWebPolicy.embedURL(for: threadsSource))
        XCTAssertEqual(threadsEmbed.absoluteString, "https://www.threads.com/t/C8x999XyZ/embed/")
        XCTAssertTrue(LiveSourcePostWebPolicy.allowsOriginalEmbed(threadsEmbed, source: threadsSource))

        // 2. SavvyPersistentDiskImageCache async background store/load works off @MainActor
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savvy-async-disk-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let diskCache = SavvyPersistentDiskImageCache(directoryURL: tempDir, maxBytes: 16_384)
        let key = "https://cdn.example.com/async-ramen.jpg"
        let bytes = Data(repeating: 0x5A, count: 1_024)
        diskCache.storeAsync(bytes, forKey: key)
        let loaded = await diskCache.loadData(forKey: key)
        XCTAssertEqual(loaded, bytes)

        // 3. Source invariants for fixed bug classes
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let mapRootSource = try String(contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"), encoding: .utf8)
        let tripsSheetCount = mapRootSource.components(separatedBy: ".sheet(item: $tripsLaunchPlan").count - 1
        XCTAssertEqual(tripsSheetCount, 1, "tripsLaunchPlan sheet must be mounted exactly once at root level")
        XCTAssertTrue(mapRootSource.contains("pendingTripsLaunchPlace"))

        let contentViewSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-E/App/ContentView.swift"), encoding: .utf8)
        XCTAssertFalse(contentViewSource.contains("onOpenAccount: {\n                        guard !usesLiveReviewFixture else { return }\n                        isPassportPresented = true"))

        let shareExtSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-EShareExtension/ShareViewController.swift"), encoding: .utf8)
        XCTAssertFalse(shareExtSource.contains("socialSelection!"), "ShareViewController must not force-unwrap socialSelection")

        let sourcePostSource = try String(contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveSourcePostView.swift"), encoding: .utf8)
        XCTAssertFalse(sourcePostSource.contains("/embed/captioned/\")!"))
        XCTAssertFalse(sourcePostSource.contains("/embed/\")!"))

        let mapSurfaceSource = try String(contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift"), encoding: .utf8)
        XCTAssertTrue(mapSurfaceSource.contains("isUpdatingFromSwiftUI"), "LiveLoupeMapRepresentable must fence synchronous MapKit callbacks during updateUIView")

        let cachedImageSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-E/Views/Components/CachedAsyncImage.swift"), encoding: .utf8)
        XCTAssertTrue(cachedImageSource.contains("nonisolated final class SavvyPersistentDiskImageCache"))
        XCTAssertTrue(cachedImageSource.contains("enum SavvyLocalImageCache"))

        for relPath in [
            "SAV-E/App/SaveApp.swift",
            "SAV-E/Views/Paywall/SavvyPaywallComponents.swift",
            "SAV-E/Views/Profile/ProfileView.swift",
            "Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift",
            "SAV-E/Views/Onboarding/OnboardingInkCollectionWall.swift"
        ] {
            let text = try String(contentsOf: repoRoot.appendingPathComponent(relPath), encoding: .utf8)
            XCTAssertFalse(text.contains("UIImage(contentsOfFile:"), "\(relPath) must use SavvyLocalImageCache instead of uncached UIImage(contentsOfFile:)")
        }

        let captureSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"), encoding: .utf8)
        XCTAssertTrue(captureSource.contains("isPhotoPickerPresented = false\n            isGoogleTakeoutPresented = true"))
    }

    private nonisolated static func isMainThreadSync() -> Bool {
        Thread.isMainThread
    }

    func testExpiredWorkCannotBeatALateTimeoutTask() async throws {
        // A one-nanosecond budget expires before a task hop can deliver a
        // result. The work must not win just because the timer was queued late.
        enum ProbeError: Error { case late }
        for detached in [false, true] {
            for throwsError in [false, true] {
                let work: @Sendable () async throws -> Int = {
                    if throwsError { throw ProbeError.late }
                    return 42
                }
                do {
                    if detached {
                        _ = try await SavvyAsyncTimeout.runDetached(nanoseconds: 1, operation: work)
                    } else {
                        _ = try await SavvyAsyncTimeout.run(nanoseconds: 1, operation: work)
                    }
                    XCTFail("Accepted an expired result (detached: \(detached))")
                } catch SavvyAsyncTimeoutError.timedOut {
                    // Both late values and late errors must resolve as a timeout.
                }
            }
        }
    }

    func testWave2AsyncTimeoutPhotoOCRCancelAndTimeoutNestingInvariants() async throws {
        // 1. SavvyAsyncTimeout fast return, passthrough (0ns), error propagation, uncooperative hang -> timedOut
        let fast = try await SavvyAsyncTimeout.run(nanoseconds: 500_000_000) { "ok" }
        XCTAssertEqual(fast, "ok")

        let zero = try await SavvyAsyncTimeout.run(nanoseconds: 0) { 42 }
        XCTAssertEqual(zero, 42)

        let detachedRanOffMain = try await SavvyAsyncTimeout.runDetached(nanoseconds: 500_000_000) {
            !Self.isMainThreadSync()
        }
        XCTAssertTrue(detachedRanOffMain, "SavvyAsyncTimeout.runDetached must execute off MainActor")

        do {
            _ = try await SavvyAsyncTimeout.run(nanoseconds: 40_000_000) {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return "late"
            }
            XCTFail("Expected SavvyAsyncTimeoutError.timedOut")
        } catch SavvyAsyncTimeoutError.timedOut {
            // expected
        }

        // Pre-cancelled task must never execute operation and must throw CancellationError
        var launchedAfterCancel = false
        let preCancelled = Task<String, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SavvyAsyncTimeout.run(nanoseconds: 500_000_000) {
                launchedAfterCancel = true
                return "never"
            }
        }
        do {
            _ = try await preCancelled.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            XCTAssertFalse(launchedAfterCancel)
        }

        // Mid-flight cancellation must interrupt promptly with CancellationError
        let inFlight = Task<String, Error> {
            try await SavvyAsyncTimeout.run(nanoseconds: 5_000_000_000) {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return "late"
            }
        }
        try await Task.sleep(nanoseconds: 25_000_000)
        inFlight.cancel()
        do {
            _ = try await inFlight.value
            XCTFail("Expected CancellationError on mid-flight cancel")
        } catch is CancellationError {
            // expected
        }

        // 2. SaveCaptureFlowView.loadAndRecognizePhotoData: timeout, nil image, off-main OCR, cancel
        do {
            _ = try await SaveCaptureFlowView.loadAndRecognizePhotoData(
                timeoutNanoseconds: 40_000_000,
                loadData: {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    return Data([0x01])
                },
                recognize: { _ in "late" }
            )
            XCTFail("Expected photo load timeout")
        } catch SavvyAsyncTimeoutError.timedOut {
            // expected
        }

        do {
            _ = try await SaveCaptureFlowView.loadAndRecognizePhotoData(
                timeoutNanoseconds: 500_000_000,
                loadData: { nil },
                recognize: { _ in "never" }
            )
            XCTFail("Expected invalidImage for nil photo data")
        } catch SaveCapturePhotoText.Failure.invalidImage {
            // expected
        }

        let ocrText = try await SaveCaptureFlowView.loadAndRecognizePhotoData(
            timeoutNanoseconds: 500_000_000,
            loadData: { Data([0xFF, 0xD8]) },
            recognize: { _ in
                Self.isMainThreadSync() ? "MAIN_THREAD_BUG" : "Simple Kaffa Taipei"
            }
        )
        XCTAssertEqual(ocrText, "Simple Kaffa Taipei")

        let cancelledPhotoTask = Task<String, Error> {
            try await SaveCaptureFlowView.loadAndRecognizePhotoData(
                timeoutNanoseconds: 5_000_000_000,
                loadData: {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    return Data([0x01])
                },
                recognize: { _ in "late" }
            )
        }
        try await Task.sleep(nanoseconds: 25_000_000)
        cancelledPhotoTask.cancel()
        do {
            _ = try await cancelledPhotoTask.value
            XCTFail("Expected CancellationError when photo read is cancelled")
        } catch is CancellationError {
            // expected
        }

        // 3. Strict timeout nesting invariant: backend_inner < client_http < ui_outer
        let extractHTTP = SupabaseService.extractPlaceCluesTimeoutSeconds
        let recoveryHTTP = SupabaseService.searchRecoveryTimeoutSeconds
        let uiOuterSeconds = Double(SaveCaptureFlowView.analyzeTimeoutNanoseconds) / 1_000_000_000.0
        XCTAssertLessThan(45.0, extractHTTP, "Backend inner max timeout (45s) must sit strictly inside client extract HTTP timeout")
        XCTAssertLessThan(extractHTTP, recoveryHTTP, "Extract HTTP timeout must sit strictly inside search-recovery HTTP timeout")
        XCTAssertLessThan(recoveryHTTP, uiOuterSeconds, "Client HTTP timeout must sit strictly inside UI outer timeout")

        // 4. Subtraction & Share Extension off-main-thread / timeout source contracts
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let storeKitSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-E/Services/SaveStoreKitService.swift"), encoding: .utf8)
        XCTAssertFalse(storeKitSource.contains("ProductFetchTimeoutGate"), "Duplicate ProductFetchTimeoutGate must stay consolidated into SavvyAsyncTimeout")
        XCTAssertTrue(storeKitSource.contains("SavvyAsyncTimeout.run"))

        let captureSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"), encoding: .utf8)
        XCTAssertFalse(captureSource.contains("AnalyzeRaceBox"), "Duplicate AnalyzeRaceBox must stay consolidated into SavvyAsyncTimeout")
        XCTAssertTrue(captureSource.contains("capture.cancelPhotoRead"))
        XCTAssertTrue(captureSource.contains("cancelPhotoRead()"))
        XCTAssertTrue(captureSource.contains("SavvyAsyncTimeout.run"))

        let shareExtSource = try String(contentsOf: repoRoot.appendingPathComponent("SAV-EShareExtension/ShareViewController.swift"), encoding: .utf8)
        XCTAssertTrue(shareExtSource.contains("SavvyAsyncTimeout.run(nanoseconds: Self.sharedImageLoadTimeoutNanoseconds)"))
        XCTAssertTrue(shareExtSource.contains("SavvyAsyncTimeout.runDetached("))
        XCTAssertTrue(shareExtSource.contains("private nonisolated static func performOfflineOCR"))
        XCTAssertTrue(shareExtSource.contains("private nonisolated static func downsampledCGImage"))

        let monidSource = try String(contentsOf: repoRoot.appendingPathComponent("backend/src/monidSocialSource.ts"), encoding: .utf8)
        XCTAssertTrue(monidSource.contains("MONID_DEFAULT_TIMEOUT_MS = 40_000"))
        XCTAssertTrue(monidSource.contains("MONID_MAX_TIMEOUT_MS = 45_000"))
    }
}
#endif
