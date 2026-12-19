#if DEBUG && SAVVY_DATE_PLAN_PHONE_PREVIEW
import Foundation
import MapKit
import XCTest
@testable import SAVE

/// URL policy only: synthetic metadata is never loaded, and says nothing about photo availability.
@MainActor
final class LiveBusinessPhotoSourceTests: XCTestCase {
    private let businessURL = "https://images.example.invalid/redacted-business-front.jpg"
    private let otherBusinessURL = "https://images.example.invalid/redacted-business-interior.jpg"
    private let sourceURL = "https://images.example.invalid/redacted-post-screenshot.jpg"
    private let googleURL = "https://maps.googleapis.com/maps/api/place/photo?maxwidth=400&photo_reference=synthetic-reference"

    func testMissingBusinessMetadataHasNoSelection() {
        let cases: [[String]?] = [nil, [], [" ", "\n\t"]]
        for photos in cases {
            XCTAssertEqual(LiveBusinessPhotoSource.resolve(fixture(photos: photos)), .missingMetadata)
        }
    }

    func testSourceImageAloneCannotBecomeBusinessPhoto() {
        let place = fixture(sourceImage: sourceURL)
        XCTAssertNil(place.businessPhotoUrls)
        XCTAssertNotNil(place.sourceImageUrl)
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), .missingMetadata)
    }

    func testSourceImageEchoIsExcludedEvenInBusinessArray() {
        let place = fixture(photos: ["  \(sourceURL)\n"], sourceImage: "\n\(sourceURL) ")
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), .unsupportedMetadata)
        // A URL's presence in both fields does not establish business-photo provenance.
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(fixture(photos: [businessURL], sourceImage: businessURL)),
                       .unsupportedMetadata)
    }

    func testGooglePlacesPhotosAreProviderRestricted() throws {
        let values = [
            googleURL,
            "https://places.googleapis.com/v1/places/synthetic/photos/synthetic/media",
            "https://lh3.googleusercontent.com/p/synthetic-place-photo"
        ]
        for value in values {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertNil(GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(url),
                         "The real provider gate must recognize the fixture")
            XCTAssertEqual(LiveBusinessPhotoSource.resolve(fixture(photos: [value])), .providerRestricted)
        }
        // The restriction also applies when a provider photo was copied into sourceImageUrl.
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(fixture(photos: [googleURL], sourceImage: googleURL)),
                       .providerRestricted)
    }

    func testUnsupportedAndCredentialedURLsAreNotSelected() {
        let values = [
            "not a URL", "relative/photo.jpg", "https://", "http://",
            "file:///tmp/synthetic-photo.jpg", "ftp://images.example.invalid/photo.jpg",
            "data:image/png;base64,AA==",
            "https://synthetic-user:synthetic-password@images.example.invalid/photo.jpg",
            "https://synthetic-user@images.example.invalid/photo.jpg"
        ]
        for value in values {
            XCTAssertEqual(LiveBusinessPhotoSource.resolve(fixture(photos: [value])), .unsupportedMetadata,
                           "Unsupported synthetic metadata: \(value)")
        }
    }

    func testValidHTTPSBusinessMetadataIsSelectedWithoutChangingPlace() throws {
        let place = fixture(photos: [" \(businessURL)\n"], sourceImage: sourceURL)
        let before = place
        let expected = LiveBusinessPhotoSource.available(try XCTUnwrap(URL(string: businessURL)))
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), expected)
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), expected)
        XCTAssertEqual(place, before)
        XCTAssertEqual(place.businessPhotoUrls, [" \(businessURL)\n"])
        XCTAssertEqual(place.sourceImageUrl, sourceURL)
    }

    func testEligibleBusinessPhotoSurvivesEarlierRejectedCandidates() throws {
        let place = fixture(photos: [" ", "relative/photo.jpg", googleURL, sourceURL, businessURL],
                            sourceImage: sourceURL)
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place),
                       .available(try XCTUnwrap(URL(string: businessURL))))
    }

    func testFirstEligibleBusinessPhotoKeepsSourceOrder() throws {
        let first = fixture(photos: [businessURL, otherBusinessURL])
        let reversed = fixture(photos: [otherBusinessURL, businessURL])
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(first),
                       .available(try XCTUnwrap(URL(string: businessURL))))
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(reversed),
                       .available(try XCTUnwrap(URL(string: otherBusinessURL))))
    }

    func testBundledPhotoRequiresExactAtlasBranchAndNearbyCoordinate() {
        var place = fixture()
        place.providerPlaceId = "osm-node-123"
        let row = catalogRow()
        XCTAssertEqual(LiveBundledBusinessPhoto.match(place, in: [row])?.id, row.id)
        place.providerPlaceId = "poi/node/124"
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
        place.providerPlaceId = row.id
        place.latitude += 0.01
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
    }

    func testUnidentifiedBranchNeedsNameAddressAndWGS84NotOnlyProximity() {
        var place = fixture()
        let row = catalogRow()
        XCTAssertEqual(LiveBundledBusinessPhoto.match(place, in: [row])?.id, row.id)
        place.address = "Fixture Street 2"
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
        place.address = "Fixture Street 1"
        place.name = "Other branch"
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
        place.name = row.name
        place.coordinateSystem = .gcj02
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
    }

    func testSimplifiedProviderSpellingCanMatchTheSameTraditionalBranch() {
        let row = LiveBundledBusinessPhoto(id: "poi/node/88", name: "台灣麵館", point: [121.54, 25.03],
            file: "fixture.jpg", alt: "Fixture", credit: "Fixture", commonsFile: "Fixture.jpg",
            width: 100, height: 100, streetAddress: "景美街5巷2號")
        var place = fixture()
        place.name = "台湾面馆"; place.address = "台北市文山区景美街5巷2号"
        place.latitude = 25.03; place.longitude = 121.54
        XCTAssertEqual(LiveBundledBusinessPhoto.match(place, in: [row])?.id, row.id)
        place.address = "台北市文山区景美街5巷3号"
        XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
    }

    func testPhotoDoesNotBorrowAnotherFloorOrHouseSuffix() {
        let row = catalogRow()
        for address in ["Fixture Street 11", "Fixture Street 1 Floor 2", "Fixture Street 1-1"] {
            var place = fixture(); place.address = address
            XCTAssertNil(LiveBundledBusinessPhoto.match(place, in: [row]))
        }
    }

    func testAmbiguousBranchesDoNotSelectAPhoto() {
        XCTAssertNil(LiveBundledBusinessPhoto.match(fixture(), in: [catalogRow(), catalogRow()]))
        XCTAssertNil(LiveBundledBusinessPhoto.match(fixture(), in: []))
    }

    func testSavedSourceCoverStaysSeparateFromBusinessPhotoAndDoesNotMutatePlace() throws {
        let place = fixture(sourceImage: sourceURL)
        let original = place
        XCTAssertEqual(LiveSavedPlaceCoverSource.resolve(place), .savedSource(try XCTUnwrap(URL(string: sourceURL))))
        XCTAssertTrue(LiveSavedPlaceCoverSource.resolve(place).isSavedSource)
        XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), .missingMetadata)
        XCTAssertEqual(place, original)
    }

    func testSavedCoverPrefersBusinessPhotoAndRejectsUnsafeOrRestrictedSource() throws {
        XCTAssertEqual(LiveSavedPlaceCoverSource.resolve(fixture(photos: [businessURL], sourceImage: sourceURL)),
                       .business(.available(try XCTUnwrap(URL(string: businessURL)))))
        for value in [googleURL, "https://lh3.googleusercontent.com/p/synthetic", "file:///tmp/private.jpg",
                      "http://example.invalid/image.jpg", "https://user:secret@example.invalid/image.jpg", "relative.jpg", ""] {
            XCTAssertEqual(LiveSavedPlaceCoverSource.resolve(fixture(sourceImage: value)), .missing)
        }
        XCTAssertEqual(LiveSavedPlaceCoverSource.resolve(fixture()), .missing)
    }

    func testNonMapSavedCoverAdmitsGoogleBusinessPhotosWithAttributionWhileMapCalloutBlocks() throws {
        let googleCandidates = [
            googleURL,
            "https://places.googleapis.com/v1/places/synthetic/photos/synthetic/media?maxWidthPx=1200",
            "https://lh3.googleusercontent.com/p/synthetic-place-photo"
        ]
        for raw in googleCandidates {
            let expected = try XCTUnwrap(URL(string: raw))
            let place = fixture(photos: [raw])
            // Map callouts stay strictly blocked (Google Maps ToS).
            XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), .providerRestricted)
            // Non-map Saved cover & Place Detail admit Google business photos with mandatory attribution.
            let allowed = LiveSavedPlaceCoverSource.resolve(place, allowsGooglePhotos: true)
            XCTAssertEqual(allowed, .googleBusiness(expected))
            XCTAssertEqual(allowed.url, expected)
            XCTAssertTrue(allowed.requiresGoogleAttribution)
            // When Google Maps platform availability is off, Google photos are withheld.
            XCTAssertEqual(LiveSavedPlaceCoverSource.resolve(place, allowsGooglePhotos: false), .missing)
        }

        // AMap / Mainland China HTTPS photos resolve cleanly on both map callouts and Saved covers without Google attribution.
        for amapRaw in [
            "https://store.is.autonavi.com/showpic/synthetic123",
            "https://aos-comment.amap.com/p/synthetic456.jpg"
        ] {
            let expected = try XCTUnwrap(URL(string: amapRaw))
            let place = fixture(photos: [amapRaw])
            XCTAssertEqual(LiveBusinessPhotoSource.resolve(place), .available(expected))
            let savedCover = LiveSavedPlaceCoverSource.resolve(place, allowsGooglePhotos: false)
            XCTAssertEqual(savedCover, .business(.available(expected)))
            XCTAssertFalse(savedCover.requiresGoogleAttribution)
        }
    }

    func testSavedCoverSourceResolutionPropertyInvariantsAcross100RandomizedURLs() {
        var state: UInt64 = 0x5A77_9407
        func nextInt(_ upper: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state % UInt64(upper))
        }
        let pool = [
            "https://store.is.autonavi.com/showpic/p1.jpg",
            "https://aos-comment.amap.com/p/p2.jpg",
            businessURL,
            googleURL,
            "https://places.googleapis.com/v1/places/p/photos/a/media",
            "https://lh3.googleusercontent.com/p/abc",
            "http://places.googleapis.com/v1/places/p/photos/a/media",
            "https://user:pass@places.googleapis.com/v1/places/p/photos/a/media",
            "file:///tmp/secret.jpg",
            "relative/image.jpg",
            "   "
        ]
        for trial in 0..<100 {
            let count = nextInt(5)
            let photos = (0..<count).map { _ in pool[nextInt(pool.count)] }
            let allowsGoogle = (trial % 2 == 0)
            let place = fixture(photos: photos)

            let mapResult = LiveBusinessPhotoSource.resolve(place)
            if case .available(let url) = mapResult {
                XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url),
                               "Map callout resolver must NEVER admit a Google photo")
                XCTAssertNil(url.user)
                XCTAssertNil(url.password)
            }

            let savedResult = LiveSavedPlaceCoverSource.resolve(place, allowsGooglePhotos: allowsGoogle)
            if let resolvedURL = savedResult.url {
                XCTAssertNil(resolvedURL.user)
                XCTAssertNil(resolvedURL.password)
                let isGoogle = GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(resolvedURL)
                XCTAssertEqual(savedResult.requiresGoogleAttribution, isGoogle,
                               "Google attribution flag must match Google photo URL exactly")
                if isGoogle {
                    XCTAssertTrue(allowsGoogle, "Google photo must never resolve when allowsGooglePhotos == false")
                    XCTAssertEqual(resolvedURL.scheme?.lowercased(), "https")
                }
            } else {
                XCTAssertFalse(savedResult.requiresGoogleAttribution)
            }
        }
    }

    func testRailwayPhotoProxyClientContractAndSameOriginAuthGuard() throws {
        let apiBase = "https://api.savvy.example"
        let v1Photo = try XCTUnwrap(URL(string: "https://places.googleapis.com/v1/places/ChIJ_abc-123/photos/AUc7_xyz-9/media?maxWidthPx=1600"))
        let proxied = try XCTUnwrap(LiveRailwayPlacePhotoClient.proxyPhotoURL(for: v1Photo, apiBaseURL: apiBase, maxWidth: 9000))
        XCTAssertEqual(proxied.scheme, "https")
        XCTAssertEqual(proxied.host, "api.savvy.example")
        XCTAssertEqual(proxied.path, "/v0/places/photo")
        let items = try XCTUnwrap(URLComponents(url: proxied, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first(where: { $0.name == "ref" })?.value, "places/ChIJ_abc-123/photos/AUc7_xyz-9")
        XCTAssertEqual(items.first(where: { $0.name == "maxWidth" })?.value, "1200")
        XCTAssertTrue(LiveRailwayPlacePhotoClient.isProxyPhotoURL(proxied, apiBaseURL: apiBase))

        // Clamp lower bound to 200 and reject path traversal / non-Google hosts.
        let tinyProxied = try XCTUnwrap(LiveRailwayPlacePhotoClient.proxyPhotoURL(for: v1Photo, apiBaseURL: apiBase, maxWidth: 10))
        let tinyItems = try XCTUnwrap(URLComponents(url: tinyProxied, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(tinyItems.first(where: { $0.name == "maxWidth" })?.value, "200")

        for bad in [
            "https://places.googleapis.com/v1/places/../etc/photos/a/media",
            "https://evil.example/v1/places/abc/photos/def/media",
            "http://places.googleapis.com/v1/places/abc/photos/def/media"
        ] {
            let url = try XCTUnwrap(URL(string: bad))
            XCTAssertNil(LiveRailwayPlacePhotoClient.proxyPhotoURL(for: url, apiBaseURL: apiBase), bad)
        }

        // Same-origin auth guard prevents Bearer token leakage to third-party or spoofed hosts.
        XCTAssertFalse(LiveRailwayPlacePhotoClient.isProxyPhotoURL(
            try XCTUnwrap(URL(string: "https://api.savvy.example.evil.test/v0/places/photo?ref=places/a/photos/b")),
            apiBaseURL: apiBase
        ))
        XCTAssertFalse(LiveRailwayPlacePhotoClient.isProxyPhotoURL(
            try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/abc")),
            apiBaseURL: apiBase
        ))

        // Validated resolved URL accepts Railway proxy and public HTTPS AMap URLs, rejects private/HTTP.
        XCTAssertNotNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL(proxied.absoluteString, apiBaseURL: apiBase))
        XCTAssertNotNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL("https://store.is.autonavi.com/showpic/abc", apiBaseURL: apiBase))
        for unsafe in ["http://store.is.autonavi.com/showpic/abc", "https://127.0.0.1/photo.jpg", "https://169.254.169.254/latest", "https://user:pass@store.is.autonavi.com/a"] {
            XCTAssertNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL(unsafe, apiBaseURL: apiBase), unsafe)
        }

        // ResolveRequest omits blank names and preserves coordinates & provider fields.
        let req = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: fixture()))
        XCTAssertEqual(req.name, "Redacted Business")
        XCTAssertEqual(req.latitude, 25.03)
        XCTAssertEqual(req.longitude, 121.54)
    }

    func testMultiPhotoResolveResponseDecodingLegacyRefsAndAmapProviderPlaceIDGuard() async throws {
        let apiBase = "https://save-backend-production.up.railway.app"

        // 1) Widen v1 photo ref > 400 chars (up to 1200) and support legacy: refs.
        let longV1Token = String(repeating: "A", count: 750)
        let longV1URL = try XCTUnwrap(URL(string: "https://places.googleapis.com/v1/places/ChIJLong123/photos/\(longV1Token)/media?maxWidthPx=1200"))
        let proxiedLongV1 = try XCTUnwrap(LiveRailwayPlacePhotoClient.proxyPhotoURL(for: longV1URL, apiBaseURL: apiBase))
        XCTAssertTrue(LiveRailwayPlacePhotoClient.isProxyPhotoURL(proxiedLongV1, apiBaseURL: apiBase))
        XCTAssertNotNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL(proxiedLongV1.absoluteString, apiBaseURL: apiBase))

        let legacyToken = String(repeating: "L", count: 520)
        let legacyURL = try XCTUnwrap(URL(string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=800&photo_reference=\(legacyToken)"))
        let proxiedLegacy = try XCTUnwrap(LiveRailwayPlacePhotoClient.proxyPhotoURL(for: legacyURL, apiBaseURL: apiBase, maxWidth: 600))
        XCTAssertTrue(LiveRailwayPlacePhotoClient.isProxyPhotoURL(proxiedLegacy, apiBaseURL: apiBase))
        let legacyItems = try XCTUnwrap(URLComponents(url: proxiedLegacy, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(legacyItems.first(where: { $0.name == "ref" })?.value, "legacy:\(legacyToken)")
        XCTAssertNotNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL(proxiedLegacy.absoluteString, apiBaseURL: apiBase))

        // Reject malformed / traversal / short / >1200-char refs on proxy URL.
        for badRef in ["legacy:short", "legacy:\(String(repeating: "X", count: 1201))", "../etc/passwd", "places/a/photos/\(String(repeating: "Z", count: 1201))"] {
            let badProxy = "\(apiBase)/v0/places/photo?ref=\(badRef)&maxWidth=800"
            XCTAssertNil(LiveRailwayPlacePhotoClient.validatedResolvedPhotoURL(badProxy, apiBaseURL: apiBase), badRef)
        }

        // 2) Multi-photo ResolveResponse decodes photoUrls + photos + url fallback, dedupes, caps at 6, filters unsafe.
        let json: [String: Any] = [
            "provider": "google_places",
            "url": "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA1&maxWidth=800",
            "photoUrls": [
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA1&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA2&maxWidth=800",
                "http://127.0.0.1/evil.jpg",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA3&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA2&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA4&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA5&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA6&maxWidth=800",
                "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA7&maxWidth=800"
            ],
            "photos": [
                ["url": "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAA1&maxWidth=800", "authorName": "Alice"]
            ],
            "requiresGoogleAttribution": true,
            "attribution": "Google Maps"
        ]
        let decoded = try JSONDecoder().decode(
            LiveRailwayPlacePhotoClient.ResolveResponse.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
        let validated = LiveRailwayPlacePhotoClient.validatedResolvedPhotoURLs(from: decoded, apiBaseURL: apiBase)
        XCTAssertEqual(validated.count, 6)
        XCTAssertEqual(Set(validated.map(\.absoluteString)).count, 6)
        XCTAssertFalse(validated.contains { $0.host == "127.0.0.1" })

        // Backwards compatibility: single-url response without photoUrls still yields [url].
        let legacyPayload = try JSONDecoder().decode(
            LiveRailwayPlacePhotoClient.ResolveResponse.self,
            from: Data(#"{"provider":"amap","url":"https://store.is.autonavi.com/showpic/only1","requiresGoogleAttribution":false}"#.utf8)
        )
        XCTAssertEqual(
            LiveRailwayPlacePhotoClient.validatedResolvedPhotoURLs(from: legacyPayload, apiBaseURL: apiBase).map(\.absoluteString),
            ["https://store.is.autonavi.com/showpic/only1"]
        )

        // 3) Only send providerPlaceId when locationProvider == .amap (never Apple MapKit IDs).
        var applePlace = fixture()
        applePlace.locationProvider = .appleMaps
        applePlace.providerPlaceId = "I9876543210APPLE"
        let appleReq = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: applePlace))
        XCTAssertNil(appleReq.providerPlaceId)
        XCTAssertEqual(appleReq.locationProvider, "apple_maps")

        var amapPlace = fixture()
        amapPlace.locationProvider = .amap
        amapPlace.providerPlaceId = "B00155L4J9"
        let amapReq = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: amapPlace))
        XCTAssertEqual(amapReq.providerPlaceId, "B00155L4J9")
        XCTAssertEqual(amapReq.locationProvider, "amap")

        // 4) Auth headers prefer Bearer token and fall back to X-SAVE-Guest-Token when unavailable.
        let bearerHeaders = await LiveRailwayPlacePhotoClient.authHeaders(
            accessTokenProvider: { "privy-jwt-123" },
            guestTokenProvider: { "guest-tok-999" }
        )
        XCTAssertEqual(bearerHeaders, ["Authorization": "Bearer privy-jwt-123"])

        let guestHeaders = await LiveRailwayPlacePhotoClient.authHeaders(
            accessTokenProvider: { throw URLError(.userAuthenticationRequired) },
            guestTokenProvider: { "guest-tok-999" }
        )
        XCTAssertEqual(guestHeaders, ["X-SAVE-Guest-Token": "guest-tok-999"])
    }

    func testPhotoHydratorMultiPhotoSavedAndUnsavedPOIsAndShortErrorCooldown() async throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var calls = 0
        var scriptedOutcomes: [LiveRailwayPlacePhotoClient.ResolveOutcome] = [
            .transientError,
            .resolved(.init(
                urls: (1...6).map { URL(string: "https://store.is.autonavi.com/showpic/p\($0).jpg")! },
                requiresGoogleAttribution: false
            )),
            .notFound,
            .resolved(.init(
                urls: [URL(string: "https://store.is.autonavi.com/showpic/recovered.jpg")!],
                requiresGoogleAttribution: false
            ))
        ]
        let hydrator = LiveSavedPlacePhotoHydrator(
            railwayResolver: { _ in
                calls += 1
                return scriptedOutcomes.isEmpty ? .notFound : scriptedOutcomes.removeFirst()
            },
            localEnricher: { _ in nil },
            socialPreviewLoader: { _ in nil },
            nowProvider: { now }
        )

        // 1) Transient error uses 15s cooldown (not 300s) and succeeds on retry after 16s.
        let saved = fixture(photos: nil, sourceImage: nil)
        let first = await hydrator.resolveIfNeeded(for: saved)
        XCTAssertTrue(first.isEmpty)
        XCTAssertEqual(calls, 1)

        // Still inside 15s cooldown -> does not hammer backend.
        now.addTimeInterval(10)
        _ = await hydrator.resolveIfNeeded(for: saved)
        XCTAssertEqual(calls, 1)

        // Past 15s cooldown -> retries and hydrates all 6 photos!
        now.addTimeInterval(6)
        let hydrated = await hydrator.resolveIfNeeded(for: saved)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(hydrated.count, 6)
        XCTAssertEqual(hydrator.resolvedPhotos(for: saved).count, 6)
        XCTAssertEqual(hydrator.resolvedPhoto(for: saved), hydrated.first)

        // 2) Confirmed 404 uses 60s cooldown and works for unsaved MapKit POIs too!
        let mkItem = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 31.2304, longitude: 121.4737)))
        mkItem.name = "Unsaved Map POI"
        let unsavedPin = try XCTUnwrap(LiveMapPlace.search(mkItem))
        let miss = await hydrator.resolveIfNeeded(for: unsavedPin.place)
        XCTAssertTrue(miss.isEmpty)
        XCTAssertEqual(calls, 3)

        now.addTimeInterval(30)
        _ = await hydrator.resolveIfNeeded(for: unsavedPin.place)
        XCTAssertEqual(calls, 3)

        now.addTimeInterval(31)
        let recovered = await hydrator.resolveIfNeeded(for: unsavedPin.place)
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(recovered.map(\.absoluteString), ["https://store.is.autonavi.com/showpic/recovered.jpg"])
    }

    func testPlan1MapPinPhotoPriorityTiersAndStrictG6GoogleRejection() throws {
        let apiBase = "https://save-backend-production.up.railway.app"
        let amapURL = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/amap-front.jpg"))
        let hydratedAmapURL = try XCTUnwrap(URL(string: "https://aos-comment.amap.com/p/hydrated-shop.jpg"))
        let socialCoverURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/ramen-cover.jpg"))
        let railwayProxyV1 = "\(apiBase)/v0/places/photo?ref=places/ChIJ_test/photos/ABC123&maxWidth=800"
        let railwayProxyLegacy = "\(apiBase)/v0/places/photo?ref=legacy:AAAAAAAAAAAA1&maxWidth=800"

        // Tier 1: verified non-Google business photo beats social cover & Look Around.
        let tier1Direct = fixture(photos: [amapURL.absoluteString], sourceImage: socialCoverURL.absoluteString)
        let resolvedTier1 = LiveMapPinPhotoSource.resolve(tier1Direct, apiBaseURL: apiBase)
        XCTAssertEqual(resolvedTier1, .verifiedBusiness(amapURL))
        XCTAssertFalse(resolvedTier1.isPostPreviewImage)
        XCTAssertFalse(LiveMapPinPhotoSource.bundled(catalogRow()).isPostPreviewImage)

        // Tier 1 (hydrated AMap) beats social cover.
        let tier1Hydrated = fixture(photos: [googleURL], sourceImage: socialCoverURL.absoluteString)
        let resolvedHydrated = LiveMapPinPhotoSource.resolve(tier1Hydrated, hydratedNonGoogleURLs: [hydratedAmapURL], apiBaseURL: apiBase)
        XCTAssertEqual(resolvedHydrated, .verifiedBusiness(hydratedAmapURL))
        XCTAssertFalse(resolvedHydrated.isPostPreviewImage)

        // Tier 2: user's saved social cover (IG/Threads/XHS food photo) resolves legally on MapKit when business photos are Google-only,
        // and is explicitly distinguished as post-preview imagery (never a verified branch photo).
        let tier2Social = fixture(photos: [googleURL, railwayProxyV1], sourceImage: socialCoverURL.absoluteString)
        let resolvedTier2 = LiveMapPinPhotoSource.resolve(
            tier2Social,
            hydratedNonGoogleURLs: [try XCTUnwrap(URL(string: railwayProxyV1))],
            apiBaseURL: apiBase
        )
        XCTAssertEqual(resolvedTier2, .savedSourceImage(socialCoverURL))
        XCTAssertTrue(resolvedTier2.isPostPreviewImage)

        // Tier 3: non-Mainland valid coordinate (Taipei) with only Google/proxy URLs falls through to Look Around (NEVER Google!).
        let tier3Taipei = fixture(photos: [googleURL, railwayProxyV1, railwayProxyLegacy], sourceImage: railwayProxyV1)
        let resolvedTier3 = LiveMapPinPhotoSource.resolve(
            tier3Taipei,
            hydratedNonGoogleURLs: [
                try XCTUnwrap(URL(string: googleURL)),
                try XCTUnwrap(URL(string: railwayProxyV1)),
                try XCTUnwrap(URL(string: railwayProxyLegacy))
            ],
            apiBaseURL: apiBase
        )
        XCTAssertEqual(resolvedTier3, .lookAroundEligible)
        XCTAssertFalse(resolvedTier3.isPostPreviewImage)

        // Tier 4: Mainland China coordinate (Beijing) skips Look Around -> compact category icon.
        var beijingPlace = fixture(photos: [googleURL, railwayProxyV1], sourceImage: googleURL)
        beijingPlace.latitude = 39.9042
        beijingPlace.longitude = 116.4074
        let resolvedTier4 = LiveMapPinPhotoSource.resolve(beijingPlace, apiBaseURL: apiBase)
        XCTAssertEqual(resolvedTier4, .categoryIcon)
        XCTAssertFalse(resolvedTier4.isPostPreviewImage)

        // Invalid (0, 0) coordinate skips Look Around -> compact category icon.
        var invalidCoordPlace = fixture()
        invalidCoordPlace.latitude = 0
        invalidCoordPlace.longitude = 0
        XCTAssertEqual(LiveMapPinPhotoSource.resolve(invalidCoordPlace, apiBaseURL: apiBase), .categoryIcon)
    }

    func testPlan1MapPinPhotoSourcePropertyInvariantsAcross150RandomizedInputs() {
        let apiBase = "https://save-backend-production.up.railway.app"
        var state: UInt64 = 0x51A1_2026_6601
        func nextInt(_ upper: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state % UInt64(upper))
        }
        let rawPool = [
            "https://store.is.autonavi.com/showpic/ok1.jpg",
            "https://scontent.cdninstagram.com/v/ok2.jpg",
            googleURL,
            "https://places.googleapis.com/v1/places/ChIJ123/photos/P1/media",
            "https://lh3.googleusercontent.com/p/photo-1",
            "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/P1&maxWidth=800",
            "https://other.proxy.example/v0/places/photo?ref=legacy:AAAAAAAAAA1&maxWidth=800",
            "http://store.is.autonavi.com/showpic/insecure.jpg",
            "https://127.0.0.1/private.jpg",
            "https://user:pass@store.is.autonavi.com/secret.jpg",
            ""
        ]
        let coords: [(Double, Double, Bool)] = [
            (25.0330, 121.5654, false), // Taipei (non-Mainland)
            (35.6762, 139.6503, false), // Tokyo (non-Mainland)
            (39.9042, 116.4074, true),  // Beijing (Mainland)
            (31.2304, 121.4737, true),  // Shanghai (Mainland)
            (0.0, 0.0, true)            // Invalid (not Look Around eligible)
        ]

        for trial in 0..<150 {
            let (lat, lon, blocksLookAround) = coords[nextInt(coords.count)]
            let bizCount = nextInt(4)
            let biz = (0..<bizCount).map { _ in rawPool[nextInt(rawPool.count)] }
            let hydrated = (0..<nextInt(3)).compactMap { _ in URL(string: rawPool[nextInt(rawPool.count)]) }
            let sourceImg = nextInt(2) == 0 ? rawPool[nextInt(rawPool.count)] : nil

            var place = fixture(photos: biz, sourceImage: sourceImg)
            place.latitude = lat
            place.longitude = lon

            let resolved = LiveMapPinPhotoSource.resolve(place, hydratedNonGoogleURLs: hydrated, apiBaseURL: apiBase)
            switch resolved {
            case .verifiedBusiness(let url), .savedSourceImage(let url):
                XCTAssertEqual(url.scheme?.lowercased(), "https", "Trial \(trial)")
                XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url), "G6 violation on trial \(trial)")
                XCTAssertFalse(LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBase), "Proxy leak on trial \(trial)")
                XCTAssertNotEqual(url.path.lowercased(), "/v0/places/photo", "Proxy path leak on trial \(trial)")
                XCTAssertNil(url.user)
                XCTAssertNil(url.password)
            case .lookAroundEligible:
                XCTAssertFalse(blocksLookAround, "Mainland/invalid coordinate must never trigger Look Around (trial \(trial))")
            case .bundled, .categoryIcon:
                break
            }
        }
    }

    func testMapLookAroundCacheSkipsMainlandCachesPositiveNegativeAndBoundsConcurrency() async {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var loadCalls = 0
        var active = 0
        var peakConcurrent = 0
        let sampleImage = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        var outcomes: [String: [LiveMapLookAroundCache.LoadOutcome]] = [:]

        let cache = LiveMapLookAroundCache(
            maxConcurrent: 3,
            loader: { coord in
                loadCalls += 1
                active += 1
                peakConcurrent = max(peakConcurrent, active)
                defer { active -= 1 }
                try? await Task.sleep(for: .milliseconds(30))
                let key = LiveMapLookAroundCache.cacheKey(for: coord)
                if var list = outcomes[key], !list.isEmpty {
                    let next = list.removeFirst()
                    outcomes[key] = list
                    return next
                }
                return .image(sampleImage)
            },
            nowProvider: { now }
        )

        // 1) Mainland China & invalid coordinates skip loader completely.
        let beijing = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)
        let shanghai = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let zero = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let nan = CLLocationCoordinate2D(latitude: .nan, longitude: 121.5)
        for skipped in [beijing, shanghai, zero, nan] {
            XCTAssertFalse(LiveMapLookAroundCache.isEligibleCoordinate(skipped))
            let img = await cache.snapshot(for: skipped)
            XCTAssertNil(img)
        }
        XCTAssertEqual(loadCalls, 0)

        // 2) Positive hit is cached in memory and does not re-invoke loader.
        let taipeiA = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)
        let img1 = await cache.snapshot(for: taipeiA)
        XCTAssertNotNil(img1)
        XCTAssertNotNil(cache.cachedImage(for: taipeiA))
        XCTAssertEqual(loadCalls, 1)
        let img2 = await cache.snapshot(for: taipeiA)
        XCTAssertNotNil(img2)
        XCTAssertEqual(loadCalls, 1)

        // 3) 60-minute negative cache on unavailable scene, recovers after 60m.
        let taipeiMiss = CLLocationCoordinate2D(latitude: 25.0420, longitude: 121.5310)
        outcomes[LiveMapLookAroundCache.cacheKey(for: taipeiMiss)] = [.unavailable, .image(sampleImage)]
        let miss1 = await cache.snapshot(for: taipeiMiss)
        XCTAssertNil(miss1)
        XCTAssertTrue(cache.isNegativelyCached(for: taipeiMiss))
        XCTAssertEqual(loadCalls, 2)

        now.addTimeInterval(59 * 60)
        let miss2 = await cache.snapshot(for: taipeiMiss)
        XCTAssertNil(miss2)
        XCTAssertEqual(loadCalls, 2, "Must stay negatively cached for 60 minutes")

        now.addTimeInterval(2 * 60)
        let recovered = await cache.snapshot(for: taipeiMiss)
        XCTAssertNotNil(recovered)
        XCTAssertEqual(loadCalls, 3)

        // 4) Cancelled load must NOT poison the negative cache.
        let taipeiCancel = CLLocationCoordinate2D(latitude: 25.0510, longitude: 121.5220)
        outcomes[LiveMapLookAroundCache.cacheKey(for: taipeiCancel)] = [.cancelled, .image(sampleImage)]
        let cancelled = await cache.snapshot(for: taipeiCancel)
        XCTAssertNil(cancelled)
        XCTAssertFalse(cache.isNegativelyCached(for: taipeiCancel))
        let afterCancel = await cache.snapshot(for: taipeiCancel)
        XCTAssertNotNil(afterCancel)

        // 5) Bounded concurrency never exceeds maxConcurrent (3).
        let batchCoords = (0..<8).map { i in
            CLLocationCoordinate2D(latitude: 25.0600 + Double(i) * 0.002, longitude: 121.5100)
        }
        await withTaskGroup(of: UIImage?.self) { group in
            for coord in batchCoords {
                group.addTask { await cache.snapshot(for: coord) }
            }
            for await img in group {
                XCTAssertNotNil(img)
            }
        }
        XCTAssertLessThanOrEqual(peakConcurrent, 3, "Look Around concurrency must be bounded to <= 3")
    }

    func testSavedSurfaceAllowsRailwayProxiedGooglePhotosForNonMainlandVenuesWhileGPSIsCN() throws {
        let apiBase = "https://save-backend-production.up.railway.app"
        let v1Google = "https://places.googleapis.com/v1/places/ChIJTaipeiRamen/photos/AUc_ramen_photo_1/media?maxWidthPx=1200"
        let lh3Google = "https://lh3.googleusercontent.com/p/unproxyable-photo"
        let amapPhoto = "https://store.is.autonavi.com/showpic/beijing-shop.jpg"

        // Taipei venue (non-Mainland) while phone GPS is in CN (`mapsPlatformAllowed == false`):
        let taipeiV1 = fixture(photos: [v1Google])
        XCTAssertTrue(LiveSavedPlaceCoverSource.allowsRailwayProxiedGooglePhotos(
            for: taipeiV1, mapsPlatformAllowed: false, apiBaseURL: apiBase
        ))
        let taipeiCover = LiveSavedPlaceCoverSource.resolveForSavedSurface(
            taipeiV1, mapsPlatformAllowed: false, apiBaseURL: apiBase
        )
        XCTAssertEqual(taipeiCover, .googleBusiness(try XCTUnwrap(URL(string: v1Google))))
        XCTAssertTrue(taipeiCover.requiresGoogleAttribution)

        let taipeiAll = LiveSavedPlaceCoverSource.resolveAllForSavedSurface(
            taipeiV1, mapsPlatformAllowed: false, apiBaseURL: apiBase
        )
        XCTAssertEqual(taipeiAll.urls.count, 1)
        XCTAssertTrue(LiveRailwayPlacePhotoClient.isProxyPhotoURL(taipeiAll.urls[0], apiBaseURL: apiBase))
        XCTAssertTrue(taipeiAll.requiresGoogleAttribution)

        // Unproxyable lh3 URL returns .missing while GPS is CN so Railway hydrator can fetch fresh proxy URLs.
        let taipeiLH3 = fixture(photos: [lh3Google])
        XCTAssertEqual(
            LiveSavedPlaceCoverSource.resolveForSavedSurface(taipeiLH3, mapsPlatformAllowed: false, apiBaseURL: apiBase),
            .missing
        )

        // Mainland China venue (Beijing) while GPS is CN: Google photos remain strictly withheld; AMap works.
        var beijingGoogle = fixture(photos: [v1Google])
        beijingGoogle.latitude = 39.9042
        beijingGoogle.longitude = 116.4074
        XCTAssertFalse(LiveSavedPlaceCoverSource.allowsRailwayProxiedGooglePhotos(
            for: beijingGoogle, mapsPlatformAllowed: false, apiBaseURL: apiBase
        ))
        XCTAssertEqual(
            LiveSavedPlaceCoverSource.resolveForSavedSurface(beijingGoogle, mapsPlatformAllowed: false, apiBaseURL: apiBase),
            .missing
        )

        var beijingAmap = fixture(photos: [amapPhoto])
        beijingAmap.latitude = 39.9042
        beijingAmap.longitude = 116.4074
        let beijingCover = LiveSavedPlaceCoverSource.resolveForSavedSurface(
            beijingAmap, mapsPlatformAllowed: false, apiBaseURL: apiBase
        )
        XCTAssertEqual(beijingCover, .business(.available(try XCTUnwrap(URL(string: amapPhoto)))))
        XCTAssertFalse(beijingCover.requiresGoogleAttribution)
    }

    func testMapPinImageStorePrefetchesAMapSocialAndLookAroundFallbackWithoutSelectionAndBlocksGoogle() async throws {
        let apiBase = "https://save-backend-production.up.railway.app"
        let amapImage = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let socialImage = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let lookAroundImage = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.green.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }

        let amapURL = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/beijing-hotpot.jpg"))
        let socialURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/taipei-ramen.jpg"))
        let expiredSocialURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/expired-404.jpg"))
        let proxyURL = "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/abc&maxWidth=800"

        var fetchedURLs: [URL] = []
        var lookAroundCoords: [CLLocationCoordinate2D] = []

        let store = LiveMapPinImageStore(
            apiBaseURL: apiBase,
            remoteImageLoader: { url in
                await MainActor.run { fetchedURLs.append(url) }
                if url == amapURL { return amapImage }
                if url == socialURL { return socialImage }
                if url == expiredSocialURL { return nil }
                return nil
            },
            amapHydrator: { place in
                // Even if hydrator erroneously returns a Google proxy URL alongside AMap, G6 filter rejects it.
                [URL(string: proxyURL)!, amapURL]
            },
            lookAroundLoader: { coord in
                lookAroundCoords.append(coord)
                return lookAroundImage
            }
        )

        // 1) Mainland China pin with no direct businessPhotoUrls -> hydrates AMap & populates loadedImages without tap.
        var beijing = fixture(id: UUID(), photos: [googleURL, proxyURL], sourceImage: nil)
        beijing.latitude = 39.9042
        beijing.longitude = 116.4074
        let beijingPin = try XCTUnwrap(LiveMapPlace.saved(beijing))

        // 2) Taipei pin with map-safe social cover + Google business photo -> renders post-preview (`isPostPreview == true`).
        var taipeiSocial = fixture(id: UUID(), photos: [googleURL, proxyURL], sourceImage: socialURL.absoluteString)
        taipeiSocial.latitude = 25.0330
        taipeiSocial.longitude = 121.5654
        let taipeiSocialPin = try XCTUnwrap(LiveMapPlace.saved(taipeiSocial))

        // 3) Taipei pin with expired social cover -> falls back cleanly to Apple Look Around (`isPostPreview == false`).
        var taipeiExpired = fixture(id: UUID(), photos: [googleURL], sourceImage: expiredSocialURL.absoluteString)
        taipeiExpired.latitude = 25.0418
        taipeiExpired.longitude = 121.5350
        let taipeiExpiredPin = try XCTUnwrap(LiveMapPlace.saved(taipeiExpired))

        XCTAssertTrue(store.loadedImages.isEmpty)
        await store.prefetch(pins: [beijingPin, taipeiSocialPin, taipeiExpiredPin])

        let beijingVisual = try XCTUnwrap(store.loadedImages[beijing.id])
        XCTAssertTrue(beijingVisual.image === amapImage)
        XCTAssertFalse(beijingVisual.isPostPreview)
        XCTAssertGreaterThan(beijingVisual.version, 0)

        let socialVisual = try XCTUnwrap(store.loadedImages[taipeiSocial.id])
        XCTAssertTrue(socialVisual.image === socialImage)
        XCTAssertTrue(socialVisual.isPostPreview)

        let lookAroundVisual = try XCTUnwrap(store.loadedImages[taipeiExpired.id])
        XCTAssertTrue(lookAroundVisual.image === lookAroundImage)
        XCTAssertFalse(lookAroundVisual.isPostPreview)

        // Strict G6 verification: remote loader NEVER touched Google or Railway proxy URLs.
        for url in fetchedURLs {
            XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url))
            XCTAssertFalse(LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBase))
            XCTAssertNotEqual(url.path.lowercased(), "/v0/places/photo")
        }
        // Look Around only fired for the Taipei pin whose social cover failed (never Beijing).
        XCTAssertEqual(lookAroundCoords.count, 1)
    }

    func testMapPinImageStoreRespectsViewportCap24Concurrency4AndThumbnailDecode() async throws {
        let sampleImage = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
        }
        let pngData = try XCTUnwrap(sampleImage.pngData())
        let decoded = try XCTUnwrap(LiveMapPinImageStore.decodeThumbnail(from: pngData, maxPixelSize: 120))
        XCTAssertLessThanOrEqual(max(decoded.size.width * decoded.scale, decoded.size.height * decoded.scale), 120.5)

        // 54 Taipei pins (> maxPrefetchPins=48) + 10 Beijing pins; viewport centered on Taipei must select strictly maxPrefetchPins Taipei pins nearest center.
        let taipeiCount = LiveMapPinImageStore.maxPrefetchPins + 6
        let taipeiPins: [LiveMapPlace] = (0..<taipeiCount).compactMap { i in
            var p = fixture(id: UUID(), photos: ["https://store.is.autonavi.com/showpic/t-\(i).jpg"])
            p.latitude = 25.0330 + Double(i) * 0.0005
            p.longitude = 121.5654
            return LiveMapPlace.saved(p)
        }
        let beijingPins: [LiveMapPlace] = (0..<10).compactMap { i in
            var p = fixture(id: UUID(), photos: ["https://store.is.autonavi.com/showpic/b-\(i).jpg"])
            p.latitude = 39.9042 + Double(i) * 0.001
            p.longitude = 116.4074
            return LiveMapPlace.saved(p)
        }
        let taipeiRegion = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654),
            span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06)
        )
        let selected = LiveMapPinImageStore.selectViewportPins(
            from: beijingPins + taipeiPins,
            visibleRegion: taipeiRegion
        )
        XCTAssertEqual(selected.count, LiveMapPinImageStore.maxPrefetchPins)
        XCTAssertEqual(selected.first?.place.id, taipeiPins[0].place.id, "Nearest pin to viewport center must prefetch first")
        XCTAssertTrue(selected.allSatisfy { !ChinaCoordinateTransform.isInsideMainlandChina(latitude: $0.place.latitude, longitude: $0.place.longitude) })

        // Verify default concurrency cap <= maxConcurrentFetches (6) and prefetch cap <= maxPrefetchPins (48) across 54 pins.
        var active = 0
        var peakConcurrent = 0
        var totalLoads = 0
        let store = LiveMapPinImageStore(
            remoteImageLoader: { _ in
                await MainActor.run {
                    active += 1
                    totalLoads += 1
                    peakConcurrent = max(peakConcurrent, active)
                }
                try? await Task.sleep(for: .milliseconds(25))
                await MainActor.run { active -= 1 }
                return decoded
            }
        )

        await store.prefetch(pins: taipeiPins)
        XCTAssertEqual(totalLoads, LiveMapPinImageStore.maxPrefetchPins)
        XCTAssertEqual(store.loadedImages.count, LiveMapPinImageStore.maxPrefetchPins)
        XCTAssertLessThanOrEqual(peakConcurrent, LiveMapPinImageStore.maxConcurrentFetches, "Pin thumbnail concurrency must stay bounded at <= maxConcurrentFetches")
    }

    func testMapPinImageStoreNeverDropsStillVisiblePinAcrossRapidCancelAndReplacementPrefetch() async throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let sharedURL = "https://store.is.autonavi.com/showpic/still-visible.jpg"
        let offscreenURL = "https://store.is.autonavi.com/showpic/panned-away.jpg"

        var placeA = fixture(id: UUID(), photos: [sharedURL])
        placeA.latitude = 25.0330; placeA.longitude = 121.5654
        let pinA = try XCTUnwrap(LiveMapPlace.saved(placeA))

        var placeB = fixture(id: UUID(), photos: [offscreenURL])
        placeB.latitude = 25.0390; placeB.longitude = 121.5690
        let pinB = try XCTUnwrap(LiveMapPlace.saved(placeB))

        let store = LiveMapPinImageStore(
            remoteImageLoader: { url in
                do {
                    try await Task.sleep(for: .milliseconds(60))
                } catch {
                    return nil
                }
                return url.absoluteString == sharedURL ? img : img
            }
        )

        // Start initial viewport prefetch with [pinA, pinB], cancel it mid-flight (simulating pan/zoom),
        // and immediately start a replacement prefetch keeping [pinA] visible.
        let first = Task { @MainActor in
            await store.prefetch(pins: [pinA, pinB])
        }
        try await Task.sleep(for: .milliseconds(15))
        first.cancel()
        let second = Task { @MainActor in
            await store.prefetch(pins: [pinA])
        }
        await first.value
        await second.value

        let loadedA = try XCTUnwrap(store.loadedImages[pinA.place.id],
                                    "Still-visible pin must never be stranded when prior viewport prefetch is cancelled")
        XCTAssertTrue(loadedA.image === img)
        XCTAssertFalse(loadedA.isPostPreview)
    }

    private func catalogRow() -> LiveBundledBusinessPhoto {
        LiveBundledBusinessPhoto(id: "poi/node/123", name: "Redacted Business", point: [121.54, 25.03],
                                 file: "fixture.jpg", alt: "Fixture", credit: "Fixture attribution",
                                 commonsFile: "Fixture.jpg", width: 600, height: 800,
                                 streetAddress: "Fixture Street 1")
    }

    private func fixture(id: UUID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!,
                         photos: [String]? = nil, sourceImage: String? = nil) -> Place {
        Place(id: id,
              name: "Redacted Business", address: "Fixture Street 1", latitude: 25.03, longitude: 121.54,
              googlePlaceId: nil, category: .cafe, status: .wantToGo, rating: nil, note: nil,
              sourceUrl: nil, sourcePlatform: .other, coordinateSystem: .wgs84,
              sourceImageUrl: sourceImage, businessPhotoUrls: photos,
              extractedDishes: nil, priceRange: nil, recommender: nil, googleRating: nil,
              googlePriceLevel: nil, openingHours: nil,
              createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testBuildResolveRequestMapSafeOnlySetsFlagSourceUrlAndOmitsGooglePlaceId() throws {
        var place = fixture(id: UUID(), photos: [], sourceImage: nil)
        place.googlePlaceId = "ChIJTaipei123"
        place.sourceUrl = "https://www.instagram.com/p/TaipeiRamen123/"

        let mapSafe = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: place, mapSafeOnly: true))
        XCTAssertEqual(mapSafe.mapSafeOnly, true)
        XCTAssertEqual(mapSafe.sourceUrl, "https://www.instagram.com/p/TaipeiRamen123/")
        XCTAssertNil(mapSafe.googlePlaceId, "mapSafeOnly requests must not pass googlePlaceId")

        let detail = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: place, mapSafeOnly: false))
        XCTAssertNil(detail.mapSafeOnly)
        XCTAssertNil(detail.sourceUrl)
        XCTAssertEqual(detail.googlePlaceId, "ChIJTaipei123")
    }

    func testMapPinImageStorePrefetchesPublicVenueMatchedSavedCoverAndGlobalMapSafeHydratorWithStrictG6() async throws {
        let apiBase = "https://api.savvy.example"
        let publicCoverURL = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/taipei-public-cover.jpg"))
        let wikiURL = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Taipei_101.jpg/320px-Taipei_101.jpg"))
        let googleCDNURL = try XCTUnwrap(URL(string: "https://lh3.googleusercontent.com/p/AF1QipEvilLeak"))
        let proxyURL = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/abc&maxWidth=800"))

        func solidImage(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            }
        }
        let publicImage = solidImage(.systemOrange)
        let wikiImage = solidImage(.systemTeal)

        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let futureExpiry = formatter.string(from: now.addingTimeInterval(3600))
        let verifiedAt = formatter.string(from: now.addingTimeInterval(-60))

        let publicPlace = LivePublicDiscoveryPlace(
            provider: "apple_maps",
            providerPlaceID: "apple-fika-1",
            name: "Fika Fika Cafe",
            address: "台北市中山區伊通街33號",
            latitude: 25.0504,
            longitude: 121.5349,
            coordinateSystem: "WGS84",
            category: "cafe"
        )
        let publicPost = LivePublicDiscoveryPost(
            id: "instagram:FikaPost1",
            platform: "instagram",
            sourceURL: "https://www.instagram.com/p/FikaPost1/",
            authorName: "Foodie",
            authorHandle: "foodie_tw",
            title: "Fika Fika pour over",
            publishedAt: verifiedAt,
            verifiedAt: verifiedAt,
            visibility: "public",
            locationEvidence: "reviewed_match",
            cover: LivePublicDiscoveryCover(url: publicCoverURL.absoluteString, expiresAt: futureExpiry, permission: "public"),
            place: publicPlace,
            highlightRank: 1,
            multiVenue: false,
            publishedOn: nil
        )
        let publicVenue = LivePublicDiscoveryVenue(id: "apple_maps:apple-fika-1", place: publicPlace, posts: [publicPost])
        let publicPin = try XCTUnwrap(LiveMapPlace.discovery(publicVenue))

        // Saved pin matching the publicVenue by normalized name + <150m (no providerPlaceId).
        var savedNearMatch = fixture(id: UUID(), photos: [googleCDNURL.absoluteString], sourceImage: nil)
        savedNearMatch.name = "  fika fika cafe "
        savedNearMatch.latitude = 25.0506
        savedNearMatch.longitude = 121.5351
        let savedNearPin = try XCTUnwrap(LiveMapPlace.saved(savedNearMatch))

        // Saved pin with same name but > 500m away must NOT borrow the publicVenue cover.
        var savedFarSameName = fixture(id: UUID(), photos: [], sourceImage: nil)
        savedFarSameName.name = "Fika Fika Cafe"
        savedFarSameName.latitude = 25.0590
        savedFarSameName.longitude = 121.5351
        let savedFarPin = try XCTUnwrap(LiveMapPlace.saved(savedFarSameName))

        // Taipei pin with no direct/public/source cover -> resolves via global mapSafeHydrator (Wikimedia), rejecting Google/proxy leaks.
        var taipeiWikiPlace = fixture(id: UUID(), photos: [googleCDNURL.absoluteString], sourceImage: nil)
        taipeiWikiPlace.name = "台北101觀景台"
        taipeiWikiPlace.latitude = 25.0339
        taipeiWikiPlace.longitude = 121.5645
        let taipeiWikiPin = try XCTUnwrap(LiveMapPlace.saved(taipeiWikiPlace))

        let coverMap = LiveInteractiveMapSurface.buildPublicCoverURLByPlaceID(
            pins: [publicPin, savedNearPin, savedFarPin, taipeiWikiPin],
            publicVenues: [publicVenue],
            now: now,
            apiBaseURL: apiBase
        )
        XCTAssertEqual(coverMap[publicPin.place.id], publicCoverURL)
        XCTAssertEqual(coverMap[savedNearPin.place.id], publicCoverURL)
        XCTAssertNil(coverMap[savedFarPin.place.id], "Same-name venue > 150m away must not borrow cover")
        XCTAssertNil(coverMap[taipeiWikiPin.place.id])

        var fetchedURLs: [URL] = []
        let store = LiveMapPinImageStore(
            apiBaseURL: apiBase,
            remoteImageLoader: { url in
                await MainActor.run { fetchedURLs.append(url) }
                if url == publicCoverURL { return publicImage }
                if url == wikiURL { return wikiImage }
                return nil
            },
            mapSafeHydrator: { place in
                if place.id == taipeiWikiPlace.id {
                    // Simulate a misbehaving server returning Google + proxy alongside Wikimedia; G6 must reject the Google/proxy URLs.
                    return [googleCDNURL, proxyURL, wikiURL]
                }
                return []
            },
            lookAroundLoader: { _ in nil }
        )

        let groupBefore = LiveExplorePinGroup(pins: [taipeiWikiPin], center: taipeiWikiPin.coordinate)
        let idBefore = LiveInteractiveMapSurface.renderableGroupID(
            group: groupBefore,
            epoch: 0,
            visualVersion: store.visual(for: taipeiWikiPin)?.version ?? 0
        )
        XCTAssertTrue(idBefore.hasSuffix(":v0"))

        await store.prefetch(
            pins: [publicPin, savedNearPin, taipeiWikiPin],
            publicCoverURLs: coverMap
        )

        let publicVisual = try XCTUnwrap(store.visual(for: publicPin))
        XCTAssertTrue(publicVisual.image === publicImage)
        XCTAssertFalse(publicVisual.isPostPreview)

        let savedNearVisual = try XCTUnwrap(store.visual(for: savedNearPin))
        XCTAssertTrue(savedNearVisual.image === publicImage)

        let wikiVisual = try XCTUnwrap(store.visual(for: taipeiWikiPin))
        XCTAssertTrue(wikiVisual.image === wikiImage)
        XCTAssertGreaterThan(wikiVisual.version, 0)

        let idAfter = LiveInteractiveMapSurface.renderableGroupID(
            group: groupBefore,
            epoch: 0,
            visualVersion: wikiVisual.version
        )
        XCTAssertNotEqual(idBefore, idAfter, "RenderablePinGroup.id must bump version when photo finishes decoding so SwiftUI Map refreshes without a tap")

        for url in fetchedURLs {
            XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(url))
            XCTAssertFalse(LiveRailwayPlacePhotoClient.isProxyPhotoURL(url, apiBaseURL: apiBase))
        }
    }

    func testBuildResolveRequestNormalizesCoordinatesToWGS84AndIncludesCoordinateSystem() throws {
        let shanghaiGCJ = (lat: 31.2397, lon: 121.4998)
        let expectedShanghaiWGS = ChinaCoordinateTransform.gcj02ToWGS84(
            latitude: shanghaiGCJ.lat,
            longitude: shanghaiGCJ.lon
        )
        let beijingBD09 = (lat: 39.915119, lon: 116.403963)
        let expectedBeijingWGS = ChinaCoordinateTransform.wgs84Coordinate(
            latitude: beijingBD09.lat,
            longitude: beijingBD09.lon,
            coordinateSystem: PlaceCoordinateSystem.bd09.rawValue
        )

        struct Case {
            let label: String
            let provider: PlaceMatchProvider?
            let providerPlaceId: String?
            let coordSystem: PlaceCoordinateSystem?
            let lat: Double
            let lon: Double
            let expectedLat: Double?
            let expectedLon: Double?
            let expectedCoordSystem: String?
            let expectedProviderPlaceId: String?
        }

        let cases: [Case] = [
            Case(
                label: "Apple Maps WGS84 POI",
                provider: .appleMaps,
                providerPlaceId: "I12345APPLE",
                coordSystem: .wgs84,
                lat: 25.0330,
                lon: 121.5654,
                expectedLat: 25.0330,
                expectedLon: 121.5654,
                expectedCoordSystem: "WGS84",
                expectedProviderPlaceId: nil
            ),
            Case(
                label: "AMap GCJ-02 saved place",
                provider: .amap,
                providerPlaceId: "B00155SHBUND",
                coordSystem: .gcj02,
                lat: shanghaiGCJ.lat,
                lon: shanghaiGCJ.lon,
                expectedLat: expectedShanghaiWGS.latitude,
                expectedLon: expectedShanghaiWGS.longitude,
                expectedCoordSystem: "WGS84",
                expectedProviderPlaceId: "B00155SHBUND"
            ),
            Case(
                label: "Baidu BD-09 saved place",
                provider: .baidu,
                providerPlaceId: "BD123456",
                coordSystem: .bd09,
                lat: beijingBD09.lat,
                lon: beijingBD09.lon,
                expectedLat: expectedBeijingWGS.latitude,
                expectedLon: expectedBeijingWGS.longitude,
                expectedCoordSystem: "WGS84",
                expectedProviderPlaceId: nil
            ),
            Case(
                label: "Standard WGS-84 saved place",
                provider: .googlePlaces,
                providerPlaceId: nil,
                coordSystem: .wgs84,
                lat: 35.6762,
                lon: 139.6503,
                expectedLat: 35.6762,
                expectedLon: 139.6503,
                expectedCoordSystem: "WGS84",
                expectedProviderPlaceId: nil
            ),
            Case(
                label: "Invalid zero coordinate",
                provider: .appleMaps,
                providerPlaceId: nil,
                coordSystem: .wgs84,
                lat: 0,
                lon: 0,
                expectedLat: nil,
                expectedLon: nil,
                expectedCoordSystem: nil,
                expectedProviderPlaceId: nil
            )
        ]

        for entry in cases {
            var place = fixture(id: UUID())
            place.locationProvider = entry.provider
            place.providerPlaceId = entry.providerPlaceId
            place.coordinateSystem = entry.coordSystem
            place.latitude = entry.lat
            place.longitude = entry.lon

            let req = try XCTUnwrap(LiveRailwayPlacePhotoClient.buildResolveRequest(for: place), entry.label)
            XCTAssertEqual(req.coordinateSystem, entry.expectedCoordSystem, entry.label)
            XCTAssertEqual(req.providerPlaceId, entry.expectedProviderPlaceId, entry.label)
            if let expectedLat = entry.expectedLat, let expectedLon = entry.expectedLon {
                XCTAssertEqual(try XCTUnwrap(req.latitude), expectedLat, accuracy: 1e-6, entry.label)
                XCTAssertEqual(try XCTUnwrap(req.longitude), expectedLon, accuracy: 1e-6, entry.label)
            } else {
                XCTAssertNil(req.latitude, entry.label)
                XCTAssertNil(req.longitude, entry.label)
            }
        }
    }

    func testDefaultAPIBaseURLFallsBackWhenConfigKeyAbsent() throws {
        let emptyBundleDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savvy-empty-bundle-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyBundleDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyBundleDir) }

        let emptyBundle = try XCTUnwrap(Bundle(url: emptyBundleDir))
        if ProcessInfo.processInfo.environment["SAVE_API_URL"] == nil,
           ProcessInfo.processInfo.environment["WANDERLY_API_URL"] == nil {
            XCTAssertEqual(
                SAVEProductionConfig.resolvedAPIBaseURL(bundle: emptyBundle),
                SAVEProductionConfig.defaultAPIBaseURL
            )
        }
        XCTAssertFalse(LiveRailwayPlacePhotoClient.defaultAPIBaseURL.isEmpty)
        XCTAssertEqual(LiveRailwayPlacePhotoClient.defaultAPIBaseURL, SAVEProductionConfig.resolvedAPIBaseURL())
    }

    func testPhotoHydratorForceRetryWhenMissingBusinessPhotosInvariants() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recoveredURL = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/recovered-detail.jpg"))
        let singleCachedURL = try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/single-cached.jpg"))
        let socialSample = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }

        // Case 1: Cached .missing entry is respected when forceRetry=false, bypassed when forceRetry=true.
        var missingCalls = 0
        let missingHydrator = LiveSavedPlacePhotoHydrator(
            railwayResolver: { _ in
                missingCalls += 1
                return missingCalls == 1
                    ? .notFound
                    : .resolved(.init(urls: [recoveredURL], requiresGoogleAttribution: false))
            },
            localEnricher: { _ in nil },
            socialPreviewLoader: { _ in nil },
            nowProvider: { now }
        )
        let poi = fixture(id: UUID(), photos: nil, sourceImage: nil)
        let firstMiss = await missingHydrator.resolveIfNeeded(for: poi)
        XCTAssertTrue(firstMiss.isEmpty)
        XCTAssertEqual(missingCalls, 1)

        // Default (false) honors negative cache.
        let cachedMiss = await missingHydrator.resolveIfNeeded(for: poi, forceRetryWhenMissingBusinessPhotos: false)
        XCTAssertTrue(cachedMiss.isEmpty)
        XCTAssertEqual(missingCalls, 1)

        // Detail-open (true) bypasses .missing and recovers business photo.
        let retried = await missingHydrator.resolveIfNeeded(for: poi, forceRetryWhenMissingBusinessPhotos: true)
        XCTAssertEqual(retried, [recoveredURL])
        XCTAssertEqual(missingCalls, 2)

        // Case 2: Cached .socialImage entry (e.g. after 429 fallback) is bypassed when forceRetry=true.
        var socialCalls = 0
        let socialHydrator = LiveSavedPlacePhotoHydrator(
            railwayResolver: { _ in
                socialCalls += 1
                return socialCalls == 1
                    ? .transientError
                    : .resolved(.init(urls: [recoveredURL], requiresGoogleAttribution: false))
            },
            localEnricher: { _ in nil },
            socialPreviewLoader: { _ in socialSample },
            nowProvider: { now }
        )
        var socialPlace = fixture(id: UUID(), photos: nil, sourceImage: nil)
        socialPlace.sourceUrl = "https://www.instagram.com/p/TestPost123/"
        let cover = await socialHydrator.hydrate(socialPlace)
        if case .socialImage = cover {
            // Expected social fallback cached for 900s
        } else {
            XCTFail("Expected cached .socialImage after transient Railway failure")
        }
        XCTAssertEqual(socialCalls, 1)

        let stayCached = await socialHydrator.resolveIfNeeded(for: socialPlace, forceRetryWhenMissingBusinessPhotos: false)
        XCTAssertTrue(stayCached.isEmpty)
        XCTAssertEqual(socialCalls, 1)

        let upgraded = await socialHydrator.resolveIfNeeded(for: socialPlace, forceRetryWhenMissingBusinessPhotos: true)
        XCTAssertEqual(upgraded, [recoveredURL])
        XCTAssertEqual(socialCalls, 2)

        // Case 3: Cached entry WITH business photo (even count == 1) is NOT re-fetched even when forceRetry=true.
        var cachedBizCalls = 0
        let cachedBizHydrator = LiveSavedPlacePhotoHydrator(
            railwayResolver: { _ in
                cachedBizCalls += 1
                return .resolved(.init(urls: [singleCachedURL], requiresGoogleAttribution: false))
            },
            localEnricher: { _ in nil },
            socialPreviewLoader: { _ in nil },
            nowProvider: { now }
        )
        let bizPlace = fixture(id: UUID(), photos: nil, sourceImage: nil)
        let initialBiz = await cachedBizHydrator.resolveIfNeeded(for: bizPlace)
        XCTAssertEqual(initialBiz, [singleCachedURL])
        XCTAssertEqual(cachedBizCalls, 1)

        let reusedBiz = await cachedBizHydrator.resolveIfNeeded(for: bizPlace, forceRetryWhenMissingBusinessPhotos: true)
        XCTAssertEqual(reusedBiz, [singleCachedURL])
        XCTAssertEqual(cachedBizCalls, 1, "Existing cached business photos must not re-hit Railway")
    }

    func testAuthenticatedPhotoViewLoadWithRetryRetriesOnceOnTransientNil() async throws {
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let targetURL = try XCTUnwrap(URL(string: "https://save-backend-production.up.railway.app/v0/places/photo?ref=places/ChIJ123/photos/abc&maxWidth=800"))

        // 1) Fails once, succeeds on single retry.
        var transientAttempts = 0
        let recovered = await LiveAuthenticatedPhotoView.loadWithRetry(
            url: targetURL,
            retryDelayNanoseconds: 0
        ) { _ in
            transientAttempts += 1
            return transientAttempts == 2 ? sample : nil
        }
        XCTAssertNotNil(recovered)
        XCTAssertEqual(transientAttempts, 2)

        // 2) Fails both attempts -> returns nil after exactly 2 attempts.
        var failingAttempts = 0
        let failed = await LiveAuthenticatedPhotoView.loadWithRetry(
            url: targetURL,
            retryDelayNanoseconds: 0
        ) { _ in
            failingAttempts += 1
            return nil
        }
        XCTAssertNil(failed)
        XCTAssertEqual(failingAttempts, 2)

        // 3) Succeeds first attempt -> does not retry.
        var immediateAttempts = 0
        let immediate = await LiveAuthenticatedPhotoView.loadWithRetry(
            url: targetURL,
            retryDelayNanoseconds: 0
        ) { _ in
            immediateAttempts += 1
            return sample
        }
        XCTAssertNotNil(immediate)
        XCTAssertEqual(immediateAttempts, 1)
    }
    func testHiddenPhotoStoreCanonicalIdentityAndPromotionAcrossGalleryAndSavedCover() throws {
        let suiteName = "savvy.test.hiddenPhotos.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LiveHiddenPlacePhotoStore(defaults: defaults)

        let directPajama = try XCTUnwrap(URL(string: "https://places.googleapis.com/v1/places/ChIJZhenHaiWei/photos/PAJAMA_0/media?maxWidthPx=1200&key=SECRET"))
        let proxiedPajama = try XCTUnwrap(URL(string: "https://save-backend-production.up.railway.app/v0/places/photo?ref=places%2FChIJZhenHaiWei%2Fphotos%2FPAJAMA_0&maxWidth=800"))
        let fqdnUpperPajama = try XCTUnwrap(URL(string: "https://places.googleapis.com./V1/places/ChIJZhenHaiWei/photos/PAJAMA_0/MEDIA/?maxwidth=400"))
        let directSashimi = try XCTUnwrap(URL(string: "https://places.googleapis.com/v1/places/ChIJZhenHaiWei/photos/SASHIMI_1/media?maxWidthPx=800"))

        XCTAssertEqual(
            LiveHiddenPlacePhotoStore.normalizedKey(for: directPajama),
            LiveHiddenPlacePhotoStore.normalizedKey(for: proxiedPajama)
        )
        XCTAssertEqual(
            LiveHiddenPlacePhotoStore.normalizedKey(for: directPajama),
            LiveHiddenPlacePhotoStore.normalizedKey(for: fqdnUpperPajama)
        )
        // Legacy Google photo_reference, photoreference, and Railway proxy ref=legacy:<token> must unify.
        let legacyDirect = try XCTUnwrap(URL(string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=800&photo_reference=LEG_TOK_123"))
        let legacyAltSpelling = try XCTUnwrap(URL(string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=400&photoreference=LEG_TOK_123"))
        let legacyProxied = try XCTUnwrap(URL(string: "https://save-backend-production.up.railway.app/v0/places/photo?ref=legacy%3ALEG_TOK_123&maxWidth=800"))
        XCTAssertEqual(LiveHiddenPlacePhotoStore.normalizedKey(for: legacyDirect), "gref:LEG_TOK_123")
        XCTAssertEqual(LiveHiddenPlacePhotoStore.normalizedKey(for: legacyAltSpelling), "gref:LEG_TOK_123")
        XCTAssertEqual(LiveHiddenPlacePhotoStore.normalizedKey(for: legacyProxied), "gref:LEG_TOK_123")
        XCTAssertEqual(LiveHiddenPlacePhotoStore.normalizedKey(for: "   "), "")
        XCTAssertEqual(LiveHiddenPlacePhotoStore.normalizedKey(for: "https:///no-host"), "")

        // Hide via Railway proxy URL -> direct Google URL & FQDN variant must also be hidden.
        store.hide(url: proxiedPajama)
        XCTAssertTrue(store.isHidden(url: directPajama))
        XCTAssertTrue(store.isHidden(url: fqdnUpperPajama))
        XCTAssertFalse(store.isHidden(url: directSashimi))

        // Reload from UserDefaults -> persistence holds.
        let reloaded = LiveHiddenPlacePhotoStore(defaults: defaults)
        XCTAssertTrue(reloaded.isHidden(url: directPajama))

        let place = fixture(photos: [directPajama.absoluteString, directSashimi.absoluteString])

        // Saved card cover automatically skips hidden pajama photo and promotes sashimi photo.
        let cover = LiveSavedPlaceCoverSource.resolveForSavedSurface(
            place,
            mapsPlatformAllowed: true,
            excludedPhotoKeys: reloaded.hiddenKeys
        )
        XCTAssertEqual(cover, .googleBusiness(directSashimi))

        // P2 #1 guard: when all non-Google business photos are hidden, fallback resolution must not re-select them.
        let nonGoogleURL = try XCTUnwrap(URL(string: "https://images.example.invalid/only-business.jpg"))
        let singleNonGooglePlace = fixture(photos: [nonGoogleURL.absoluteString])
        let hiddenOnlyKey = Set([LiveHiddenPlacePhotoStore.normalizedKey(for: nonGoogleURL)])
        XCTAssertEqual(
            LiveBusinessPhotoSource.resolve(singleNonGooglePlace, excludedPhotoKeys: hiddenOnlyKey),
            .unsupportedMetadata
        )

        // P2 #2 guard: failed sourceImageUrl is excluded from promoted hydrated candidates so replacement wins.
        let failedSource = try XCTUnwrap(URL(string: "https://images.example.invalid/broken-source.jpg"))
        let hydratedReplacement = try XCTUnwrap(URL(string: "https://images.example.invalid/hydrated-sashimi.jpg"))
        let promoted = LiveSavedPlaceCover.promotedHydratedCandidateURL(
            urls: [failedSource, hydratedReplacement],
            excludedPhotoKeys: [],
            failedSourceURL: failedSource,
            verdictsByKey: [:]
        )
        XCTAssertEqual(promoted, hydratedReplacement)

        // Map pin source selection skips excluded first business photo and selects second eligible photo.
        let pinPhoto1 = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/pajama.jpg"))
        let pinPhoto2 = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/sashimi.jpg"))
        let multiPinPlace = fixture(photos: [pinPhoto1.absoluteString, pinPhoto2.absoluteString])
        let excludedFirst = Set([LiveHiddenPlacePhotoStore.normalizedKey(for: pinPhoto1)])
        XCTAssertEqual(
            LiveMapPinPhotoSource.resolve(multiPinPlace, excludedPhotoKeys: excludedFirst),
            .verifiedBusiness(pinPhoto2)
        )

        // Gallery pre-truncation exclusion allows 7th eligible photo into the 6-photo window when earlier ones are excluded.
        let sevenPhotos = (0..<7).map { "https://upload.wikimedia.org/wikipedia/commons/photo_\($0).jpg" }
        let sevenPlace = fixture(photos: sevenPhotos)
        let excludedFirstTwo = Set(sevenPhotos.prefix(2).map { LiveHiddenPlacePhotoStore.normalizedKey(for: $0) })
        let preFilteredGallery = LivePlaceDetailGallery.resolveItems(
            for: sevenPlace,
            hydrated: nil,
            hiddenPhotoKeys: excludedFirstTwo
        )
        XCTAssertEqual(preFilteredGallery.count, 5)
        XCTAssertTrue(preFilteredGallery.contains { $0.id == sevenPhotos[6] })

        // Place Detail gallery skips hidden pajama photo across direct AND hydrated `.proxiedGoogle` paths.
        let gallery = LivePlaceDetailGallery.resolveItems(
            for: place,
            hydrated: .proxiedGoogle(proxiedPajama),
            allowsGooglePhotos: true,
            platformAllowsGoogle: true,
            hasDirectGoogleKey: true,
            hiddenPhotoKeys: reloaded.hiddenKeys
        )
        XCTAssertEqual(gallery.count, 1)
        XCTAssertEqual(gallery.first?.id, directSashimi.absoluteString)

        // Counterexample guard: FIFO eviction respects maxEntries = 500.
        for i in 0..<(LiveHiddenPlacePhotoStore.maxEntries + 35) {
            store.hide(urlString: "https://example.com/photo-\(i).jpg")
        }
        XCTAssertEqual(store.hiddenKeys.count, LiveHiddenPlacePhotoStore.maxEntries)
        XCTAssertFalse(store.isHidden(url: directPajama), "Oldest hidden key must evict FIFO past cap")
        XCTAssertTrue(store.isHidden(urlString: "https://example.com/photo-\(LiveHiddenPlacePhotoStore.maxEntries + 34).jpg"))
    }

    func testVisionRelevanceScorerFiltersPajamaStallAndPromotesSashimiPlus200SeedOverlordInvariants() async throws {
        // Real-world regression: 真海味生魚片專門店 (Photo #0 pajama stall, Photo #1 sashimi, Photo #2 interior)
        let pajamaVerdict = LivePlacePhotoRelevanceScorer.evaluate(
            observations: [("clothing", 0.74), ("apparel", 0.62), ("textile", 0.41)],
            category: .food
        )
        XCTAssertTrue(pajamaVerdict.isOffTopic, "Apparel/pajama rack on food venue must be rejected")

        let sashimiVerdict = LivePlacePhotoRelevanceScorer.evaluate(
            observations: [("sushi", 0.89), ("seafood", 0.82), ("food", 0.78)],
            category: .food
        )
        guard case .strongMatch(let sashimiScore) = sashimiVerdict, sashimiScore >= 0.85 else {
            return XCTFail("Expected strongMatch for sashimi photo, got \(sashimiVerdict)")
        }

        let interiorVerdict = LivePlacePhotoRelevanceScorer.evaluate(
            observations: [("interior", 0.55), ("wall", 0.35)],
            category: .food
        )
        XCTAssertEqual(interiorVerdict, .neutral)

        // Ordering: pajama dropped, sashimi promoted ahead of neutral interior, bundled protected.
        let ordered = LivePlacePhotoRelevanceScorer.orderedVisibleIDs(
            ids: ["pajama", "interior", "sashimi", "bundled:hero"],
            keyForID: { $0 },
            verdictsByKey: [
                "pajama": pajamaVerdict,
                "interior": interiorVerdict,
                "sashimi": sashimiVerdict,
                "bundled:hero": .offTopic(score: 0.99, reason: "simulated")
            ],
            hiddenKeys: [],
            protectedIDs: ["bundled:hero"]
        )
        XCTAssertEqual(ordered, ["sashimi", "interior", "bundled:hero"])

        // Strict weak ordering check: [0.70, 0.74, 0.78] must rank 0.78 first without cycle.
        let bucketOrdered = LivePlacePhotoRelevanceScorer.orderedVisibleIDs(
            ids: ["s70", "s74", "s78"],
            keyForID: { $0 },
            verdictsByKey: [
                "s70": .strongMatch(score: 0.70),
                "s74": .strongMatch(score: 0.74),
                "s78": .strongMatch(score: 0.78)
            ],
            hiddenKeys: []
        )
        XCTAssertEqual(bucketOrdered, ["s78", "s74", "s70"])

        // Overlord Grief + 200-seed property invariant sweep.
        var rng: UInt64 = 0x5A77_2601_CAFE_BEEF
        func nextRand() -> UInt64 {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return rng
        }
        func randFloat() -> Float {
            Float(nextRand() % 1000) / 1000.0
        }
        let foodLabels = ["food", "sushi", "ramen", "coffee", "dessert", "beverage", "restaurant"]
        let apparelLabels = ["clothing", "apparel", "shirt", "dress", "pajama", "shoe", "clothing_rack"]
        let roadLabels = ["car", "parking_lot", "asphalt", "highway", "license_plate"]
        let clutterLabels = ["receipt", "screenshot", "qr_code", "barcode"]
        let categories = PlaceCategory.allCases

        for seed in 0..<200 {
            let category = categories[seed % categories.count]

            // Invariant 1: Food/drink signal >= 0.22 on food/cafe/bar NEVER rejects as offTopic even with apparel/car noise.
            if [.food, .cafe, .bar].contains(category) {
                let protectedFood = LivePlacePhotoRelevanceScorer.evaluate(
                    observations: [
                        (foodLabels[seed % foodLabels.count], 0.22 + randFloat() * 0.78),
                        (apparelLabels[seed % apparelLabels.count], 0.95),
                        (roadLabels[seed % roadLabels.count], 0.95),
                        ("nan_noise", Float.nan),
                        ("inf_noise", Float.infinity),
                        ("neg_noise", -0.9)
                    ],
                    category: category
                )
                XCTAssertFalse(protectedFood.isOffTopic, "Seed \(seed): food signal >=0.22 must never be rejected on \(category)")
            }

            // Invariant 2: Shopping venues NEVER reject clothing/apparel.
            let shoppingApparel = LivePlacePhotoRelevanceScorer.evaluate(
                observations: [
                    (apparelLabels[seed % apparelLabels.count], 0.5 + randFloat() * 0.5),
                    ("clothing", 0.92)
                ],
                category: .shopping
            )
            XCTAssertFalse(shoppingApparel.isOffTopic, "Seed \(seed): shopping must never reject apparel")

            // Invariant 3: Attractions/activities NEVER reject roads/vehicles/buildings.
            let attractionStreet = LivePlacePhotoRelevanceScorer.evaluate(
                observations: [
                    (roadLabels[seed % roadLabels.count], 0.95),
                    ("building", 0.80)
                ],
                category: .attraction
            )
            XCTAssertFalse(attractionStreet.isOffTopic, "Seed \(seed): attraction must never reject street/vehicle scenes")

            // Invariant 4: Receipt/screenshot/QR clutter >= 0.70 with no venue signal rejects cleanly.
            let pureClutter = LivePlacePhotoRelevanceScorer.evaluate(
                observations: [(clutterLabels[seed % clutterLabels.count], 0.75 + randFloat() * 0.25)],
                category: category
            )
            XCTAssertTrue(pureClutter.isOffTopic, "Seed \(seed): pure clutter must reject on \(category)")
        }

        // Async evaluator: neutral does NOT bump revision; offTopic DOES bump revision; cache deduplicates.
        final class AtomicCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func next() -> Int {
                lock.lock()
                defer { lock.unlock() }
                value += 1
                return value
            }
            var current: Int {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }
        let classifyCalls = AtomicCounter()
        let evaluator = LivePlacePhotoRelevanceEvaluator { _ in
            let call = classifyCalls.next()
            return call == 1 ? [("wall", 0.40)] : [("clothing", 0.80), ("apparel", 0.70)]
        }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let stubImage = renderer.image { ctx in
            UIColor.gray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let rev0 = evaluator.revision
        let v1 = await evaluator.evaluateNow(image: stubImage, photoKey: "k-neutral", category: .food)
        XCTAssertEqual(v1, .neutral)
        XCTAssertEqual(evaluator.revision, rev0, "Neutral verdict must not trigger unnecessary SwiftUI re-render")
        _ = await evaluator.evaluateNow(image: stubImage, photoKey: "k-neutral", category: .food)
        XCTAssertEqual(classifyCalls.current, 1, "Cached verdict must not re-run classifier")

        let v2 = await evaluator.evaluateNow(image: stubImage, photoKey: "k-pajama", category: .food)
        XCTAssertTrue(v2.isOffTopic)
        XCTAssertEqual(evaluator.revision, rev0 + 1, "Actionable offTopic verdict must bump revision")

        // 100x Hot-path throughput benchmark: 200 places x 6 photos = 1,200 evaluations + sort.
        let sampleObs: [(String, Float)] = [
            ("sushi", 0.86), ("seafood", 0.79), ("plate", 0.60), ("tableware", 0.44), ("interior", 0.25)
        ]
        let ids = ["p0", "p1", "p2", "p3", "p4", "p5"]
        let start = CFAbsoluteTimeGetCurrent()
        var acc = 0
        for i in 0..<200 {
            var verdicts: [String: LivePlacePhotoRelevanceScorer.Verdict] = [:]
            for (j, id) in ids.enumerated() {
                let obs = j == 0 ? [("clothing", Float(0.75)), ("apparel", Float(0.65))] : sampleObs
                let key = LiveHiddenPlacePhotoStore.normalizedKey(for: "https://places.googleapis.com/v1/places/P\(i)/photos/\(id)/media?maxWidthPx=800")
                verdicts[key] = LivePlacePhotoRelevanceScorer.evaluate(observations: obs, category: .food)
            }
            let out = LivePlacePhotoRelevanceScorer.orderedVisibleIDs(
                ids: ids,
                keyForID: { LiveHiddenPlacePhotoStore.normalizedKey(for: "https://places.googleapis.com/v1/places/P\(i)/photos/\($0)/media?maxWidthPx=800") },
                verdictsByKey: verdicts,
                hiddenKeys: []
            )
            acc += out.count
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        print(String(format: "[100x-photo-bench] 200 places x 6 photos (1200 evals + key norm + sort): %.2f ms (acc=%d)", elapsedMs, acc))
        XCTAssertEqual(acc, 1000)
        XCTAssertLessThan(elapsedMs, 50.0, "Photo hygiene hot path must stay well under 50ms for 1200 photos")
    }
}
#endif


#if DEBUG
import Foundation
import XCTest
@testable import SAVE

@MainActor
final class GooglePlacesNewPayloadTests: XCTestCase {
    func testSearchMaskPreservesExistingEnrichmentInputs() {
        let fields = Set(GooglePlacesNewPayload.searchFields.split(separator: ",").map(String.init))
        XCTAssertTrue(Set(["places.id", "places.rating", "places.userRatingCount", "places.priceLevel", "places.photos"]).isSubset(of: fields))
    }

    func testNewPayloadPreservesBranchIdentityAndBusinessMetadata() throws {
        let result = GooglePlacesNewPayload.legacyPlace([
            "id": "fixture-branch", "displayName": ["text": "Fixture branch"],
            "formattedAddress": "1 Fixture Street", "location": ["latitude": 25.03, "longitude": 121.54],
            "rating": 4.5, "userRatingCount": 37, "priceLevel": "PRICE_LEVEL_MODERATE",
            "regularOpeningHours": ["weekdayDescriptions": ["Mon: 09:05–17:30"],
                "periods": [["open": ["day": 1, "hour": 9, "minute": 5], "close": ["day": 1, "hour": 17, "minute": 30]]]],
            "photos": [["name": "places/fixture-branch/photos/fixture-photo", "authorAttributions": [["displayName": "Fixture author"]]]]
        ])
        XCTAssertEqual(result["place_id"] as? String, "fixture-branch")
        XCTAssertEqual(result["name"] as? String, "Fixture branch")
        XCTAssertEqual(result["user_ratings_total"] as? Int, 37)
        XCTAssertEqual(result["rating"] as? Double, 4.5)
        XCTAssertEqual(result["price_level"] as? Int, 2)
        let hours = try XCTUnwrap(result["opening_hours"] as? [String: Any])
        let periods = try XCTUnwrap(hours["periods"] as? [[String: Any]])
        XCTAssertEqual((periods.first?["open"] as? [String: Any])?["time"] as? String, "0905")
        let photos = try XCTUnwrap(result["photos"] as? [[String: Any]])
        XCTAssertEqual(photos.first?["photo_reference"] as? String, "places/fixture-branch/photos/fixture-photo")
        XCTAssertNotNil(photos.first?["authorAttributions"])
    }

    func testHTTPErrorDoesNotExposeProviderBody() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://places.googleapis.com/v1/places/fixture")!,
            statusCode: 403, httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(try GooglePlacesNewPayload.object(data: Data("sensitive-response-fixture".utf8), response: response)) { error in
            guard case GooglePlacesError.apiError(let message) = error else { return XCTFail("Expected redacted HTTP error") }
            XCTAssertEqual(message, "HTTP 403")
        }
    }

    func testNewPhotoURLIsCredentialFreeAndRejectsPathInjection() throws {
        let url = try XCTUnwrap(GooglePlacesPhotoURL.persistableURL(reference: "places/fixture/photos/image", maxWidth: 9000))
        XCTAssertEqual(url.host, "places.googleapis.com")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "maxWidthPx", value: "4800")])
        XCTAssertNil(GooglePlacesPhotoURL.persistableURL(reference: "places/fixture/photos/../image", maxWidth: 400))
    }
}
#endif
