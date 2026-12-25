#if DEBUG && SAVVY_MAIN_APP && SAVVY_DATE_PLAN_PHONE_PREVIEW
import SwiftUI
import MapKit
import UIKit
import XCTest
import Combine
@testable import SAVE

/// Simulator-hosted component evidence, not a full-app UI or account integration test.
@MainActor
final class LivePlanningSurfaceTests: XCTestCase {
    func testPublicGuideChooserLightAndDarkWithoutWriting() async throws {
        let now = Date()
        let page = try LivePublicDiscoveryModelTests.page(now: now).validated(at: now)
        let venue = try XCTUnwrap(page.venues.first)
        var renderedModels: [LivePublicGuideModel] = []
        func freshChooser() -> LivePublicGuideChooser {
            let model = LivePublicGuideModel(venue: venue, expiresAt: page.expiresAt,
                ownerSubject: "component-fixture", sessionGeneration: 0, backend: PublicGuideComponentBackend(),
                sessionIsCurrent: { true }, now: { now })
            renderedModels.append(model)
            return LivePublicGuideChooser(venue: venue, expiresAt: page.expiresAt, ownerSubject: "component-fixture",
                sessionGeneration: 0, model: model,
                onDestination: { _ in XCTFail("Rendering must not open Guide or manage lists") },
                onClose: { XCTFail("Rendering must not dismiss") })
        }
        try await recordComponent("public-guide-chooser", beforeCapture: {
            let model = try XCTUnwrap(renderedModels.last)
            let ready = self.expectation(description: "Each theme mounts a fresh ready chooser")
            let observation = model.$state.filter { $0 == .ready }.prefix(1).sink { _ in ready.fulfill() }
            await self.fulfillment(of: [ready], timeout: 2)
            XCTAssertEqual(model.state, .ready)
            XCTAssertEqual(model.lists.count, 2)
            XCTAssertFalse(model.attemptedWrite)
            withExtendedLifetime(observation) {}
        }) { freshChooser() }
        XCTAssertEqual(renderedModels.count, 2)
        XCTAssertTrue(renderedModels.allSatisfy { !$0.attemptedWrite })
        renderedModels.forEach { $0.deactivate() }
    }

    func testPublicDiscoverySummaryAndDetailLightAndDark() async throws {
        let now = Date()
        let raw = try LivePublicDiscoveryModelTests.page(now: now)
        let page = try raw.validated(at: now)
        let model = LivePublicDiscoveryModel(backend: DiscoveryComponentBackend(page: raw),
                                            sessionIsCurrent: { true }, now: { now })
        await model.refresh(try LivePublicDiscoveryModelTests.viewport())
        XCTAssertEqual(model.page?.venues.count, 1)
        try await recordComponent("public-discovery-summary") {
            VStack { Spacer(); LivePublicDiscoverySummary(model: model,
                onRetry: { XCTFail("Rendering must not reload") },
                onMore: { XCTFail("Rendering must not paginate") }).demoCard() }
        }
        let venue = try XCTUnwrap(page.venues.first)
        try await recordComponent("public-discovery-detail") {
            LivePublicDiscoveryDetail(venue: venue, ownerSubject: "component-fixture", sessionGeneration: 0,
                alreadySaved: false, isSaving: false, saveError: nil,
                onSave: { XCTFail("Rendering must not save") },
                onDirections: { XCTFail("Rendering must not navigate") },
                onClose: { XCTFail("Rendering must not dismiss") }, discoveryExpiresAt: page.expiresAt,
                onGuideDestination: { _ in XCTFail("Rendering must not navigate to a Guide") })
        }
        model.clear()
    }

    func testGuideReadyAndProgressComponentsLightAndDark() async throws {
        let model = LiveRoutePlan(ownerSubject: "component-fixture", sessionGeneration: 0,
                                  makeDirections: { _ in GuideComponentDirections() }, sessionIsCurrent: { true })
        let stops = try fixtures.prefix(2).map { try XCTUnwrap(LiveMapPlace.saved($0)) }
        model.beginsAt = Date(timeIntervalSince1970: 1_800_000_000)
        await model.build(stops, listID: UUID())
        XCTAssertTrue(model.isAccessValidated)
        try await recordComponent("guide-ready") {
            LiveGuidePanel(title: "週六下午", plan: model,
                           onManage: { XCTFail("Rendering must not open team settings") },
                           onSelect: { _ in XCTFail("Rendering must not open stop") })
                .frame(height: 485).demoCard()
        }
        model.start(); model.advance()
        try await recordComponent("guide-progress") {
            LiveGuidePanel(title: "週六下午", plan: model,
                           onManage: { XCTFail("Rendering must not open team settings") },
                           onSelect: { _ in XCTFail("Rendering must not open stop") })
                .frame(height: 485).demoCard()
        }
        XCTAssertEqual(model.currentIndex, 1)
    }

    func testLibraryComponentLightAndDark() async throws {
        try await recordComponent("library") {
            LivePlanningLibraryView(places: fixtures, isLoading: false,
                                    onOpen: { _ in XCTFail("Rendering must not open a place") },
                                    onCapture: { XCTFail("Rendering must not start capture") })
        }
    }

    func testPendingLibraryBatchLightAndDark() async throws {
        let source = PlaceReviewCandidate(id: UUID(), captureId: nil, name: "貼文裡的咖啡店",
            address: "尚未確認地址", city: nil, latitude: nil, longitude: nil,
            evidence: [], confidence: nil, missingInfo: [], status: "source_only", createdAt: Date())
        let possible = PlaceReviewCandidate(id: UUID(), captureId: nil, name: "信義區午餐線索",
            address: "台北市信義區 · 請確認店址", city: "台北", latitude: 25.033,
            longitude: 121.565, evidence: [], confidence: nil, missingInfo: [],
            status: "review", createdAt: Date())
        func library() -> some View {
            LivePlanningLibraryView(places: Array(fixtures.prefix(1)), isLoading: false,
                onOpen: { _ in XCTFail("Rendering must not open saved detail") },
                onCapture: { XCTFail("Rendering must not start capture") },
                reviewCandidates: [source, possible], reviewBatchIDs: [source.id, possible.id],
                onOpenReview: { _ in XCTFail("Rendering must not confirm or open a clue") },
                onClearReviewBatch: { XCTFail("Rendering must not clear the current batch") }, reviewOnly: true)
        }
        try await recordComponent("library-review-batch") { library() }
        try await recordComponent("library-review-batch-AX", dynamicTypeSize: .accessibility3) { library() }
    }

    func testPassportComponentLightAndDark() async throws {
        try await recordComponent("passport") {
            LivePlanningPassportView(places: fixtures,
                                     onOpenLibrary: { XCTFail("Rendering must not navigate") },
                                     onOpenAccount: { XCTFail("Rendering must not open account settings") })
        }
    }

    func testPlaceDetailComponentLightAndDark() async throws {
        var place = fixtures[0]
        place.note = "手寫筆記：想坐窗邊，先散步再來喝咖啡。\n這段原文必須保留。\n和朋友確認集合時間。\n備案留到下雨時使用。\n下一行應該可展開閱讀。"
        place.sourceUrl = "https://example.invalid/posts/saved-place"
        let pin = try XCTUnwrap(LiveMapPlace.saved(place))
        try await recordComponent("place-detail") {
            LivePlaceDetail(pin: pin, isSaving: false, saveError: nil,
                onSave: nil,
                onDirections: { XCTFail("Render must not start navigation") },
                onAddToOuting: nil, canAddToOuting: false,
                onClose: { XCTFail("Render must not close detail") })
        }
    }

    func testSourceLinkDoesNotPromotePrivateNoteURLs() throws {
        var place = fixtures[0]
        place.note = "Private note https://example.invalid/personal"
        let pin = try XCTUnwrap(LiveMapPlace.saved(place))
        XCTAssertNil(LivePlaceSourceLink.url(for: pin))
        XCTAssertEqual(pin.place.note, place.note)
    }

    func testSourceLinksAcceptExplicitWebSourcesAndRejectCredentialsOrSchemes() throws {
        var place = fixtures[0]
        for value in ["javascript:alert(1)", "file:///private/note", "https://user:pass@example.invalid/source"] {
            place.sourceUrl = value
            XCTAssertNil(LivePlaceSourceLink.url(for: try XCTUnwrap(LiveMapPlace.saved(place))))
        }
        place.sourceUrl = " https://example.invalid/posts/saved-place "
        XCTAssertEqual(LivePlaceSourceLink.url(for: try XCTUnwrap(LiveMapPlace.saved(place)))?.host, "example.invalid")
    }

    func testCityTripShareBuilderBuildsValidAppClipLinkAndStripsPrivateNotes() throws {
        var taipeiPlaces: [Place] = []
        for idx in 0..<25 {
            let p = Place(
                id: UUID(),
                name: "台北店 \(idx)",
                address: "台北市大安區永康街\(idx)號",
                latitude: 25.033 + Double(idx) * 0.0001,
                longitude: 121.529,
                googlePlaceId: nil,
                category: .cafe,
                status: .wantToGo,
                rating: nil,
                note: "PRIVATE_DOOR_CODE_\(idx)",
                sourceUrl: nil,
                sourcePlatform: .other,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx))
            )
            taipeiPlaces.append(p)
        }
        XCTAssertNil(LiveCityTripShareBuilder.shareURL(for: .all, places: taipeiPlaces, language: .traditionalChinese))
        XCTAssertNil(LiveCityTripShareBuilder.shareURL(for: .shanghai, places: taipeiPlaces, language: .traditionalChinese))

        let trip = try XCTUnwrap(LiveCityTripShareBuilder.makeSharedTrip(for: .taipei, places: taipeiPlaces, language: .traditionalChinese))
        XCTAssertTrue(trip.stops.allSatisfy { $0.note == nil }, "City trip share must never include private notes")
        let url = try XCTUnwrap(trip.toURL())
        XCTAssertTrue(url.absoluteString.contains("/trip/"))
        XCTAssertFalse(url.absoluteString.contains("PRIVATE_DOOR_CODE"))

        // Single-place App Clip link also strips private notes.
        let placeURL = try XCTUnwrap(SharedPlaceData.from(place: taipeiPlaces[0]).toURL())
        XCTAssertTrue(placeURL.absoluteString.contains("/p/"))
        XCTAssertFalse(placeURL.absoluteString.contains("PRIVATE_DOOR_CODE"))
    }

    func testPlaceDetailGalleryCollectsMultiPhotoURLsDeduplicatesAndEnforcesAttributionProperty() throws {
        var state: UInt64 = 0xD00D_2090
        func nextInt(_ upper: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state % UInt64(upper))
        }
        let apiBase = "https://api.savvy.example"
        let pool = [
            "https://store.is.autonavi.com/showpic/a1.jpg",
            "https://aos-comment.amap.com/p/a2.jpg",
            "https://places.googleapis.com/v1/places/ChIJ123/photos/PH1/media?maxWidthPx=800",
            "https://places.googleapis.com/v1/places/ChIJ123/photos/PH2/media?maxWidthPx=800",
            "https://lh3.googleusercontent.com/p/abc123",
            "http://store.is.autonavi.com/insecure.jpg",
            "https://user:pass@store.is.autonavi.com/secret.jpg",
            "file:///tmp/local.jpg"
        ]

        // Deterministic multi-photo ordering & Railway proxy rewrite when direct Google key is absent.
        var multiPlace = fixtures[0]
        multiPlace.businessPhotoUrls = [pool[0], pool[2], pool[3], pool[0]]
        let multiItems = LivePlaceDetailGallery.resolveItems(
            for: multiPlace, hydrated: nil, allowsGooglePhotos: true, hasDirectGoogleKey: false, apiBaseURL: apiBase
        )
        XCTAssertEqual(multiItems.count, 3)
        XCTAssertFalse(multiItems[0].requiresGoogleAttribution)
        XCTAssertTrue(multiItems[1].requiresGoogleAttribution)
        XCTAssertTrue(multiItems[2].requiresGoogleAttribution)
        if case .proxied(let proxyURL) = multiItems[1].kind {
            XCTAssertEqual(proxyURL.path, "/v0/places/photo")
        } else {
            XCTFail("Expected Google v1 photo to rewrite to Railway proxy when direct key is absent")
        }

        // Direct Google photo item provides a Railway proxy fallback URL if direct loading fails;
        // non-Google and already-proxied items return nil.
        let directItems = LivePlaceDetailGallery.resolveItems(
            for: multiPlace, hydrated: nil, allowsGooglePhotos: true, hasDirectGoogleKey: true, apiBaseURL: apiBase
        )
        XCTAssertEqual(directItems.count, 3)
        XCTAssertNil(LivePlaceDetailGallery.proxyFallbackURL(for: directItems[0], apiBaseURL: apiBase))
        let fallbackProxy = try XCTUnwrap(LivePlaceDetailGallery.proxyFallbackURL(for: directItems[1], apiBaseURL: apiBase))
        XCTAssertEqual(fallbackProxy.path, "/v0/places/photo")
        XCTAssertNil(LivePlaceDetailGallery.proxyFallbackURL(for: multiItems[1], apiBaseURL: apiBase))

        // Railway proxy URLs in businessPhotoUrls and extraPhotoURLs must be excluded when allowsGooglePhotos == false.
        let rawProxyURL = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/PH1&maxWidthPx=800"))
        var proxyPlace = fixtures[0]
        proxyPlace.businessPhotoUrls = [rawProxyURL.absoluteString]
        let disallowedProxyItems = LivePlaceDetailGallery.resolveItems(
            for: proxyPlace,
            hydrated: nil,
            extraPhotoURLs: [(url: rawProxyURL, requiresGoogleAttribution: false)],
            allowsGooglePhotos: false,
            hasDirectGoogleKey: false,
            apiBaseURL: apiBase
        )
        XCTAssertTrue(disallowedProxyItems.isEmpty, "Proxy Google photos must be blocked when allowsGooglePhotos is false")

        // Map photo pins AND verified business photo gallery must never promote unverified sourceImageUrl
        // or hydrated saved-source/social preview images into unlabelled business photos.
        var sourceOnlyPlace = fixtures[0]
        sourceOnlyPlace.businessPhotoUrls = nil
        let sourcePreviewURL = try XCTUnwrap(URL(string: "https://cdn.example.invalid/post-screenshot.jpg"))
        sourceOnlyPlace.sourceImageUrl = sourcePreviewURL.absoluteString
        XCTAssertFalse(LiveBusinessPhotoSource.resolve(sourceOnlyPlace).hasPhoto)
        XCTAssertTrue(
            LivePlaceDetailGallery.resolveItems(
                for: sourceOnlyPlace,
                hydrated: .source(.savedSource(sourcePreviewURL)),
                allowsGooglePhotos: true,
                hasDirectGoogleKey: false,
                apiBaseURL: apiBase
            ).isEmpty,
            "sourceImageUrl and hydrated .savedSource must remain outside verified business gallery"
        )
        XCTAssertTrue(
            LivePlaceDetailGallery.resolveItems(
                for: sourceOnlyPlace,
                hydrated: .socialImage(UIImage()),
                allowsGooglePhotos: true,
                hasDirectGoogleKey: false,
                apiBaseURL: apiBase
            ).isEmpty,
            "Hydrated .socialImage must remain outside verified business gallery"
        )

        // Hydrated resolvedPhotoSet URLs passed via extraPhotoInputs strip sourceImageUrl & file:// URLs
        // while keeping up to 6 verified AMap + Railway-proxied Google photos with accurate per-URL attribution.
        let hydratedURLs: [URL] = [
            sourcePreviewURL,
            URL(fileURLWithPath: "/tmp/bundled-duplicate.jpg"),
            try XCTUnwrap(URL(string: "https://store.is.autonavi.com/showpic/hydrated1.jpg")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H1&maxWidthPx=800")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H2&maxWidthPx=800")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H3&maxWidthPx=800")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H4&maxWidthPx=800")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H5&maxWidthPx=800")),
            try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJ123/photos/H6&maxWidthPx=800"))
        ]
        let hydratedExtras = LivePlaceDetailGallery.extraPhotoInputs(from: hydratedURLs, apiBaseURL: apiBase)
        let hydratedGallery = LivePlaceDetailGallery.resolveItems(
            for: sourceOnlyPlace,
            hydrated: nil,
            extraPhotoURLs: hydratedExtras,
            allowsGooglePhotos: true,
            hasDirectGoogleKey: false,
            apiBaseURL: apiBase
        )
        XCTAssertEqual(hydratedGallery.count, LivePlaceDetailGallery.maxGalleryPhotos)
        XCTAssertFalse(hydratedGallery[0].requiresGoogleAttribution, "AMap photo must not force Google attribution")
        XCTAssertTrue(hydratedGallery.dropFirst().allSatisfy(\.requiresGoogleAttribution))
        XCTAssertFalse(hydratedGallery.contains(where: { $0.id == sourcePreviewURL.absoluteString }))

        // 100-trial seeded property test verifying max-6 cap, deduplication, HTTPS/credential safety, and attribution.
        for trial in 0..<100 {
            var p = fixtures[0]
            let count = nextInt(10)
            p.businessPhotoUrls = (0..<count).map { _ in pool[nextInt(pool.count)] }
            let allowsGoogle = (trial % 2 == 0)
            let items = LivePlaceDetailGallery.resolveItems(
                for: p, hydrated: nil, allowsGooglePhotos: allowsGoogle, hasDirectGoogleKey: false, apiBaseURL: apiBase
            )
            XCTAssertLessThanOrEqual(items.count, LivePlaceDetailGallery.maxGalleryPhotos)
            XCTAssertEqual(Set(items.map(\.id)).count, items.count, "Gallery items must be deduplicated")
            for item in items {
                if !allowsGoogle { XCTAssertFalse(item.requiresGoogleAttribution) }
                switch item.kind {
                case .remote(let url), .proxied(let url):
                    XCTAssertEqual(url.scheme?.lowercased(), "https")
                    XCTAssertNil(url.user)
                    XCTAssertNil(url.password)
                case .bundled:
                    break
                }
            }
        }
    }

    func testPlaceDetailGalleryAllowsNonMainlandProxyPhotosWhenTravelerInChinaAndKeepsMainlandAmapOnly() throws {
        let apiBase = "https://api.savvy.example"
        let amapURL = "https://store.is.autonavi.com/showpic/beijing-amap.jpg"
        let googleV1URL = "https://places.googleapis.com/v1/places/ChIJTaipei/photos/PH1/media?maxWidthPx=800"
        let unproxyableGoogleURL = "https://lh3.googleusercontent.com/p/unproxyable-cn"
        let proxy1 = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJTaipei/photos/P1&maxWidth=800"))
        let proxy2 = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJTaipei/photos/P2&maxWidth=800"))
        let proxy3 = try XCTUnwrap(URL(string: "\(apiBase)/v0/places/photo?ref=places/ChIJTaipei/photos/P3&maxWidth=800"))

        // (a) Non-Mainland venue (Taipei) renders Railway-proxied business photos even when traveler GPS is CN (platformAllowsGoogle == false).
        var taipeiPlace = fixtures[0]
        taipeiPlace.name = "醇一拉麵 總店"
        taipeiPlace.latitude = 25.0339
        taipeiPlace.longitude = 121.5645
        taipeiPlace.coordinateSystem = .wgs84
        taipeiPlace.businessPhotoUrls = [googleV1URL, unproxyableGoogleURL, proxy1.absoluteString]

        XCTAssertTrue(
            LivePlaceDetailGallery.allowsGoogleBusinessPhotos(for: taipeiPlace, platformAllowsGoogle: false),
            "Non-Mainland venue must allow Railway-proxied Google business photos when traveler is in CN"
        )
        let taipeiExtras = LivePlaceDetailGallery.extraPhotoInputs(from: [proxy1, proxy2], apiBaseURL: apiBase)
        let taipeiItems = LivePlaceDetailGallery.resolveItems(
            for: taipeiPlace,
            hydrated: .proxiedGoogle(proxy3),
            extraPhotoURLs: taipeiExtras,
            platformAllowsGoogle: false,
            hasDirectGoogleKey: true,
            apiBaseURL: apiBase
        )
        XCTAssertEqual(taipeiItems.count, 4, "Should resolve rewritten v1 proxy + proxy1 + proxy2 + hydrated proxy3, skipping unproxyable direct Google URL in CN")
        XCTAssertTrue(taipeiItems.allSatisfy(\.requiresGoogleAttribution), "All Google/proxied Taipei photos must carry Google attribution")
        for item in taipeiItems {
            if case .proxied(let url) = item.kind {
                XCTAssertEqual(url.path, "/v0/places/photo")
            } else {
                XCTFail("Expected Railway .proxied item for Taipei venue when traveler is in CN, got \(item.kind)")
            }
        }

        // (b) Mainland China venues (Beijing WGS-84 & Shanghai GCJ-02) remain strictly non-Google / AMap-only when platformAllowsGoogle == false.
        var beijingPlace = fixtures[2]
        beijingPlace.name = "北京三里屯餐廳"
        beijingPlace.latitude = 39.9042
        beijingPlace.longitude = 116.4074
        beijingPlace.coordinateSystem = .wgs84
        beijingPlace.businessPhotoUrls = [amapURL, googleV1URL, proxy1.absoluteString]

        XCTAssertFalse(
            LivePlaceDetailGallery.allowsGoogleBusinessPhotos(for: beijingPlace, platformAllowsGoogle: false),
            "Mainland China venue must block Google/proxied photos when platformAllowsGoogle is false"
        )
        let beijingItems = LivePlaceDetailGallery.resolveItems(
            for: beijingPlace,
            hydrated: .proxiedGoogle(proxy3),
            extraPhotoURLs: taipeiExtras,
            platformAllowsGoogle: false,
            hasDirectGoogleKey: false,
            apiBaseURL: apiBase
        )
        XCTAssertEqual(beijingItems.count, 1)
        XCTAssertEqual(beijingItems[0].id, amapURL)
        XCTAssertFalse(beijingItems[0].requiresGoogleAttribution)

        var shanghaiPlace = fixtures[2]
        shanghaiPlace.name = "上海靜安咖啡"
        shanghaiPlace.latitude = 31.2304
        shanghaiPlace.longitude = 121.4737
        shanghaiPlace.coordinateSystem = .gcj02
        shanghaiPlace.businessPhotoUrls = [googleV1URL, proxy1.absoluteString]
        XCTAssertFalse(LivePlaceDetailGallery.allowsGoogleBusinessPhotos(for: shanghaiPlace, platformAllowsGoogle: false))
        XCTAssertTrue(
            LivePlaceDetailGallery.resolveItems(
                for: shanghaiPlace,
                hydrated: .proxiedGoogle(proxy3),
                extraPhotoURLs: taipeiExtras,
                platformAllowsGoogle: false,
                hasDirectGoogleKey: false,
                apiBaseURL: apiBase
            ).isEmpty
        )

        // Invalid coordinates fail closed when platformAllowsGoogle == false.
        var invalidPlace = fixtures[0]
        invalidPlace.latitude = 0
        invalidPlace.longitude = 0
        XCTAssertFalse(LivePlaceDetailGallery.allowsGoogleBusinessPhotos(for: invalidPlace, platformAllowsGoogle: false))
    }

    func testPlaceDetailSilencesApplePlaceNotFoundError() async throws {
#if targetEnvironment(simulator)
        var place = fixtures[0]
        place.name = "醇一拉麵 總店"
        place.address = "台北市大安區市民大道四段123號"
        let pin = try XCTUnwrap(LiveMapPlace.saved(place))
        let reader = NotFoundPlaceInformationReader()
        let infoModel = LivePlaceInformationModel(reader: reader) { owner, generation in
            owner == "cn-traveler" && generation == 1
        }
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Test requires foreground simulator UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "place-detail-silent-error.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        let root = LivePlaceDetail(
            pin: pin,
            isSaving: false,
            saveError: nil,
            ownerSubject: "cn-traveler",
            sessionGeneration: 1,
            informationModel: infoModel,
            onSave: nil,
            onDirections: {},
            onAddToOuting: nil,
            canAddToOuting: false,
            onClose: {}
        )
        .environment(\.appLanguageSettings, language)
        .environment(\.locale, Locale(identifier: "zh-Hant"))

        let host = UIHostingController(rootView: root)
        let size = CGSize(width: 393, height: 852)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            infoModel.cancel()
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let notFoundExpectation = expectation(description: "Background Apple Maps lookup finishes with .notFound")
        let cancellable = infoModel.$error
            .filter { $0 == .notFound }
            .prefix(1)
            .sink { _ in notFoundExpectation.fulfill() }
        await fulfillment(of: [notFoundExpectation], timeout: 3)
        withExtendedLifetime(cancellable) {}
        try await Task.sleep(nanoseconds: 250_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        XCTAssertEqual(infoModel.error, .notFound)

        func collectVisibleText(from object: Any) -> [String] {
            var texts: [String] = []
            if let label = object as? UILabel, let text = label.text, !text.isEmpty {
                texts.append(text)
            }
            if let element = object as? NSObject {
                if let accLabel = element.accessibilityLabel, !accLabel.isEmpty {
                    texts.append(accLabel)
                }
                if let accValue = element.accessibilityValue, !accValue.isEmpty {
                    texts.append(accValue)
                }
                if let elements = element.accessibilityElements {
                    for child in elements {
                        texts.append(contentsOf: collectVisibleText(from: child))
                    }
                }
            }
            if let view = object as? UIView {
                for subview in view.subviews {
                    texts.append(contentsOf: collectVisibleText(from: subview))
                }
            }
            return texts
        }

        let renderedTexts = collectVisibleText(from: host.view)
        XCTAssertTrue(
            renderedTexts.contains(where: { $0.contains("醇一拉麵 總店") }),
            "Expected place title in rendered accessibility tree, got: \(renderedTexts)"
        )
        for forbidden in ["找不到確切符合的 Apple 地點", "No exact Apple place match", "重試", "Retry"] {
            XCTAssertFalse(
                renderedTexts.contains(where: { $0.contains(forbidden) }),
                "Place Detail must never display Apple enrichment error text '\(forbidden)'"
            )
        }
#else
        throw XCTSkip("Requires simulator UIWindowScene")
#endif
    }

    func testAssistantGroundingPlacesDecodingSanitizationAndBackwardsCompatibility() async throws {
        // 0. Request builder opts into Google Maps grounding attribution (supportsGroundingSources: true).
        let builtRequest = try XCTUnwrap(
            LiveGroundedAssistantClient.buildRequest(
                query: "台北拉麵",
                places: fixtures,
                language: .traditionalChinese,
                activeCity: .taipei
            )
        )
        XCTAssertEqual(builtRequest.supportsGroundingSources, true)
        let encodedRequestData = try JSONEncoder().encode(builtRequest)
        let encodedRequestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedRequestData) as? [String: Any])
        XCTAssertEqual(encodedRequestJSON["supportsGroundingSources"] as? Bool, true)

        // 1. Decoding payload WITH groundingPlaces (including valid URLs, invalid/unsafe URLs, duplicates, and >6 overflow).
        let payloadWithGrounding = #"""
        {
          "answer": "推薦台北深夜拉麵與咖啡。",
          "matchedPlaceIds": ["00000000-0000-4000-8000-000000000001"],
          "detectedUrl": null,
          "taxiCard": null,
          "mode": "gemini",
          "model": "gemini-2.5-flash",
          "groundingPlaces": [
            {"title": "醇一拉麵 總店", "uri": "https://maps.google.com/?cid=1001", "placeId": "ChIJ_Ramen1"},
            {"title": "Duplicate By PlaceId", "uri": "https://maps.google.com/?cid=1001-alt", "placeId": "chij_ramen1"},
            {"title": "Duplicate By URI", "uri": "https://maps.google.com/?cid=1001", "placeId": "ChIJ_Other"},
            {"title": "   ", "uri": "https://maps.google.com/?cid=blank"},
            {"title": "Insecure HTTP", "uri": "http://maps.google.com/?cid=insecure"},
            {"title": "XSS Scheme", "uri": "javascript:alert(1)"},
            {"title": "File Scheme", "uri": "file:///etc/passwd"},
            {"title": "Credentialed URL", "uri": "https://user:pass@maps.google.com/?cid=secret"},
            {"title": "Localhost", "uri": "https://localhost/maps"},
            {"title": "Loopback IP", "uri": "https://127.0.0.1/maps"},
            {"title": "IPv6 Literal", "uri": "https://[::1]/maps"},
            {"title": "Private TLD", "uri": "https://maps.internal/place"},
            {"title": "Empty Label Host", "uri": "https://maps..google.com/?cid=bad"},
            {"title": "Onns Shisha Bar", "uri": "https://maps.app.goo.gl/onns123", "placeId": "ChIJ_Onns"},
            {"title": "Rufous Coffee", "uri": "https://www.google.com/maps/place/?q=place_id:ChIJ_Rufous"},
            {"title": "Fika Fika Cafe", "uri": "https://maps.google.com/?cid=1004", "placeId": "ChIJ_Fika"},
            {"title": "Simple Kaffa", "uri": "https://maps.google.com/?cid=1005", "placeId": "ChIJ_Kaffa"},
            {"title": "Moonshine Coffee", "uri": "https://maps.google.com/?cid=1006", "placeId": "ChIJ_Moon"},
            {"title": "Seventh Overflow Place", "uri": "https://maps.google.com/?cid=1007", "placeId": "ChIJ_Seven"}
          ]
        }
        """#

        let decoded = try JSONDecoder().decode(SaveAssistantQueryResponse.self, from: Data(payloadWithGrounding.utf8))
        XCTAssertEqual(decoded.groundingPlaces?.count, 19)

        let local = LiveGroundedPlaceAssistant.evaluate(query: "台北拉麵", in: fixtures)
        let sanitized = LiveGroundedAssistantClient.sanitize(
            response: decoded,
            against: fixtures,
            language: .traditionalChinese,
            fallback: local
        )
        XCTAssertEqual(sanitized.source, .gemini)
        XCTAssertEqual(sanitized.groundingPlaces.count, LiveGroundedAssistantClient.maxGroundingPlaces)
        XCTAssertEqual(
            sanitized.groundingPlaces.map(\.title),
            ["醇一拉麵 總店", "Onns Shisha Bar", "Rufous Coffee", "Fika Fika Cafe", "Simple Kaffa", "Moonshine Coffee"]
        )
        XCTAssertEqual(sanitized.groundingPlaces[0].placeId, "ChIJ_Ramen1")
        XCTAssertNil(sanitized.groundingPlaces[2].placeId)
        for place in sanitized.groundingPlaces {
            XCTAssertNotNil(LiveGroundedAssistantClient.validatedPublicHTTPSURL(place.uri))
        }

        // 2. Backwards-compatible decoding when groundingPlaces is omitted, null, or empty [].
        for (label, extraField) in [
            ("omitted", ""),
            ("null", #", "groundingPlaces": null"#),
            ("empty", #", "groundingPlaces": []"#)
        ] {
            let legacyJSON = #"""
            {
              "answer": "找到 1 個台北地點。",
              "matchedPlaceIds": ["00000000-0000-4000-8000-000000000001"],
              "detectedUrl": null,
              "taxiCard": null,
              "mode": "gemini",
              "model": "gemini-2.5-flash"\#(extraField)
            }
            """#
            let response = try JSONDecoder().decode(SaveAssistantQueryResponse.self, from: Data(legacyJSON.utf8))
            let reply = LiveGroundedAssistantClient.sanitize(
                response: response,
                against: fixtures,
                language: .traditionalChinese,
                fallback: local
            )
            XCTAssertTrue(reply.groundingPlaces.isEmpty, "Expected empty groundingPlaces for \(label) payload")
            XCTAssertEqual(reply.matches.count, 1, "Saved matches must decode cleanly for \(label) payload")
        }

        // 3. Resilient resolve(...) preserves groundingPlaces on success and empties them on offline fallback.
        let resolved = try await LiveGroundedAssistantClient.resolve(
            query: "台北拉麵",
            places: fixtures,
            language: .traditionalChinese,
            activeCity: .taipei,
            remote: { _ in decoded }
        )
        XCTAssertEqual(resolved.groundingPlaces.count, 6)

        let offline = try await LiveGroundedAssistantClient.resolve(
            query: "台北拉麵",
            places: fixtures,
            language: .traditionalChinese,
            activeCity: .taipei,
            remote: { _ in throw URLError(.notConnectedToInternet) }
        )
        XCTAssertEqual(offline.source, .localFallback)
        XCTAssertTrue(offline.groundingPlaces.isEmpty)
    }

    func testAssistantGroundingPlacesCardComponentLightAndDark() async throws {
        let groundingPlaces = [
            LiveAssistantGroundingPlace(
                title: "醇一拉麵 總店",
                uri: "https://maps.google.com/?cid=1001",
                placeId: "ChIJ_Ramen1"
            ),
            LiveAssistantGroundingPlace(
                title: "Onns Shisha Bar",
                uri: "https://maps.app.goo.gl/onns123",
                placeId: "ChIJ_Onns"
            ),
            LiveAssistantGroundingPlace(
                title: "Blocked HTTP",
                uri: "http://maps.google.com/?cid=bad",
                placeId: "ChIJ_Bad"
            )
        ]
        try await recordComponent("ai-grounding-places-card") {
            VStack {
                LiveAssistantGroundingPlacesCard(
                    places: groundingPlaces,
                    onCaptureURL: { _ in XCTFail("Rendering must not trigger capture") }
                )
                Spacer()
            }
        }
    }

    func testMapDeclutterLabelThresholdsAndClusteringSpan() {
        // City / district zoom hides floating name pills unless the pin is active.
        let citySpan = MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
        let districtSpan = MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
        let streetSpan = MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: citySpan, isActive: false))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: districtSpan, isActive: false))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: citySpan, isActive: true))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: streetSpan, isActive: false))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: MKCoordinateSpan(latitudeDelta: .nan, longitudeDelta: 0.01), isActive: false))

        // Wider clustering span stays finite, clamped, and strictly broader than visibleSpan.
        let widened = LiveInteractiveMapSurface.clusteringSpan(for: citySpan)
        XCTAssertGreaterThan(widened.latitudeDelta, citySpan.latitudeDelta)
        XCTAssertGreaterThan(widened.longitudeDelta, citySpan.longitudeDelta)
        let extreme = LiveInteractiveMapSurface.clusteringSpan(for: MKCoordinateSpan(latitudeDelta: 170, longitudeDelta: 340))
        XCTAssertLessThanOrEqual(extreme.latitudeDelta, 180.0)
        XCTAssertLessThanOrEqual(extreme.longitudeDelta, 360.0)

        // Heat zone overview threshold: shown above 0.022, hidden at street zoom <= 0.022 or NaN.
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: citySpan))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: districtSpan))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: MKCoordinateSpan(latitudeDelta: 0.022, longitudeDelta: 0.022)))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: streetSpan))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: MKCoordinateSpan(latitudeDelta: .nan, longitudeDelta: 0.05)))
    }

    func testBuild238MapPOICleanSelectionNoLoadingPopupAndModalPrefetchGuard() throws {
        // 1. Native Apple Maps POI tap NEVER spawns a duplicate black searchPin (and clears stale searchPin);
        // explicit Map Search selection still sets searchPin for unsaved places.
        let searchPlace = fixtures[0]
        let savedPin = try XCTUnwrap(LiveMapPlace.saved(searchPlace))
        let searchItem = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: 25.0339, longitude: 121.5645)))
        searchItem.name = "Apple Maps POI Cafe"
        let poiSearchPin = try XCTUnwrap(LiveMapPlace.search(searchItem))

        XCTAssertNil(
            LivePlanningMapRoot.resolvedSearchPinAfterSelection(
                currentSearchPin: nil,
                resolvedPin: poiSearchPin,
                fromMapFeature: true
            ),
            "Native Apple Maps POI tap must NOT spawn a Savvy black searchPin over Apple's native POI"
        )
        XCTAssertNil(
            LivePlanningMapRoot.resolvedSearchPinAfterSelection(
                currentSearchPin: poiSearchPin,
                resolvedPin: poiSearchPin,
                fromMapFeature: true
            ),
            "Native Apple Maps POI tap must clear any stale searchPin"
        )
        XCTAssertEqual(
            LivePlanningMapRoot.resolvedSearchPinAfterSelection(
                currentSearchPin: nil,
                resolvedPin: poiSearchPin,
                fromMapFeature: false
            )?.id,
            poiSearchPin.id,
            "Explicit Map Search selection must still drop a searchPin"
        )
        XCTAssertEqual(
            LivePlanningMapRoot.resolvedSearchPinAfterSelection(
                currentSearchPin: poiSearchPin,
                resolvedPin: savedPin,
                fromMapFeature: false
            )?.id,
            poiSearchPin.id
        )

        // 2. Noisy "正在取得 Apple Maps 地點…" loading popup never shows while resolving; error-only overlay stays available.
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowRequestStatusOverlay(isLoading: true, hasError: false))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowRequestStatusOverlay(isLoading: false, hasError: false))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowRequestStatusOverlay(isLoading: false, hasError: true))

        // 3. selectedFeature lifecycle keeps native POI steady while detail sheet is open (zero color flash),
        // clears cleanly on sheet dismiss (activePinID -> nil), and invalidates when saved or switched.
        XCTAssertEqual(
            LiveInteractiveMapSurface.featureSelectionAction(
                forActivePinID: poiSearchPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                hasSelectedFeature: true,
                isLoadingFeature: false
            ),
            .keep
        )
        XCTAssertEqual(
            LiveInteractiveMapSurface.featureSelectionAction(
                forActivePinID: nil,
                selectedFeaturePinID: poiSearchPin.id,
                hasSelectedFeature: true,
                isLoadingFeature: false
            ),
            .clearSelection
        )
        XCTAssertEqual(
            LiveInteractiveMapSurface.featureSelectionAction(
                forActivePinID: savedPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                hasSelectedFeature: true,
                isLoadingFeature: false
            ),
            .invalidate
        )
        XCTAssertEqual(
            LiveInteractiveMapSurface.featureSelectionAction(
                forActivePinID: nil,
                selectedFeaturePinID: nil,
                hasSelectedFeature: true,
                isLoadingFeature: true
            ),
            .keep,
            "In-flight silent MKMapItemRequest resolution must not be cleared before it completes"
        )
        XCTAssertTrue(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionOnPinsChange(
                activePinID: poiSearchPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            )
        )
        XCTAssertTrue(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionOnPinsChange(
                activePinID: nil,
                selectedFeaturePinID: nil,
                isLoadingFeature: true
            ),
            "Background pins update during in-flight MKMapItemRequest must never cancel Tap 1 mid-animation"
        )
        XCTAssertFalse(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionOnPinsChange(
                activePinID: savedPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            )
        )
        XCTAssertFalse(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionOnPinsChange(
                activePinID: nil,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            )
        )

        // 3b. Opening THIS POI's own detail sheet disables `isInteractive` (`mapCanSelect`), which must NOT
        // slam `selectedFeature = nil` mid-animation; leaving the map / opening Search (`activePinID == nil`) still invalidates.
        XCTAssertTrue(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionWhenDisabled(
                activePinID: poiSearchPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            ),
            "Opening this POI's own detail sheet must keep Apple Maps native pin-pop animation intact"
        )
        XCTAssertTrue(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionWhenDisabled(
                activePinID: savedPin.id,
                selectedFeaturePinID: savedPin.id,
                isLoadingFeature: false
            ),
            "Already-saved POI resolved to savedPin.id must also preserve selection while its sheet is open"
        )
        XCTAssertFalse(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionWhenDisabled(
                activePinID: nil,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            ),
            "Leaving map / opening Search (`activePinID == nil`) must still invalidate stale feature selection"
        )
        XCTAssertFalse(
            LiveInteractiveMapSurface.shouldPreserveFeatureSelectionWhenDisabled(
                activePinID: savedPin.id,
                selectedFeaturePinID: poiSearchPin.id,
                isLoadingFeature: false
            ),
            "Saving an unsaved POI (switching activePinID from search -> saved) must invalidate native feature selection"
        )

        // 4. Prefetch pauses while a modal place detail sheet covers the map so RenderablePinGroup.id never mutates behind it.
        XCTAssertFalse(LiveInteractiveMapSurface.shouldPrefetchPinImages(activePinID: savedPin.id))
        XCTAssertFalse(LiveInteractiveMapSurface.shouldPrefetchPinImages(activePinID: poiSearchPin.id))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldPrefetchPinImages(activePinID: nil))

        // 5. Source contracts confirming loading popup removal and clean feature-selection wiring.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let surfaceSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(surfaceSource.contains("正在取得 Apple Maps 地點"))
        XCTAssertFalse(surfaceSource.contains("Opening Apple Maps place"))
        XCTAssertTrue(surfaceSource.contains("if let resolvedID = onSelectMapFeature(pin)"))
        XCTAssertTrue(surfaceSource.contains("shouldPreserveFeatureSelectionWhenDisabled"))
        XCTAssertTrue(surfaceSource.contains("isLoadingFeature: isLoading"))
        XCTAssertTrue(surfaceSource.contains("Self.shouldPrefetchPinImages(activePinID: activePinID)"))

        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("onSelectMapFeature: { selectMapPin($0, fromMapFeature: true) }"))
        XCTAssertTrue(mapRootSource.contains("private func selectMapPin(_ pin: LiveMapPlace, fromMapFeature: Bool = false) -> String?"))
        XCTAssertTrue(mapRootSource.contains("resolvedSearchPinAfterSelection"))
    }

    func testBuild243MonetizationTiersDailyAILimitAndRailwayGoogleMapsListImport() async throws {
        // 1. Authoritative Day-1 Free Tier boundaries (50 places + 10 AI/day)
        XCTAssertEqual(SAVEProAccessPolicy.freeSavedPlaceLimit, 50)
        XCTAssertEqual(SAVEProAccessPolicy.freeDailyAILimit, 10)
        XCTAssertEqual(SavvyClipPolicyConfig.default.freeSavedPlaceLimit, 50)
        XCTAssertEqual(ClipListSaveCounts.freeLimit, 50)

        // 2. HTTP 429 daily_ai_limit_reached detection
        let limitBody = #"{"code":"daily_ai_limit_reached","error":"Daily free Savvy AI limit reached (10/day).","limit":10,"used":10,"resetAt":"2026-12-07T00:00:00.000Z"}"#
        let parsed = try XCTUnwrap(SaveAssistantDailyLimitError.from(statusCode: 429, body: limitBody))
        XCTAssertEqual(parsed.limit, 10)
        XCTAssertEqual(parsed.used, 10)
        XCTAssertEqual(parsed.resetAt, "2026-12-07T00:00:00.000Z")
        XCTAssertEqual(
            SaveAssistantDailyLimitError.from(SupabaseError.apiError(429, limitBody)),
            parsed
        )
        XCTAssertNil(SaveAssistantDailyLimitError.from(statusCode: 429, body: #"{"error":"rate_limited"}"#))
        XCTAssertNil(SaveAssistantDailyLimitError.from(statusCode: 500, body: limitBody))

        // 3. Railway Google Maps shared-list DTO conversion & URL detection
        let imported = SaveGoogleMapsListImportResponse(
            title: "台北必去清單",
            totalCount: 2,
            places: [
                SaveGoogleMapsListImportedPlace(
                    name: "興波咖啡 Simple Kaffa",
                    address: "台北市中正區忠孝東路二段27號",
                    latitude: 25.0442,
                    longitude: 121.5295,
                    placeKey: "k1"
                ),
                SaveGoogleMapsListImportedPlace(
                    name: "Bad Coord",
                    address: "Invalid",
                    latitude: .nan,
                    longitude: 121.5,
                    placeKey: "k2"
                )
            ]
        )
        let analysis = imported.toGoogleMapsListAnalysis()
        XCTAssertEqual(analysis.title, "台北必去清單")
        XCTAssertEqual(analysis.candidates.count, 1)
        XCTAssertEqual(analysis.candidates.first?.name, "興波咖啡 Simple Kaffa")
        XCTAssertNil(analysis.notice)

        XCTAssertTrue(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL("https://maps.app.goo.gl/abc123XYZ"))
        XCTAssertTrue(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL("https://www.google.com/maps/placelists/list/abcdefghij12345"))
        XCTAssertFalse(SocialLinkReviewCandidateService.isGoogleMapsListCandidateURL("https://www.instagram.com/p/abc123/"))

        // 4. SocialLinkReviewCandidateService tries Railway importer FIRST for maps.app.goo.gl list links
        let importerCalled = LockedCounter()
        let service = SocialLinkReviewCandidateService(
            googleMapsListImporter: { rawURL in
                if rawURL == "https://maps.app.goo.gl/taipeiList888" {
                    importerCalled.increment()
                    return analysis
                }
                return nil
            }
        )
        let shortURL = try XCTUnwrap(URL(string: "https://maps.app.goo.gl/taipeiList888"))
        let candidates = try await service.reviewCandidates(from: shortURL)
        XCTAssertEqual(importerCalled.value, 1)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.candidateName, "興波咖啡 Simple Kaffa")
        XCTAssertEqual(candidates.first?.reviewState, "map_match_ready")

        // 5. Source contracts: Paywall 3 perks, AI chat upgrade banner, Capture Google Maps List primary row
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let paywallComponents = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Paywall/SavvyPaywallComponents.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(paywallComponents.contains("無限地點收藏（免費版 \\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個）"))
        XCTAssertTrue(paywallComponents.contains("一鍵匯入 IG、Threads 與地圖多店清單"))
        XCTAssertTrue(paywallComponents.contains("無限 Savvy AI 與截圖存店（免費版每日 \\(SAVEProAccessPolicy.freeDailyAILimit) 次）"))

        let captureSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(captureSource.contains("capture.importGoogleMapsList"))
        XCTAssertTrue(captureSource.contains("匯入 Google Maps 清單"))
        XCTAssertTrue(captureSource.contains("capture.gmapsListHelper"))
        XCTAssertTrue(captureSource.contains("capture.gmapsListPasteAndImport"))
        XCTAssertTrue(captureSource.contains("capture.importGoogleTakeout"))

        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("SaveAssistantDailyLimitError.from(error)"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.dailyLimitBanner"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.upgradePro"))
        XCTAssertTrue(mapRootSource.contains("升級 Savvy Pro"))
        XCTAssertTrue(mapRootSource.contains("SavvyPaywallView(trigger: paywallTrigger)"))
    }

    func testAssistantModesCycleAndNeverClaimSavesOnEmptyAccounts() {
        for mode in SavvyAIMode.allCases {
            for step in -100...100 {
                XCTAssertEqual(mode.shifted(step).shifted(-step), mode)
                XCTAssertEqual(mode.shifted(step + 4), mode.shifted(step))
            }
            XCTAssertEqual(Set([mode.shifted(-1), mode, mode.shifted(1)]).count, 3)
        }
        for language in AppLanguage.allCases {
            let prompts = SavvyAIMode.allCases.map { $0.prompt(language, hasPlaces: false) }
            XCTAssertEqual(Set(prompts).count, 4)
            XCTAssertNotEqual(prompts.first, SavvyAIMode.explore.prompt(language, hasPlaces: true))
        }
    }

    func testAssistantDayRouteOnlyUsesOrderedCurrentStamps() async throws {
        func stamp(_ name: String) -> Place {
            Place(id: UUID(), name: name, address: "", latitude: 25, longitude: 121,
                  googlePlaceId: nil, category: .cafe, status: .wantToGo, rating: nil, note: nil,
                  sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil, extractedDishes: nil,
                  priceRange: nil, recommender: nil, googleRating: nil, googlePriceLevel: nil,
                  openingHours: nil, createdAt: Date())
        }
        let a = stamp("A"), b = stamp("B")
        let saved = [a.id: a, b.id: b]
        let ids = [b.id, UUID(), b.id, a.id]
        for turn in [
            LiveUnifiedSearchChatTurn(role: .user, text: "ask", matchedPlaceIDs: ids),
            LiveUnifiedSearchChatTurn(role: .assistant, text: "error", matchedPlaceIDs: ids, isError: true),
            LiveUnifiedSearchChatTurn(role: .assistant, text: "quota", matchedPlaceIDs: ids, isDailyAILimitReached: true)
        ] {
            XCTAssertTrue(SavvyAIDayRoute.matches(turn, in: saved).isEmpty)
        }
        let reply = LiveUnifiedSearchChatTurn(role: .assistant, text: "B then A", matchedPlaceIDs: ids)
        let route = SavvyAIDayRoute(places: SavvyAIDayRoute.matches(reply, in: saved))
        XCTAssertEqual(route.stops.map(\.placeID), [b.id, a.id])
        XCTAssertEqual(route.stops.map(\.orderIndex), [0, 1])
        XCTAssertTrue(route.stops.allSatisfy { $0.day == 1 && $0.startTime == nil })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let persistence = ReviewDemoTripPersistence(fileURL: url)
        let store = TripPackStore(userID: "fixture", persistence: persistence)
        let trip = await store.createTrip(fromPlanNamed: "Walk", city: "", stops: route.stops)
        XCTAssertNotNil(trip)
        let stored = try await persistence.fetchTrips(for: "fixture")
        XCTAssertEqual(stored.first?.places.map(\.placeId), [b.id, a.id])
    }

    func testAssistantEyesAreQuietAcrossDraftsAndSettleAfterOneReaction() {
        for mood in SavvyCompanionMood.allCases {
            XCTAssertEqual(SavvyAIEyePose.initial(for: mood, animated: false), .rest)
        }
        XCTAssertEqual(SavvyAIEyePose.initial(for: .idle, animated: true), .rest)
        XCTAssertEqual(SavvyAIEyePose.initial(for: .listening, animated: true), .alert)
        XCTAssertEqual(SavvyAIEyePose.initial(for: .searching, animated: true), .reading)
        XCTAssertEqual(SavvyAIEyePose.initial(for: .typing, animated: true), .reading)
        XCTAssertEqual(SavvyAIEyePose.reading.next, .reading)
        XCTAssertEqual(SavvyAIEyePose.initial(for: .happy, animated: true, previous: .thinking), .smile)
        XCTAssertEqual(SavvyAIEyePose.initial(for: .confused, animated: true, previous: .thinking), .unsure)
        for mood in [SavvyCompanionMood.happy, .confused] {
            XCTAssertEqual(SavvyAIEyePose.initial(for: mood, animated: true, previous: mood), .rest)
            XCTAssertEqual(SavvyAIEyePose.initial(for: mood, animated: true, previous: .searching), .rest)
        }
        for mood in [SavvyCompanionMood.listening, .happy, .celebrate, .confused, .failed] {
            let first = SavvyAIEyePose.initial(for: mood, animated: true)
            XCTAssertNotEqual(first, .rest)
            XCTAssertEqual(first.next, .rest)
            var pose = first.next
            for _ in 0..<30 {
                XCTAssertTrue(pose == .rest || pose == .blink, "Replayed reaction for \(mood)")
                pose = pose.next
            }
        }
        XCTAssertEqual(SavvyAIEyePose.rest.next, .blink)
        XCTAssertEqual(SavvyAIEyePose.blink.next, .rest)
    }

    func testAssistantGlancesOnceThenWavesUntilTheRequestEnds() {
        let glance = SavvyAIEyePose.initial(for: .thinking, animated: true)
        XCTAssertEqual(glance, .glance)
        XCTAssertNil(glance.activeDot)
        XCTAssertEqual(glance.hold, .milliseconds(300))
        var pose = glance.next
        for step in 0..<300 {
            XCTAssertEqual(pose.activeDot, step % 3)
            XCTAssertEqual(pose.hold, .milliseconds(460))
            XCTAssertEqual(pose.hold, .seconds(pose.transitionDuration))
            pose = pose.next
        }
        for mood in SavvyCompanionMood.allCases where mood != .thinking {
            let response = SavvyAIEyePose.initial(for: mood, animated: true, previous: .thinking)
            XCTAssertNil(response.activeDot)
            XCTAssertNil(response.next.activeDot)
        }
    }

    func testAssistantRendersStableSilhouetteAndCapsuleEyesAtDockAndHeaderSizes() throws {
        for size: CGFloat in [52, SavvyAIAvatar.headerSize, 54] {
            let side = Int(size * 3)
            func pixels(_ pose: SavvyAIEyePose) throws -> [UInt8] {
                let renderer = ImageRenderer(content: SavvyAIAvatarFace(size: size, expression: pose).background(.white))
                renderer.scale = 3
                var gray = [UInt8](repeating: 0, count: side * side)
                try gray.withUnsafeMutableBytes { buffer in
                    let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: side, height: side,
                                                         bitsPerComponent: 8, bytesPerRow: side,
                                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                    // Draw vectors directly so the first sample never waits on a cold Metal pipeline.
                    context.scaleBy(x: 3, y: 3)
                    renderer.render(rasterizationScale: 3) { bounds, draw in
                        XCTAssertEqual(bounds, CGSize(width: size, height: size))
                        draw(context)
                    }
                }
                return gray
            }
            let rest = try pixels(.rest)
            let center = side / 2
            XCTAssertGreaterThan(rest[0], 200)
            XCTAssertLessThan(rest[center * side + center], 60)
            for pose in SavvyAIEyePose.allCases {
                let frame = try pixels(pose)
                let outerChanged = frame.indices.contains { index in
                    let dx = abs(index % side - center), dy = abs(index / side - center)
                    // Antialiasing can round a boundary pixel by one gray level, even on repeated renders.
                    guard dx > side / 3 || dy > side / 4 else { return false }
                    let moved = (frame[index] > 128) != (rest[index] > 128)
                    return moved || abs(Int(frame[index]) - Int(rest[index])) > 1
                }
                XCTAssertFalse(outerChanged, "Face moved outside the eye area for \(pose) at \(size) pt")
                if pose != .rest {
                    XCTAssertTrue(frame.indices.contains { abs(Int(frame[$0]) - Int(rest[$0])) > 64 }, "Missing eye response for \(pose)")
                }
                if let active = pose.activeDot {
                    let rows = (side / 4)..<(side * 3 / 4)
                    for index in 0..<3 {
                        let x = center + Int((Double(index - 1) * Double(side) * 0.19).rounded())
                        let column = rows.map { frame[$0 * side + x] }
                        let peak = try XCTUnwrap(column.max())
                        XCTAssertGreaterThan(peak, 100, "Missing dot \(index) at \(size) pt")
                        XCTAssertEqual(peak > 200, index == active, "Exactly one dot should be highlighted")
                        let dot = rows.filter { frame[$0 * side + x] > 100 }
                        let midY = try Double(XCTUnwrap(dot.first) + XCTUnwrap(dot.last) + 1) / 2
                        XCTAssertEqual(midY / Double(side), index == active ? 0.46 : 0.5, accuracy: 0.015)
                        XCTAssertEqual(Double(dot.count) / Double(side), index == active ? 0.135 : 0.108, accuracy: 0.02)
                    }
                    for gap in [center - side / 10, center + side / 10] {
                        XCTAssertTrue(rows.allSatisfy { frame[$0 * side + gap] < 60 }, "Dots must stay separate")
                    }
                }
                guard [.rest, .reading, .alert, .glance].contains(pose) else { continue }
                for range in [(side / 5)..<center, center..<(side * 4 / 5)] {
                    let height = (side / 4..<side * 3 / 4).filter { y in
                        range.contains { x in frame[y * side + x] > 160 }
                    }.count
                    XCTAssertEqual(Double(height) / Double(side), pose == .alert ? 0.308 : 0.285, accuracy: 0.02)
                }
            }
        }
    }

    func testAssistantUsesOneFaceAcrossSearchAndConversation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Prototypes/DatePlanDemo/Main")
        let library = try String(contentsOf: root.appendingPathComponent("LivePlanningLibrary.swift"), encoding: .utf8)
        let map = try String(contentsOf: root.appendingPathComponent("LivePlanningMapRoot.swift"), encoding: .utf8)
        let home = try String(contentsOf: root.appendingPathComponent("SavvyMoseyHomeView.swift"), encoding: .utf8)
        func view(_ name: String, in source: String) throws -> Substring {
            let start = try XCTUnwrap(source.range(of: "struct \(name): View"))
            let end = try XCTUnwrap(source.range(of: "\n}", range: start.upperBound..<source.endIndex))
            return source[start.lowerBound..<end.upperBound]
        }
        let bar = try view("LiveUnifiedBottomSearchBar", in: library)
        let search = try view("LiveUnifiedSearchAIUpwardSheet", in: library)
        let chat = try view("LiveUnifiedSearchAIConversationSheet", in: map)
        XCTAssertFalse(bar.contains("Avatar(") || bar.contains("CompanionEyes("))
        for source in [bar, search, chat] {
            XCTAssertFalse(source.contains("typingPulse:"))
        }
        for source in [search, chat] {
            XCTAssertEqual(source.components(separatedBy: "SavvyAIAvatar(").count - 1, 1)
            XCTAssertTrue(source.contains("size: SavvyAIAvatar.headerSize"))
            XCTAssertFalse(source.contains("SavvyMiniCompanionEyes("), "Extra animated face in the AI sheet")
        }
        XCTAssertTrue(home.contains("SavvyAIAvatar(size: circleWidth, mood: primaryAvatarMood)"))
        XCTAssertEqual(SavvyAIAvatar.headerSize, 36)
    }

    // MARK: - Build 244: Bible-Strong × brand-g4d Savvy Logo Companion Avatar

    func testBuild244SavvyLogoAvatarAllExpressionsMoodsAndDockReplacesMagnifyingGlass() throws {
        // 1. All 9 Bible-Strong expressions exist with accurate blink policies
        let expectedFaces: [SavvyAvatarFace] = [
            .neutral, .happy, .surprised, .sad, .sleepy, .squinted, .calm, .inspecting, .confused
        ]
        XCTAssertEqual(SavvyAvatarFace.allCases, expectedFaces)
        XCTAssertFalse(SavvyAvatarFace.happy.supportsBlinking)
        XCTAssertFalse(SavvyAvatarFace.sleepy.supportsBlinking)
        XCTAssertFalse(SavvyAvatarFace.squinted.supportsBlinking)
        XCTAssertTrue(SavvyAvatarFace.neutral.supportsBlinking)
        XCTAssertTrue(SavvyAvatarFace.calm.supportsBlinking)
        XCTAssertTrue(SavvyAvatarFace.inspecting.supportsBlinking)
        XCTAssertTrue(SavvyAvatarFace.confused.supportsBlinking)

        // 2. SavvyLogoAvatarBodyShape is a Pure Circle (1:1 aspect, all 4 cardinal edges solid,
        //    all 4 square corners strictly outside the circle — zero notches or uneven corners)
        let shape = SavvyLogoAvatarBodyShape()
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertFalse(path.isEmpty)
        let bounds = path.boundingRect
        let aspect = bounds.width / bounds.height
        XCTAssertEqual(aspect, 1.0, accuracy: 0.02, "Circular Savvy avatar must stay balanced 1:1")
        // Center face & all 4 cardinal points must be inside the pure circle
        XCTAssertTrue(path.contains(CGPoint(x: 50, y: 50)), "Center eye zone must be solid inside circle")
        XCTAssertTrue(path.contains(CGPoint(x: 6, y: 50)), "Left cardinal edge must be inside circle")
        XCTAssertTrue(path.contains(CGPoint(x: 94, y: 50)), "Right cardinal edge must be inside circle")
        XCTAssertTrue(path.contains(CGPoint(x: 50, y: 6)), "Top cardinal edge must be inside circle")
        XCTAssertTrue(path.contains(CGPoint(x: 50, y: 94)), "Bottom cardinal edge must be inside circle")
        // All 4 outer square corners (distance 56.6 > radius 50) must be outside the pure circle
        XCTAssertFalse(path.contains(CGPoint(x: 10, y: 10)), "Top-Left corner must be outside pure circle")
        XCTAssertFalse(path.contains(CGPoint(x: 90, y: 10)), "Top-Right corner must be outside pure circle")
        XCTAssertFalse(path.contains(CGPoint(x: 10, y: 90)), "Bottom-Left corner must be outside pure circle")
        XCTAssertFalse(path.contains(CGPoint(x: 90, y: 90)), "Bottom-Right corner must be outside pure circle")

        // 3. All animated SavvyCompanionMood states obey Build 245 calm/unhurried pacing invariants
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.idleBreathPeriod, 5.5)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.idleSwayPeriod, 8.0)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.idleBlinkPeriod, 4.5)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.searchingRadarPeriod, 2.4)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.thinkingWavePeriod, 1.6)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.happyHopDuration, 1.2)
        XCTAssertGreaterThanOrEqual(SavvyAvatarAnimationEngine.confusedShakeDuration, 1.0)

        // Sample idle across a full 20s window at 50ms resolution: calm max tilt <= 3.5°, subtle breath ±1.5%,
        // tiny float <= 0.02, and ZERO abrupt gaze snaps between adjacent 50ms frames!
        var previousIdleGazeX: CGFloat? = nil
        for step in 0...400 {
            let t = Double(step) * 0.05
            let frame = SavvyAvatarAnimationEngine.evaluate(mood: .idle, elapsed: t)
            XCTAssertEqual(frame.face, .neutral)
            XCTAssertLessThanOrEqual(abs(frame.rotationZDegrees), 3.55, "Idle tilt must stay calm (<= ±3.5°)")
            XCTAssertGreaterThanOrEqual(frame.scaleX, 0.985, "Idle breath must stay subtle (±1.2%)")
            XCTAssertLessThanOrEqual(frame.scaleX, 1.015, "Idle breath must stay subtle (±1.2%)")
            XCTAssertLessThanOrEqual(abs(frame.offsetYFraction), 0.02, "Idle float must stay gentle (<= 0.45pt at 26pt)")
            if let prev = previousIdleGazeX {
                XCTAssertLessThan(abs(frame.gazeX - prev), 0.06, "Idle gaze must glide smoothly with zero abrupt snaps")
            }
            previousIdleGazeX = frame.gazeX
        }

        let listeningFrame = SavvyAvatarAnimationEngine.evaluate(mood: .listening, elapsed: 0.8)
        XCTAssertEqual(listeningFrame.face, .calm)
        XCTAssertGreaterThan(listeningFrame.projectedGazeX, 0.25)
        XCTAssertGreaterThan(listeningFrame.offsetXFraction, 0)

        let searchingFrame = SavvyAvatarAnimationEngine.evaluate(mood: .searching, elapsed: 0.65)
        XCTAssertEqual(searchingFrame.face, .inspecting)
        XCTAssertNotNil(searchingFrame.radarPhase, "Searching mood must emit Bible-Strong expanding radar ring phase")

        let typingFrame = SavvyAvatarAnimationEngine.evaluate(mood: .typing, elapsed: 1.0, typingPulse: 3, typingPulseAge: 0.14)
        XCTAssertEqual(typingFrame.face, .neutral)
        XCTAssertGreaterThan(typingFrame.scaleX, 1.015, "Recent keystroke triggers soft micro cushion")
        XCTAssertGreaterThan(typingFrame.rightEyeScaleX, typingFrame.leftEyeScaleX, "3D spherical projection foreshortens far eye")

        let thinkingStart = SavvyAvatarAnimationEngine.evaluate(mood: .thinking, elapsed: 0.0)
        let thinkingSettled = SavvyAvatarAnimationEngine.evaluate(mood: .thinking, elapsed: 0.65)
        XCTAssertEqual(thinkingStart.dotsMorph, 0.0, accuracy: 0.001)
        XCTAssertEqual(thinkingSettled.dotsMorph, 1.0, accuracy: 0.001, "Thinking mood must morph smoothly into 3 pulsing dots")

        let happyHop = SavvyAvatarAnimationEngine.evaluate(mood: .happy, elapsed: 0.61)
        XCTAssertEqual(happyHop.face, .happy)
        XCTAssertEqual(happyHop.blinkAmount, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(happyHop.scaleY, 1.05, "Done_A hop stretches vertically")
        XCTAssertLessThan(happyHop.offsetYFraction, -0.05, "Done_A hop lifts avatar upward")
        let happyRest = SavvyAvatarAnimationEngine.evaluate(mood: .happy, elapsed: 2.0)
        XCTAssertEqual(happyRest.offsetYFraction, 0, accuracy: 0.001, "Done_A settles calmly after single ~1.3s hop")

        let celebrateHop = SavvyAvatarAnimationEngine.evaluate(mood: .celebrate, elapsed: 0.52)
        XCTAssertEqual(celebrateHop.face, .happy)
        XCTAssertGreaterThan(celebrateHop.scaleY, 1.04)

        let confusedShake = SavvyAvatarAnimationEngine.evaluate(mood: .confused, elapsed: 0.16)
        XCTAssertEqual(confusedShake.face, .confused)
        XCTAssertGreaterThan(abs(confusedShake.offsetXFraction), 0.03, "Blocked_B applies gentle horizontal shake")
        XCTAssertGreaterThan(abs(confusedShake.rotationZDegrees), 2.0)

        let failedShake = SavvyAvatarAnimationEngine.evaluate(mood: .failed, elapsed: 0.16)
        XCTAssertEqual(failedShake.face, .sad)
        XCTAssertGreaterThan(abs(failedShake.offsetXFraction), 0.03)

        let sleepingFrame = SavvyAvatarAnimationEngine.evaluate(mood: .sleeping, elapsed: 1.6)
        XCTAssertEqual(sleepingFrame.face, .sleepy)
        XCTAssertEqual(sleepingFrame.blinkAmount, 0, accuracy: 0.0001)

        // 4. All 4 interactive tap impulses work cleanly with silky 0.72s–0.85s pacing
        let spinFrame = SavvyAvatarAnimationEngine.evaluate(mood: .idle, elapsed: 1.0, impulse: .spin, impulseElapsed: 0.425)
        XCTAssertGreaterThan(spinFrame.rotationZDegrees, 150)
        XCTAssertEqual(spinFrame.face, .happy)

        let surprisedImpulse = SavvyAvatarAnimationEngine.evaluate(mood: .idle, elapsed: 1.0, impulse: .surprised, impulseElapsed: 0.39)
        XCTAssertEqual(surprisedImpulse.face, .surprised)
        XCTAssertGreaterThan(surprisedImpulse.scaleY, 1.06)

        let nodImpulse = SavvyAvatarAnimationEngine.evaluate(mood: .idle, elapsed: 1.0, impulse: .nod, impulseElapsed: 0.12)
        XCTAssertGreaterThan(abs(nodImpulse.rotationXDegrees), 8)

        let bounceImpulse = SavvyAvatarAnimationEngine.evaluate(mood: .idle, elapsed: 1.0, impulse: .bounce, impulseElapsed: 0.38)
        XCTAssertEqual(bounceImpulse.face, .happy)
        XCTAssertLessThan(bounceImpulse.offsetYFraction, -0.08)

        // 5. Reduce Motion keeps static zero-motion transforms while preserving faces
        let reducedHappy = SavvyAvatarAnimationEngine.evaluate(mood: .happy, elapsed: 0.34, reduceMotion: true)
        XCTAssertEqual(reducedHappy.face, .happy)
        XCTAssertEqual(reducedHappy.rotationZDegrees, 0, accuracy: 0.0001)
        XCTAssertEqual(reducedHappy.offsetYFraction, 0, accuracy: 0.0001)
        XCTAssertEqual(reducedHappy.scaleY, 1.0, accuracy: 0.0001)

        // 6. The dock opens the assistant with a single interactive target.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(mapRootSource.contains("primaryIcon: \"magnifyingglass\""), "Bottom dock Search+AI button must NOT render magnifyingglass")
        XCTAssertTrue(mapRootSource.contains("primaryAvatarMood: dockAvatarMood"))
        XCTAssertTrue(mapRootSource.contains("primaryID: \"live.ai.open\""))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.headerAvatar"))
        XCTAssertTrue(mapRootSource.contains("interactive: true"))

        let moseySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(moseySource.contains("if let primaryAvatarMood"))
        XCTAssertTrue(moseySource.contains("SavvyLogoAvatarBodyShape"))
        XCTAssertTrue(moseySource.contains("TimelineView(.animation(paused: isPaused))"))
        // Regression guard: non-interactive SavvyMiniCompanionEyes must NEVER attach .onTapGesture
        // (would swallow taps inside parent dock Button `live.ai.open`), and must disable hit testing.
        let companionRange = try XCTUnwrap(moseySource.range(of: "struct SavvyMiniCompanionEyes: View"))
        let companionEnd = moseySource.range(of: "struct LiveAmpersandStatusClock: View")?.lowerBound ?? moseySource.endIndex
        let companionSlice = String(moseySource[companionRange.lowerBound..<companionEnd])
        XCTAssertFalse(companionSlice.contains(".onTapGesture"), "SavvyMiniCompanionEyes must not attach unconditional .onTapGesture that swallows parent dock Button taps")
        XCTAssertTrue(companionSlice.contains("if interactive {"))
        XCTAssertTrue(companionSlice.contains(".allowsHitTesting(false)"))

        // Build 246 regression guard: bottom dock avatar IS the full 52pt circular button directly —
        // zero outer glass/circle wrapper (no circle-inside-a-circle), zero clipping of radar rings,
        // and outer modifiers key ONLY on constant `hasStandaloneAvatar` (never `isPrimary`) so
        // SwiftUI never remounts Segment 1 / TextField / @FocusState across expand/collapse.
        let dockRange = try XCTUnwrap(moseySource.range(of: "struct LiveExpandableBottomDock"))
        let dockSlice = String(moseySource[dockRange.lowerBound...])
        XCTAssertTrue(dockSlice.contains("let hasStandaloneAvatar = (primaryAvatarMood != nil)"))
        XCTAssertFalse(dockSlice.contains("isStandaloneAvatarButton"), "Outer modifiers must never toggle on isPrimary")
        XCTAssertTrue(dockSlice.contains("size: circleWidth"))
        XCTAssertFalse(dockSlice.contains("size: 26"), "Dock button must render avatar at full circleWidth, not 26pt inside an outer circle")
        XCTAssertTrue(dockSlice.contains("MoseyLiquidGlassSurface(shape: Capsule(), enabled: !hasStandaloneAvatar)"))
        XCTAssertTrue(dockSlice.contains("ConditionalCapsuleClip(enabled: !hasStandaloneAvatar)"))
        XCTAssertTrue(dockSlice.contains("DockMorphID(id: \"dock.primary\", namespace: dockMorphNS, enabled: !hasStandaloneAvatar)"))
        XCTAssertFalse(dockSlice.contains("MoseyLiquidGlassSurface(shape: Capsule(), enabled: hasStandaloneAvatar)"), "Expanded pill background must not attach .glassEffect inside opacity(0) layer")
        XCTAssertTrue(dockSlice.contains(".frame(width: primaryWidth, height: 52)"))
        XCTAssertTrue(dockSlice.contains(".opacity(isPrimary ? 1 : 0)"))

        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("if aiState.isFailed { return .confused }"))
        XCTAssertTrue(librarySource.contains("return .searching"))
        XCTAssertTrue(librarySource.contains("return .listening"))
    }

    @MainActor
    func testCaptureBuild245CircleCalmAvatarStatesVisualProof() async throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD245_SCREENSHOT"] == "1" else { return }
#if targetEnvironment(simulator)
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let suiteName = "live-planning-build245.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lang = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        let proofView = VStack(alignment: .leading, spacing: 22) {
            // Header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build 245 · Pure Circle Calm Savvy Companion")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Text("Pure Matte Circle × Unhurried ~2× Slower 120Hz Pacing · Bible Strong Expressions · Zero Magnifying Glass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }
                Spacer()
                Text("Calm 120Hz")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(hex: "111111"))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: "F2F2F5"), in: Capsule())
                    .overlay(Capsule().stroke(Color(hex: "E5E5EA"), lineWidth: 1))
            }

            // TOP: Real Bottom Liquid Glass Dock (NO magnifying glass!) + Chat Header Preview
            VStack(alignment: .leading, spacing: 10) {
                Text("1 · BOTTOM LIQUID GLASS DOCK (SAVVY AVATAR REPLACES MAGNIFYING GLASS) & INTERACTIVE CHAT HEADER")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(hex: "6E6E73"))

                HStack(spacing: 16) {
                    // Real LiveExpandableBottomDock preview inside an iPhone-width frame
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bottom Dock · Idle (26pt Avatar in Glass Pill)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: "6E6E73"))
                        LiveExpandableBottomDock(
                            mode: .constant(.collapsed),
                            collapsedTabIcon: "map.fill",
                            primaryIcon: "",
                            primaryAvatarMood: .idle,
                            primaryBadgeSymbol: nil,
                            primaryLabel: "搜尋與 Savvy AI",
                            primaryExpandedTitle: "搜尋與 Savvy AI",
                            primaryID: "live.ai.open",
                            primaryExpandedID: "live.searchAI.bar",
                            secondaryIcon: "slider.horizontal.3",
                            secondaryLabel: "地圖工具與篩選",
                            secondaryExpandedTitle: "地圖工具",
                            secondaryID: "live.map.dock.filter",
                            secondaryExpandedID: "live.map.dock.filter.expanded",
                            dockID: "live.map.dock",
                            collapsedTabs: {
                                HStack(spacing: 0) {
                                    ForEach(["收藏", "地圖", "旅程"], id: \.self) { label in
                                        Text(label)
                                            .font(.system(size: 13, weight: label == "地圖" ? .bold : .medium))
                                            .foregroundStyle(label == "地圖" ? Color.white : Color(hex: "111111"))
                                            .frame(maxWidth: .infinity, minHeight: 38)
                                            .background(label == "地圖" ? Color(hex: "111111") : Color.clear, in: Capsule())
                                    }
                                }
                                .padding(4)
                            }
                        )
                        .frame(width: 361)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))

                    // Interactive Chat Header Preview (40pt Avatar)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AI Trip Planner Header (40pt · Tap for Impulses)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: "6E6E73"))
                        HStack(spacing: 12) {
                            SavvyMiniCompanionEyes(size: 40, mood: .happy, interactive: true, frozenPhase: 0.34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Savvy AI")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color(hex: "111111"))
                                Text("行程規劃討論 · 台北 · 4 則")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color(hex: "6E6E73"))
                            }
                            Spacer()
                            Text("新對話")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(hex: "111111"))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(hex: "F2F2F5"), in: Capsule())
                                .overlay(Capsule().stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                }
            }

            // MIDDLE: All 9 Bible-Strong Expressions on the brand-g4d Savvy-Logo body
            VStack(alignment: .leading, spacing: 10) {
                Text("2 · ALL 9 BIBLE-STRONG EXPRESSIONS ON THE PURE MATTE CIRCLE BODY")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(hex: "6E6E73"))

                let faces: [(SavvyAvatarFace, String, String)] = [
                    (.neutral, "neutral", "Capsules + blinks"),
                    (.happy, "happy", "Upward crescents"),
                    (.surprised, "surprised", "Tall wide capsules"),
                    (.sad, "sad", "Inward drooping"),
                    (.sleepy, "sleepy", "Closed-lid curves"),
                    (.squinted, "squinted", "Horizontal dashes"),
                    (.calm, "calm", "Wide circular dots"),
                    (.inspecting, "inspecting", "Focused tight dots"),
                    (.confused, "confused", "Asymmetrical tilt")
                ]

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(faces, id: \.0.rawValue) { face, title, subtitle in
                        HStack(spacing: 14) {
                            SavvyMiniCompanionEyes(
                                size: 56,
                                mood: .idle,
                                faceOverride: face,
                                frozenPhase: 0.0
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title)
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(hex: "111111"))
                                Text(subtitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color(hex: "6E6E73"))
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                    }
                }
            }

            // BOTTOM: Key Animated States
            VStack(alignment: .leading, spacing: 10) {
                Text("3 · KEY PROCEDURAL ANIMATED STATES (RADAR · 3-DOT MORPH · DONE_A HOP · BLOCKED_B SHAKE)")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(hex: "6E6E73"))

                HStack(spacing: 12) {
                    animatedStateCard(
                        title: "searching",
                        subtitle: "calm 2.6s radar rings",
                        mood: .searching,
                        frozenPhase: 0.56
                    )
                    animatedStateCard(
                        title: "thinking",
                        subtitle: "calm 1.75s 3-dot wave",
                        mood: .thinking,
                        frozenPhase: 0.85
                    )
                    animatedStateCard(
                        title: "happy / celebrate",
                        subtitle: "gentle 1.3s Done_A hop",
                        mood: .happy,
                        frozenPhase: 0.61
                    )
                    animatedStateCard(
                        title: "confused / failed",
                        subtitle: "gentle 1.1s Blocked_B",
                        mood: .confused,
                        frozenPhase: 0.16
                    )
                }
            }
        }
        .padding(28)
        .frame(width: 960, height: 840, alignment: .topLeading)
        .background(Color(hex: "FFFFFF"))
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .environment(\.appLanguageSettings, lang)

        let size = CGSize(width: 960, height: 840)
        let host = UIHostingController(rootView: proofView)
        host.overrideUserInterfaceStyle = .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .white
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 250_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        let dest = outDir.appendingPathComponent("57-build245-circle-calm-avatar-states.png")
        try png.write(to: dest, options: .atomic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
#endif
    }

    @MainActor
    func testCaptureBuild246AvatarIsDockButtonVisualProof() async throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD246_SCREENSHOT"] == "1" else { return }
#if targetEnvironment(simulator)
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let suiteName = "live-planning-build246.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lang = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        @ViewBuilder
        func dockPreview(mood: SavvyCompanionMood, label: String, subtitle: String) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(label)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Spacer()
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }

                ZStack {
                    // Subtle live-map grid backdrop so zero-outer-circle legibility is immediately verifiable
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "ECEFEA"), Color(hex: "F4F5F2"), Color(hex: "E8EDE9")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: 34))
                                path.addLine(to: CGPoint(x: 410, y: 58))
                                path.move(to: CGPoint(x: 95, y: 0))
                                path.addLine(to: CGPoint(x: 130, y: 92))
                                path.move(to: CGPoint(x: 270, y: 0))
                                path.addLine(to: CGPoint(x: 245, y: 92))
                            }
                            .stroke(Color.white.opacity(0.85), lineWidth: 5)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                        )

                    LiveExpandableBottomDock(
                        mode: .constant(.collapsed),
                        collapsedTabIcon: "map.fill",
                        primaryIcon: "",
                        primaryAvatarMood: mood,
                        primaryBadgeSymbol: nil,
                        primaryLabel: "Savvy 行程規劃夥伴",
                        primaryExpandedTitle: "搜尋與行程規劃",
                        primaryID: "live.ai.open",
                        primaryExpandedID: "live.searchAI.bar",
                        secondaryIcon: "slider.horizontal.3",
                        secondaryLabel: "地圖工具與篩選",
                        secondaryExpandedTitle: "地圖工具",
                        secondaryID: "live.map.dock.filter",
                        secondaryExpandedID: "live.map.dock.filter.expanded",
                        dockID: "live.map.dock",
                        collapsedTabs: {
                            HStack(spacing: 0) {
                                ForEach(["收藏", "地圖", "旅程"], id: \.self) { tab in
                                    Text(tab)
                                        .font(.system(size: 13, weight: tab == "地圖" ? .bold : .medium))
                                        .foregroundStyle(tab == "地圖" ? Color.white : Color(hex: "111111"))
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .background(tab == "地圖" ? Color(hex: "111111") : Color.clear, in: Capsule())
                                }
                            }
                            .padding(4)
                        }
                    )
                    .frame(width: 361)
                }
                .frame(height: 92)
            }
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
        }

        let proofView = VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build 246 · Avatar IS the Dock Button")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Text("Zero Outer Circle Wrapper · 52pt Flush Alignment with Tab Pill & Filter · Pure Circle + Calm 120Hz Pacing")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }
                Spacer()
                Text("No Double Circle")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: "1E1D1B"), in: Capsule())
            }

            // Live Dock Comparison across 4 states directly over light map canvas
            VStack(alignment: .leading, spacing: 10) {
                Text("1 · LIVE BOTTOM DOCK BAR OVER MAP CANVAS (52pt MATTE CIRCLE AVATAR — ZERO OUTER GLASS RING)")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(hex: "6E6E73"))

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    dockPreview(mood: .idle, label: "Idle · Default Map Dock", subtitle: "52pt · neutral")
                    dockPreview(mood: .happy, label: "Happy · Place Saved Pulse", subtitle: "52pt · Done_A")
                    dockPreview(mood: .searching, label: "Searching · Unclipped Radar", subtitle: "52pt · 2.6s rings")
                    dockPreview(mood: .thinking, label: "Thinking · Map-Legible Dots", subtitle: "52pt · 3-dot wave")
                }
            }

            // Expanded Search Pill + Chat Header
            VStack(alignment: .leading, spacing: 10) {
                Text("2 · EXPANDED SEARCH BAR & AI TRIP PLANNER HEADER (CLEAN TRANSITION, ZERO REDUNDANT RING)")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(hex: "6E6E73"))

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Expanded Dock Primary Pill (Search + AI)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: "6E6E73"))
                        LiveExpandableBottomDock(
                            mode: .constant(.primary),
                            collapsedTabIcon: "map.fill",
                            primaryIcon: "",
                            primaryAvatarMood: .listening,
                            primaryBadgeSymbol: nil,
                            primaryLabel: "Savvy 行程規劃夥伴",
                            primaryExpandedTitle: "搜尋與行程規劃",
                            primaryID: "live.ai.open",
                            primaryExpandedID: "live.searchAI.bar",
                            secondaryIcon: "slider.horizontal.3",
                            secondaryLabel: "地圖工具與篩選",
                            secondaryExpandedTitle: "地圖工具",
                            secondaryID: "live.map.dock.filter",
                            secondaryExpandedID: "live.map.dock.filter.expanded",
                            dockID: "live.map.dock",
                            hidesSecondaryWhenPrimaryExpanded: true,
                            usesLightPrimaryExpandedSurface: true,
                            collapsedTabs: { EmptyView() },
                            primaryExpandedContent: { _ in
                                LiveUnifiedBottomSearchBar(
                                    query: .constant("台北安靜咖啡廳"),
                                    aiState: .idle,
                                    onClear: {},
                                    onAskSavvy: {},
                                    onStopAI: {}
                                )
                            }
                        )
                        .frame(width: 361)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("AI Trip Planner Header (40pt Interactive Circle)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: "6E6E73"))
                        HStack(spacing: 12) {
                            SavvyMiniCompanionEyes(size: 40, mood: .happy, interactive: true, frozenPhase: 0.61)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Savvy AI")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color(hex: "111111"))
                                Text("行程規劃討論 · 台北 · 4 則")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color(hex: "6E6E73"))
                            }
                            Spacer()
                            Text("新對話")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(hex: "111111"))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(hex: "F2F2F5"), in: Capsule())
                                .overlay(Capsule().stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
                }
            }
        }
        .padding(28)
        .frame(width: 960, height: 610, alignment: .topLeading)
        .background(Color(hex: "FFFFFF"))
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .environment(\.appLanguageSettings, lang)

        let size = CGSize(width: 960, height: 610)
        let host = UIHostingController(rootView: proofView)
        host.overrideUserInterfaceStyle = .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .white
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 550_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        let dest = outDir.appendingPathComponent("58-build246-avatar-is-dock-button.png")
        try png.write(to: dest, options: .atomic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
#endif
    }

    // MARK: - Build 247: Unified Non-Split Search+AI Sheet + Direct 2-Turn History + Zero Raw `**` Markdown

    func testBuild247UnifiedSheetRouterMarkdownRendererAndPlaceholderContract() throws {
        // 1. Markdown renderer converts CJK-adjacent **bold**, ### headings, and * bullets cleanly with ZERO raw `**`/`###`
        let cjkSample = """
        ### 台北晚餐推薦
        * **讚鐵板燒**：士林人氣鐵板燒，**地址**：台北市士林區承德路四段 192-1 號 B1
        - 推薦點**菲力牛排**（五分熟）
        """
        let renderedCJK = LiveAssistantMarkdownRenderer.attributedText(from: cjkSample)
        let renderedString = String(renderedCJK.characters)
        XCTAssertFalse(renderedString.contains("**"), "Rendered assistant reply must contain ZERO raw ** asterisks")
        XCTAssertFalse(renderedString.contains("###"), "Rendered assistant reply must contain ZERO raw ### heading tokens")
        XCTAssertTrue(renderedString.contains("台北晚餐推薦"))
        XCTAssertTrue(renderedString.contains("• 讚鐵板燒：士林人氣鐵板燒，地址：台北市士林區承德路四段 192-1 號 B1"))
        XCTAssertTrue(renderedString.contains("• 推薦點菲力牛排（五分熟）"))

        // Verify bold runs genuinely carry .stronglyEmphasized presentation intent
        let boldRunTexts: [String] = renderedCJK.runs.compactMap { run in
            guard run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true else { return nil }
            return String(renderedCJK[run.range].characters)
        }
        XCTAssertTrue(boldRunTexts.contains("台北晚餐推薦"), "Heading text should render bold")
        XCTAssertTrue(boldRunTexts.contains("讚鐵板燒"), "CJK bold span adjacent to full-width colon must render bold")
        XCTAssertTrue(boldRunTexts.contains("地址"), "Second CJK bold span must render bold")
        XCTAssertTrue(boldRunTexts.contains("菲力牛排"), "Mid-sentence CJK bold span must render bold")

        // Defensive fallback strips unbalanced stray `**`
        let unbalanced = LiveAssistantMarkdownRenderer.attributedText(from: "**未閉合的推薦文字")
        XCTAssertEqual(String(unbalanced.characters), "未閉合的推薦文字")
        XCTAssertFalse(String(unbalanced.characters).contains("*"))

        // 2. Unified sheet router opens directly into active conversation whenever turns exist or AI is thinking
        XCTAssertFalse(LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat(existingTurnCount: 0, isThinking: false))
        XCTAssertTrue(LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat(existingTurnCount: 2, isThinking: false))
        XCTAssertTrue(LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat(existingTurnCount: 0, isThinking: true))

        // 3. Source contracts: single-layer unified sheet (no split detached dock), readable prompt, markdown rendering
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        // Build 248: Bottom dock stays mounted/unhidden while unified AI opens as a native full-screen .sheet (ZERO flash!)
        XCTAssertFalse(mapRootSource.contains("if destination != .passport && bottomDockMode != .primary"), "Bottom dock must remain untouched when opening native full-screen AI sheet")
        XCTAssertTrue(mapRootSource.contains(".sheet(isPresented: $isUnifiedAISheetPresented, onDismiss: finishUnifiedAISheetDismissal)"))
        XCTAssertTrue(mapRootSource.contains(".presentationDetents([.large])"))
        XCTAssertTrue(mapRootSource.contains(".presentationDragIndicator(.visible)"))
        XCTAssertTrue(mapRootSource.contains(".presentationCornerRadius(32)"))
        XCTAssertTrue(mapRootSource.contains(".presentationBackground(EditsPalette.canvas)"))
        XCTAssertTrue(mapRootSource.contains("LiveUnifiedFullScreenAISheetContainer"))
        XCTAssertTrue(mapRootSource.contains("onPrimaryTap:"))
        XCTAssertTrue(mapRootSource.contains("LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat"))
        XCTAssertTrue(mapRootSource.contains("composerQuery: $unifiedSearchQuery"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.switchToSearch"))
        XCTAssertTrue(mapRootSource.contains("LiveAssistantMarkdownRenderer.attributedText(from: turn.text)"))

        // Build 248: Far-right AI Avatar order `[ Tabs ]  [ Filter ]  [ 52pt Matte AI Avatar ]` in LiveExpandableBottomDock
        let moseySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/SavvyMoseyHomeView.swift"),
            encoding: .utf8
        )
        let dockStart = try XCTUnwrap(moseySource.range(of: "if hasStandaloneAvatar {"))
        let dockElse = try XCTUnwrap(moseySource.range(of: "} else {", range: dockStart.upperBound..<moseySource.endIndex))
        let standaloneDockBranch = String(moseySource[dockStart.lowerBound..<dockElse.lowerBound])
        let secondaryPos = try XCTUnwrap(standaloneDockBranch.range(of: "dockSecondarySegment(")?.lowerBound)
        let primaryPos = try XCTUnwrap(standaloneDockBranch.range(of: "dockPrimarySegment(")?.lowerBound)
        XCTAssertLessThan(secondaryPos, primaryPos, "In Build 248 bottom dock, Filter (secondary) must precede far-right AI Avatar (primary)")

        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("Color(hex: \"6E6D6A\")"), "Composer placeholder must use explicit high-contrast #6E6D6A prompt")
        XCTAssertTrue(librarySource.contains(".tint(EditsPalette.ink)"))
        XCTAssertTrue(librarySource.contains("Color(hex: \"E6E5E2\")"), "Unified sheet must separate content and embedded composer with crisp 1px #E6E5E2 hairline")
        XCTAssertTrue(librarySource.contains("live.searchAI.close"))
        XCTAssertTrue(librarySource.contains("LiveAssistantMarkdownRenderer.attributedText(from: answer)"))

        // All 4 tabs (saved, map, friends, trips) unify filter/tools icon to `slider.horizontal.3`
        let dockConfigStart = try XCTUnwrap(mapRootSource.range(of: "private var activeDockConfiguration: DockConfiguration"))
        let dockConfigEnd = try XCTUnwrap(mapRootSource.range(of: "private var dockAvatarMood: SavvyCompanionMood", range: dockConfigStart.upperBound..<mapRootSource.endIndex))
        let dockConfigSlice = String(mapRootSource[dockConfigStart.lowerBound..<dockConfigEnd.lowerBound])
        XCTAssertFalse(dockConfigSlice.contains("line.3.horizontal"), "All 4 dock tabs must use unified slider.horizontal.3 instead of line.3.horizontal")
        let sliderMatches = dockConfigSlice.components(separatedBy: "secondaryIcon: \"slider.horizontal.3\"").count - 1
        XCTAssertEqual(sliderMatches, 4, "Saved, Map, Friends, and Trips dock configurations must all set secondaryIcon to slider.horizontal.3")
        XCTAssertFalse(librarySource.contains("line.3.horizontal.decrease.circle.fill"), "Saved active filter summary bar must use unified slider.horizontal.3")
        let searchContentSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Drawer/SaveMapSearchContent.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(searchContentSource.contains("line.3.horizontal.decrease"), "Map search Filters button must use unified slider.horizontal.3")
        XCTAssertTrue(searchContentSource.contains("systemImage: \"slider.horizontal.3\""))

        // Verify LiveUnifiedSearchAIUpwardSheet has zero competing simultaneousGesture on body so resumeChat never drops taps
        let upwardStart = try XCTUnwrap(librarySource.range(of: "struct LiveUnifiedSearchAIUpwardSheet: View"))
        let upwardEnd = librarySource.range(of: "private var emptyPromptsContent: some View")?.lowerBound ?? librarySource.endIndex
        let upwardSlice = String(librarySource[upwardStart.lowerBound..<upwardEnd])
        XCTAssertFalse(upwardSlice.contains(".simultaneousGesture("), "Upward sheet body must not attach competing simultaneousGesture over buttons")
        XCTAssertTrue(upwardSlice.contains(".contentShape(Capsule())"))
    }

    @MainActor
    func testCaptureBuild247UnifiedSheetAndMarkdownVisualProof() async throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD247_SCREENSHOT"] == "1" else { return }
#if targetEnvironment(simulator)
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let suiteName = "live-planning-build247.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lang = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        let samplePlaces: [Place] = [
            Place(
                id: UUID(uuidString: "00000000-0000-4000-8247-000000000001")!,
                name: "讚鐵板燒",
                address: "台北市士林區承德路四段 192-1 號 B1",
                latitude: 25.0871,
                longitude: 121.5229,
                googlePlaceId: nil,
                category: .food,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                createdAt: Date(timeIntervalSince1970: 1_765_000_000)
            ),
            Place(
                id: UUID(uuidString: "00000000-0000-4000-8247-000000000002")!,
                name: "Simple Kaffa 興波咖啡",
                address: "台北市中正區忠孝東路二段 27 號",
                latitude: 25.0439,
                longitude: 121.5296,
                googlePlaceId: nil,
                category: .cafe,
                status: .visited,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                createdAt: Date(timeIntervalSince1970: 1_764_900_000)
            )
        ]

        let sampleTurns: [LiveUnifiedSearchChatTurn] = [
            LiveUnifiedSearchChatTurn(
                role: .user,
                text: "幫我從收藏挑今晚士林附近吃什麼，順便安排飯後咖啡"
            ),
            LiveUnifiedSearchChatTurn(
                role: .assistant,
                text: """
                ### 今晚台北順路推薦
                * **讚鐵板燒**：士林人氣必吃，**地址**：台北市士林區承德路四段 192-1 號 B1，建議提前預約吧台位。
                * **Simple Kaffa 興波咖啡**：飯後搭捷運到善導寺站步行 3 分鐘，適合來杯**冠軍手沖**收尾。
                """,
                matchedPlaceIDs: [samplePlaces[0].id, samplePlaces[1].id]
            )
        ]

        let proofView = VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build 247 · Unified Sheet, Direct 2-Turn Chat & Clean Markdown")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Text("Single Cohesive Card (Zero Split Gap) · Readable #6E6D6A Placeholder · Real Bold with Zero `**` Asterisks")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }
                Spacer()
                Text("Unified Edits Sheet")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: "1E1D1B"), in: Capsule())
            }

            HStack(alignment: .top, spacing: 22) {
                // LEFT: Unified single-layer Search + Embedded Composer
                VStack(alignment: .leading, spacing: 10) {
                    Text("A · UNIFIED SEARCH + EMBEDDED COMPOSER (ZERO SPLIT GAP)")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color(hex: "E9ECE8"))
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                            )

                        LiveUnifiedSearchAIUpwardSheet(
                            query: "",
                            places: samplePlaces,
                            aiState: .idle,
                            prefersTripPrompts: false,
                            resumableChatTurnCount: 2,
                            onResumeChat: {},
                            onSelectPrompt: { _ in },
                            onAskSavvy: { _ in },
                            onStopAI: {},
                            onResetToSearch: {},
                            onOpenPlace: { _ in },
                            onOpenCityPlanner: { _ in },
                            onCaptureURL: { _ in },
                            onDismiss: {},
                            composerQuery: .constant(""),
                            onComposerClear: {},
                            onComposerAskSavvy: {}
                        )
                        .padding(14)
                    }
                    .frame(width: 416, height: 610)
                }

                // RIGHT: Direct 2-Turn AI Conversation + Styled Bold Markdown + Integrated Bottom Composer
                VStack(alignment: .leading, spacing: 10) {
                    Text("B · DIRECT 2-TURN CHAT · REAL BOLD (ZERO `**`) + INTEGRATED COMPOSER")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color(hex: "E9ECE8"))
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                            )

                        LiveUnifiedSearchAIConversationSheet(
                            turns: sampleTurns,
                            places: samplePlaces,
                            aiState: .idle,
                            activeCity: .taipei,
                            isKeyboardFocused: false,
                            onSendFollowUp: { _ in },
                            onStopAI: {},
                            onNewChat: {},
                            onSwitchToSearch: {},
                            onDismissKeyboard: nil,
                            onUpgradeToPro: nil,
                            onOpenPlace: { _ in },
                            onCaptureURL: { _ in },
                            onDismiss: {},
                            composerQuery: .constant(""),
                            onComposerClear: {},
                            onComposerAskSavvy: {}
                        )
                        .padding(14)
                    }
                    .frame(width: 416, height: 610)
                }
            }
        }
        .padding(28)
        .frame(width: 910, height: 740, alignment: .topLeading)
        .background(Color(hex: "FFFFFF"))
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .environment(\.appLanguageSettings, lang)

        let size = CGSize(width: 910, height: 740)
        let host = UIHostingController(rootView: proofView)
        host.overrideUserInterfaceStyle = .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .white
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 350_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        let dest = outDir.appendingPathComponent("59-build247-unified-sheet-and-markdown.png")
        try png.write(to: dest, options: .atomic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
#endif
    }

    @MainActor
    func testCaptureBuild248FarRightAvatarAndFullScreenSheetVisualProof() async throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD248_SCREENSHOT"] == "1" else { return }
#if targetEnvironment(simulator)
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let suiteName = "live-planning-build248.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lang = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        let samplePlaces: [Place] = [
            Place(
                id: UUID(uuidString: "00000000-0000-4000-8248-000000000001")!,
                name: "讚鐵板燒",
                address: "台北市士林區承德路四段 192-1 號 B1",
                latitude: 25.0871,
                longitude: 121.5229,
                googlePlaceId: nil,
                category: .food,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                createdAt: Date(timeIntervalSince1970: 1_765_000_000)
            ),
            Place(
                id: UUID(uuidString: "00000000-0000-4000-8248-000000000002")!,
                name: "Simple Kaffa 興波咖啡",
                address: "台北市中正區忠孝東路二段 27 號",
                latitude: 25.0439,
                longitude: 121.5296,
                googlePlaceId: nil,
                category: .cafe,
                status: .visited,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                createdAt: Date(timeIntervalSince1970: 1_764_900_000)
            )
        ]

        let sampleTurns: [LiveUnifiedSearchChatTurn] = [
            LiveUnifiedSearchChatTurn(
                role: .user,
                text: "幫我從收藏挑今晚士林附近吃什麼，順便安排飯後咖啡"
            ),
            LiveUnifiedSearchChatTurn(
                role: .assistant,
                text: """
                ### 今晚台北順路推薦
                * **讚鐵板燒**：士林人氣必吃，**地址**：台北市士林區承德路四段 192-1 號 B1，建議提前預約吧台位。
                * **Simple Kaffa 興波咖啡**：飯後搭捷運到善導寺站步行 3 分鐘，適合來杯**冠軍手沖**收尾。
                """,
                matchedPlaceIDs: [samplePlaces[0].id, samplePlaces[1].id]
            )
        ]

        @ViewBuilder
        func farRightDockCard(mode: LiveDockExpandMode, title: String, subtitle: String) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Spacer()
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "ECEFEA"), Color(hex: "F4F5F2"), Color(hex: "E8EDE9")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: 30))
                                path.addLine(to: CGPoint(x: 410, y: 56))
                                path.move(to: CGPoint(x: 110, y: 0))
                                path.addLine(to: CGPoint(x: 145, y: 88))
                                path.move(to: CGPoint(x: 280, y: 0))
                                path.addLine(to: CGPoint(x: 255, y: 88))
                            }
                            .stroke(Color.white.opacity(0.85), lineWidth: 5)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                        )

                    LiveExpandableBottomDock(
                        mode: .constant(mode),
                        collapsedTabIcon: "map.fill",
                        primaryIcon: "",
                        primaryAvatarMood: .idle,
                        primaryBadgeSymbol: nil,
                        primaryLabel: "Savvy 行程規劃夥伴",
                        primaryExpandedTitle: "搜尋與行程規劃",
                        primaryID: "live.ai.open",
                        primaryExpandedID: "live.searchAI.bar",
                        secondaryIcon: "slider.horizontal.3",
                        secondaryLabel: "地圖工具與篩選",
                        secondaryExpandedTitle: "地圖篩選 · 2",
                        secondaryHasIndicator: true,
                        secondaryID: "live.map.dock.filter",
                        secondaryExpandedID: "live.map.dock.filter.expanded",
                        dockID: "live.map.dock",
                        collapsedTabs: {
                            HStack(spacing: 0) {
                                ForEach(["收藏", "地圖", "旅程"], id: \.self) { tab in
                                    Text(tab)
                                        .font(.system(size: 13, weight: tab == "地圖" ? .bold : .medium))
                                        .foregroundStyle(tab == "地圖" ? Color.white : Color(hex: "111111"))
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .background(tab == "地圖" ? Color(hex: "111111") : Color.clear, in: Capsule())
                                }
                            }
                            .padding(4)
                        }
                    )
                    .frame(width: 361)
                }
                .frame(height: 88)
            }
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
        }

        let proofView = VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build 248 · Far-Right AI Avatar & Zero-Flash Full-Screen Sheet")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Text("[ 收藏 | 地圖 | 旅程 ]  [ 篩選 ]  [ (●‿●) AI Avatar ] · Native .sheet(.large) Zero-Flash Presentation")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "6E6E73"))
                }
                Spacer()
                Text("Zero-Flash .large")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: "1E1D1B"), in: Capsule())
            }

            HStack(alignment: .top, spacing: 22) {
                // LEFT: Panel A — Far-Right Avatar Dock (Collapsed + Filter Expanded)
                VStack(alignment: .leading, spacing: 14) {
                    Text("A · FAR-RIGHT AI AVATAR DOCK (FILTER MIDDLE, 52pt MATTE AVATAR RIGHT)")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    farRightDockCard(
                        mode: .collapsed,
                        title: "Collapsed Dock · Primary Thumb Zone",
                        subtitle: "[Tabs] [Filter] [Avatar]"
                    )

                    farRightDockCard(
                        mode: .secondary,
                        title: "Filter Expanded · Avatar Stays Anchored Right",
                        subtitle: "[Map] [Filter Pill] [Avatar]"
                    )

                    // Native Full-Screen Search View Preview
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Native .sheet(.large) · Fresh Search Mode")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Color(hex: "111111"))

                        VStack(spacing: 0) {
                            Capsule()
                                .fill(Color(hex: "C7C7CC"))
                                .frame(width: 36, height: 5)
                                .padding(.top, 8)
                            LiveUnifiedSearchAIUpwardSheet(
                                query: "",
                                places: samplePlaces,
                                aiState: .idle,
                                prefersTripPrompts: false,
                                resumableChatTurnCount: 2,
                                onResumeChat: {},
                                onSelectPrompt: { _ in },
                                onAskSavvy: { _ in },
                                onStopAI: {},
                                onResetToSearch: {},
                                onOpenPlace: { _ in },
                                onOpenCityPlanner: { _ in },
                                onCaptureURL: { _ in },
                                onDismiss: {},
                                composerQuery: .constant(""),
                                onComposerClear: {},
                                onComposerAskSavvy: {},
                                isFullScreenSheet: true
                            )
                        }
                        .frame(height: 360)
                        .background(EditsPalette.canvas)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                    }
                }
                .frame(width: 416)

                // RIGHT: Panel B — Full-Screen Native .large Savvy AI Conversation Sheet
                VStack(alignment: .leading, spacing: 10) {
                    Text("B · NATIVE FULL-SCREEN .large SAVVY AI SHEET (DIRECT 2-TURN + CLEAN BOLD)")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    VStack(spacing: 0) {
                        Capsule()
                            .fill(Color(hex: "C7C7CC"))
                            .frame(width: 36, height: 5)
                            .padding(.top, 8)
                        LiveUnifiedFullScreenAISheetContainer(
                            query: .constant(""),
                            turns: sampleTurns,
                            places: samplePlaces,
                            aiState: .idle,
                            activeCity: .taipei,
                            prefersTripPrompts: false,
                            isChatExpanded: .constant(true),
                            onSendFollowUp: { _ in },
                            onStopAI: {},
                            onNewChat: {},
                            onClearQuery: {},
                            onUpgradeToPro: { _ in },
                            onOpenPlace: { _ in },
                            onOpenCityPlanner: { _ in },
                            onCaptureURL: { _ in },
                            onDismiss: {}
                        )
                    }
                    .frame(width: 416, height: 678)
                    .background(EditsPalette.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 8)
                }
            }
        }
        .padding(28)
        .frame(width: 910, height: 870, alignment: .topLeading)
        .background(Color(hex: "F8F8FA"))
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .environment(\.appLanguageSettings, lang)

        let size = CGSize(width: 910, height: 870)
        let host = UIHostingController(rootView: proofView)
        host.overrideUserInterfaceStyle = .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "F8F8FA"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 350_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(Color(hex: "F8F8FA")).setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        let dest = outDir.appendingPathComponent("60-build248-far-right-avatar-and-fullscreen-sheet.png")
        try png.write(to: dest, options: .atomic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
#endif
    }

    @MainActor
    func testBuild250PersistentAIChatHistoryUIRoundTripAndContract() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savvy-build250-ui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SavvyAIChatHistoryStore(directoryURL: tempDir)
        let savedPlaceID = UUID(uuidString: "00000000-0000-4000-8250-000000000001")!
        let secondPlaceID = UUID(uuidString: "00000000-0000-4000-8250-000000000002")!
        let savedPlace = Place(
            id: savedPlaceID,
            name: "讚鐵板燒",
            address: "台北市中山區長春路172號",
            latitude: 25.0544,
            longitude: 121.5318,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .threads,
            createdAt: Date(timeIntervalSince1970: 1_765_000_000)
        )
        let secondPlace = Place(
            id: secondPlaceID,
            name: "Fika Fika Cafe",
            address: "台北市中山區伊通街33號",
            latitude: 25.0512,
            longitude: 121.5349,
            googlePlaceId: nil,
            category: .cafe,
            status: .visited,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .instagram,
            createdAt: Date(timeIntervalSince1970: 1_765_000_100)
        )
        let places = [savedPlace, secondPlace]

        // 1. Verify 1:1 LiveUnifiedSearchChatTurn <-> SavvyAIChatTurnRecord round-trip
        let userTurn = LiveUnifiedSearchChatTurn(
            id: UUID(uuidString: "00000000-0000-4000-8250-100000000001")!,
            role: .user,
            text: "台北中山區 2 天順路行程"
        )
        let assistantTurn = LiveUnifiedSearchChatTurn(
            id: UUID(uuidString: "00000000-0000-4000-8250-100000000002")!,
            role: .assistant,
            text: "**Day 1 中山散步** 先到 **Fika Fika Cafe**，晚餐吃 **讚鐵板燒**。",
            matchedPlaceIDs: [savedPlaceID, secondPlaceID],
            groundingPlaces: [
                LiveAssistantGroundingPlace(
                    title: "讚鐵板燒",
                    uri: "https://maps.google.com/?cid=12345",
                    placeId: "ChIJ-taipei-zan"
                )
            ],
            taxiCard: LiveGroundedTaxiCard(
                place: savedPlace,
                localName: "讚鐵板燒",
                localAddress: "台北市中山區長春路172號"
            ),
            detectedURL: "https://www.threads.net/@foodie/post/abc123",
            isError: false,
            retryQuery: nil,
            isDailyAILimitReached: false,
            dailyAILimit: nil
        )
        let errorTurn = LiveUnifiedSearchChatTurn(
            id: UUID(uuidString: "00000000-0000-4000-8250-100000000003")!,
            role: .assistant,
            text: "今日免費額度已達上限",
            isError: true,
            retryQuery: "台北中山區 2 天順路行程",
            isDailyAILimitReached: true,
            dailyAILimit: 10
        )

        let thread1ID = UUID(uuidString: "00000000-0000-4000-8250-200000000001")!
        let t1 = Date(timeIntervalSince1970: 1_796_000_000)
        let record1 = LiveUnifiedSearchConversation.makeThreadRecord(
            id: thread1ID,
            existingCreatedAt: nil,
            turns: [userTurn, assistantTurn, errorTurn],
            city: .taipei,
            now: t1
        )
        XCTAssertEqual(record1.title, "台北中山區 2 天順路行程")
        XCTAssertEqual(record1.cityRawValue, "taipei")

        let afterFirstUpsert = store.upsertThread(record1, for: "account-A", now: t1)
        XCTAssertEqual(afterFirstUpsert.count, 1)

        // Restore with full saved places -> 1:1 parity on every single field
        let loadedForA = store.loadThreads(for: "account-A")
        let restoredThread1 = try XCTUnwrap(loadedForA.first)
        let restoredTurns = LiveUnifiedSearchConversation.restoreTurns(from: restoredThread1, places: places)
        XCTAssertEqual(restoredTurns, [userTurn, assistantTurn, errorTurn])
        XCTAssertEqual(LiveUnifiedSearchConversation.restoreCity(from: restoredThread1), .taipei)
        XCTAssertEqual(restoredTurns[1].taxiCard?.place.id, savedPlaceID)
        XCTAssertEqual(restoredTurns[1].groundingPlaces.first?.placeId, "ChIJ-taipei-zan")
        XCTAssertEqual(restoredTurns[2].isDailyAILimitReached, true)
        XCTAssertEqual(restoredTurns[2].dailyAILimit, 10)

        // Deleted-place safety: if taxiCard's Place was deleted, restore cleanly with taxiCard == nil
        let restoredWithoutDeletedPlace = LiveUnifiedSearchConversation.restoreTurns(
            from: restoredThread1,
            places: [secondPlace]
        )
        XCTAssertNil(restoredWithoutDeletedPlace[1].taxiCard)
        XCTAssertEqual(restoredWithoutDeletedPlace[1].matchedPlaceIDs, [savedPlaceID, secondPlaceID])

        // 2. Verify 「新對話」 preserves prior archived thread and creates a new thread cleanly
        let thread2ID = UUID(uuidString: "00000000-0000-4000-8250-200000000002")!
        let t2 = t1.addingTimeInterval(600)
        let shanghaiUser = LiveUnifiedSearchChatTurn(role: .user, text: "上海一日散步行程")
        let shanghaiReply = LiveUnifiedSearchChatTurn(role: .assistant, text: "**法租界** 午後咖啡散步推薦")
        let record2 = LiveUnifiedSearchConversation.makeThreadRecord(
            id: thread2ID,
            existingCreatedAt: nil,
            turns: [shanghaiUser, shanghaiReply],
            city: .shanghai,
            now: t2
        )
        let afterNewChat = store.upsertThread(record2, for: "account-A", now: t2)
        XCTAssertEqual(afterNewChat.map(\.id), [thread2ID, thread1ID], "Starting a new chat must preserve previous thread in history")

        // 3. Verify selecting thread 1 & deleting thread 2 + strict cross-account isolation
        let selected1 = try XCTUnwrap(afterNewChat.first(where: { $0.id == thread1ID }))
        XCTAssertEqual(LiveUnifiedSearchConversation.restoreCity(from: selected1), .taipei)
        XCTAssertEqual(LiveUnifiedSearchConversation.restoreTurns(from: selected1, places: places).count, 3)

        let afterDelete = store.deleteThread(id: thread2ID, for: "account-A")
        XCTAssertEqual(afterDelete.map(\.id), [thread1ID])
        XCTAssertTrue(store.loadThreads(for: "account-B").isEmpty, "Account B must never see Account A's chat history")

        // 4. Verify formatting helpers (markdown stripping + compact metadata)
        XCTAssertEqual(
            LiveUnifiedChatHistoryFormatting.assistantPreview(for: record1),
            "Day 1 中山散步 先到 Fika Fika Cafe，晚餐吃 讚鐵板燒。"
        )
        XCTAssertEqual(
            LiveUnifiedChatHistoryFormatting.compactMeta(
                for: record2,
                city: .shanghai,
                relativeTo: t2.addingTimeInterval(20),
                language: .traditionalChinese
            ),
            "上海 · 2 則 · 剛剛"
        )
        XCTAssertEqual(
            LiveUnifiedChatHistoryFormatting.compactMeta(
                for: record2,
                city: .shanghai,
                relativeTo: t2.addingTimeInterval(20),
                language: .english
            ),
            "Shanghai · 2 msgs · Just now"
        )

        // 5. Verify source wiring invariants across LivePlanningMapRoot & LivePlanningLibrary
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("@State private var savedChatThreads: [SavvyAIChatThreadRecord] = []"))
        XCTAssertTrue(mapRootSource.contains("@State private var activeUnifiedChatThreadID: UUID? = nil"))
        XCTAssertTrue(mapRootSource.contains("@State private var isShowingChatHistoryList = false"))
        XCTAssertTrue(mapRootSource.contains(".onChange(of: authService.currentUserId) { _, _ in handleChatHistoryAccountChange() }"))
        XCTAssertTrue(mapRootSource.contains("SavvyAIChatHistoryStore.shared.loadThreads("))
        XCTAssertTrue(mapRootSource.contains("SavvyAIChatHistoryStore.shared.upsertThread("))
        XCTAssertTrue(mapRootSource.contains("SavvyAIChatHistoryStore.shared.deleteThread("))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.history"))
        XCTAssertTrue(mapRootSource.contains("LiveUnifiedChatHistoryView("))

        // resetUnifiedAIConversation must NEVER delete threads from SavvyAIChatHistoryStore
        let resetStart = try XCTUnwrap(mapRootSource.range(of: "private func resetUnifiedAIConversation()"))
        let resetEnd = try XCTUnwrap(mapRootSource.range(of: "private func triggerUnifiedSavvyAI(", range: resetStart.upperBound..<mapRootSource.endIndex))
        let resetSlice = String(mapRootSource[resetStart.lowerBound..<resetEnd.lowerBound])
        XCTAssertFalse(resetSlice.contains("deleteThread"), "新對話 must never delete archived history")
        XCTAssertFalse(resetSlice.contains("clearAll"), "新對話 must never clear archived history")
        XCTAssertTrue(resetSlice.contains("activeUnifiedChatThreadID = nil"))

        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("struct LiveUnifiedChatHistoryView: View"))
        XCTAssertTrue(librarySource.contains("live.searchAI.history"))
        XCTAssertTrue(librarySource.contains("live.searchAI.history.view"))
        XCTAssertTrue(librarySource.contains("live.searchAI.recentThreads.viewAll"))
        XCTAssertTrue(librarySource.contains("最近對話"))
        XCTAssertTrue(librarySource.contains("歷史對話紀錄"))
        XCTAssertTrue(librarySource.contains(".swipeActions("))
    }

    @MainActor
    func testINVF2ModalSheetAndSettingsEarStateMachineInvariants() throws {
        // 1. Exhaustive mapCanSelect gate: true only when mounted, active, on map, and zero modals presented
        XCTAssertTrue(
            LivePlanningModalStateGate.canSelectMapPin(
                isMounted: true,
                scenePhaseActive: true,
                isMapDestination: true,
                searchPresented: false,
                teamPresented: false,
                reviewInboxPresented: false,
                assistantPresented: false,
                hasSelectedPlace: false,
                unifiedAISheetPresented: false,
                proPaywallPresented: false
            )
        )
        XCTAssertFalse(
            LivePlanningModalStateGate.canSelectMapPin(
                isMounted: true,
                scenePhaseActive: true,
                isMapDestination: true,
                searchPresented: false,
                teamPresented: false,
                reviewInboxPresented: false,
                assistantPresented: false,
                hasSelectedPlace: false,
                unifiedAISheetPresented: true,
                proPaywallPresented: false
            ),
            "INV-F2: Map pin selection must be blocked while full-screen Savvy AI sheet is presented"
        )
        XCTAssertFalse(
            LivePlanningModalStateGate.canSelectMapPin(
                isMounted: true,
                scenePhaseActive: true,
                isMapDestination: true,
                searchPresented: false,
                teamPresented: false,
                reviewInboxPresented: false,
                assistantPresented: false,
                hasSelectedPlace: false,
                unifiedAISheetPresented: false,
                proPaywallPresented: true
            ),
            "INV-F2: Map pin selection must be blocked while Pro Paywall fullScreenCover is presented"
        )
        XCTAssertFalse(
            LivePlanningModalStateGate.canSelectMapPin(
                isMounted: true,
                scenePhaseActive: true,
                isMapDestination: true,
                searchPresented: false,
                teamPresented: false,
                reviewInboxPresented: false,
                assistantPresented: false,
                hasSelectedPlace: true,
                unifiedAISheetPresented: false,
                proPaywallPresented: false
            )
        )

        // 2. bottomOverlayBlocked + non-self-dismissing AI sheet guard
        XCTAssertFalse(
            LivePlanningModalStateGate.isBottomOverlayBlocked(
                assistantPresented: false,
                moseyShowCheckInSheet: false,
                hasSelectedPlace: false,
                reviewInboxPresented: false,
                teamPresented: false,
                hasTripsLaunchPlan: false,
                unifiedAISheetPresented: false,
                proPaywallPresented: false
            )
        )
        XCTAssertTrue(
            LivePlanningModalStateGate.isBottomOverlayBlocked(
                assistantPresented: false,
                moseyShowCheckInSheet: false,
                hasSelectedPlace: false,
                reviewInboxPresented: false,
                teamPresented: false,
                hasTripsLaunchPlan: false,
                unifiedAISheetPresented: true,
                proPaywallPresented: false
            ),
            "INV-F2: bottomOverlayBlocked must include isUnifiedAISheetPresented"
        )
        XCTAssertTrue(
            LivePlanningModalStateGate.isBottomOverlayBlocked(
                assistantPresented: false,
                moseyShowCheckInSheet: false,
                hasSelectedPlace: false,
                reviewInboxPresented: false,
                teamPresented: false,
                hasTripsLaunchPlan: false,
                unifiedAISheetPresented: false,
                proPaywallPresented: true
            ),
            "INV-F2: bottomOverlayBlocked must include showProPaywall"
        )
        XCTAssertFalse(
            LivePlanningModalStateGate.shouldDismissUnifiedAISheetOnBottomOverlayBlock(
                bottomOverlayBlocked: true,
                unifiedAISheetPresented: true
            ),
            "Opening the native AI sheet must collapse only the dock overlay, never self-dismiss the AI sheet"
        )
        XCTAssertTrue(
            LivePlanningModalStateGate.shouldDismissUnifiedAISheetOnBottomOverlayBlock(
                bottomOverlayBlocked: true,
                unifiedAISheetPresented: false
            ),
            "Other blocking modals (e.g. Pro Paywall / Place Detail) must dismiss underlying bottom search & keyboard"
        )

        // 3. Sibling .sheet vs .fullScreenCover(showProPaywall) conflict avoidance
        XCTAssertFalse(
            LivePlanningModalStateGate.hasActiveSiblingSheet(
                hasSelectedPlace: false,
                searchPresented: false,
                teamPresented: false,
                reviewInboxPresented: false,
                unifiedAISheetPresented: false,
                assistantPresented: false,
                hasTripsLaunchPlan: false
            )
        )
        XCTAssertEqual(
            LivePlanningModalStateGate.paywallPresentationAction(hasActiveSiblingSheet: false),
            .presentImmediately
        )
        for index in 0..<7 {
            let hasSibling = LivePlanningModalStateGate.hasActiveSiblingSheet(
                hasSelectedPlace: index == 0,
                searchPresented: index == 1,
                teamPresented: index == 2,
                reviewInboxPresented: index == 3,
                unifiedAISheetPresented: index == 4,
                assistantPresented: index == 5,
                hasTripsLaunchPlan: index == 6
            )
            XCTAssertTrue(hasSibling, "Sibling sheet flag #\(index) must be detected before presenting fullScreenCover paywall")
            XCTAssertEqual(
                LivePlanningModalStateGate.paywallPresentationAction(hasActiveSiblingSheet: hasSibling),
                .dismissSiblingSheetsThenPresent,
                "INV-F2: Presenting Pro Paywall while sibling sheet #\(index) is open must dismiss sibling first"
            )
        }

        // 4. Source wiring verification in LivePlanningMapRoot.swift
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )

        // (a) Ask Savvy entry points (Dynamic Island mascot, dock upward swipe, and onPrimaryTap)
        // all route through openUnifiedAskSavvy(), which collapses settingsEarExpanded before presenting AI sheet.
        let openAskStart = try XCTUnwrap(mapRootSource.range(of: "private func openUnifiedAskSavvy()"))
        let openAskEnd = try XCTUnwrap(mapRootSource.range(of: "private var dock: some View", range: openAskStart.upperBound..<mapRootSource.endIndex))
        let openAskSlice = String(mapRootSource[openAskStart.lowerBound..<openAskEnd.lowerBound])
        XCTAssertTrue(
            openAskSlice.contains("settingsEarExpanded = false"),
            "INV-F2: openUnifiedAskSavvy must collapse settingsEarExpanded so canvas is never frozen after AI sheet dismissal"
        )
        let primaryTapStart = try XCTUnwrap(mapRootSource.range(of: "onPrimaryTap: {"))
        let primaryTapEnd = try XCTUnwrap(mapRootSource.range(of: "onBeforeToggle: {", range: primaryTapStart.upperBound..<mapRootSource.endIndex))
        let primaryTapSlice = String(mapRootSource[primaryTapStart.lowerBound..<primaryTapEnd.lowerBound])
        XCTAssertTrue(
            primaryTapSlice.contains("openUnifiedAskSavvy()"),
            "INV-F2: onPrimaryTap and onSwipeUpToAskSavvy must route through openUnifiedAskSavvy()"
        )

        // (b) mapCanSelect and bottomOverlayBlocked wire both isUnifiedAISheetPresented and showProPaywall
        let mapCanSelectStart = try XCTUnwrap(mapRootSource.range(of: "private var mapCanSelect: Bool"))
        let mapCanSelectEnd = try XCTUnwrap(mapRootSource.range(of: "private var hasActiveSiblingSheet: Bool", range: mapCanSelectStart.upperBound..<mapRootSource.endIndex))
        let mapCanSelectSlice = String(mapRootSource[mapCanSelectStart.lowerBound..<mapCanSelectEnd.lowerBound])
        XCTAssertTrue(mapCanSelectSlice.contains("unifiedAISheetPresented: isUnifiedAISheetPresented"))
        XCTAssertTrue(mapCanSelectSlice.contains("proPaywallPresented: showProPaywall"))

        let blockedStart = try XCTUnwrap(mapRootSource.range(of: "private var bottomOverlayBlocked: Bool"))
        let blockedEnd = try XCTUnwrap(mapRootSource.range(of: "private func handleSavedPasteLinkTap()", range: blockedStart.upperBound..<mapRootSource.endIndex))
        let blockedSlice = String(mapRootSource[blockedStart.lowerBound..<blockedEnd.lowerBound])
        XCTAssertTrue(blockedSlice.contains("unifiedAISheetPresented: isUnifiedAISheetPresented"))
        XCTAssertTrue(blockedSlice.contains("proPaywallPresented: showProPaywall"))

        // (c) suspendPlanning cancels unified AI task and clears pending paywall / settings ear
        let suspendStart = try XCTUnwrap(mapRootSource.range(of: "private func suspendPlanning()"))
        let suspendEnd = try XCTUnwrap(mapRootSource.range(of: "private func performOutingAction(", range: suspendStart.upperBound..<mapRootSource.endIndex))
        let suspendSlice = String(mapRootSource[suspendStart.lowerBound..<suspendEnd.lowerBound])
        XCTAssertTrue(suspendSlice.contains("cancelUnifiedAI()"), "INV-F2: suspendPlanning must cancel active AI task on background")
        XCTAssertTrue(suspendSlice.contains("settingsEarExpanded = false"))
        XCTAssertTrue(suspendSlice.contains("pendingProPaywallTrigger = nil"))

        // (d) All paywall opens route through presentProPaywall(trigger:) — only 2 internal assignments to `showProPaywall = true`
        let directPaywallAssignments = mapRootSource.components(separatedBy: "showProPaywall = true").count - 1
        XCTAssertEqual(
            directPaywallAssignments,
            2,
            "All paywall triggers must route through presentProPaywall(trigger:) / flushPendingProPaywallIfReady()"
        )
        XCTAssertTrue(mapRootSource.contains("onDismiss: finishSiblingSheetDismissal"))
    }

    @MainActor
    func testCaptureBuild250AIChatHistoryVisualProof() async throws {
        guard ProcessInfo.processInfo.environment["SAVVY_CAPTURE_BUILD250_SCREENSHOT"] == "1" else { return }
#if targetEnvironment(simulator)
        let outDir = URL(fileURLWithPath: "/Users/jhinresh/.gemini/antigravity/brain/914c0ede-464c-4342-bf93-b30c7f3eb9e8/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let suiteName = "live-planning-build250.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lang = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })

        let p1 = Place(
            id: UUID(uuidString: "00000000-0000-4000-8250-300000000001")!,
            name: "讚鐵板燒",
            address: "台北市中山區長春路172號",
            latitude: 25.0544,
            longitude: 121.5318,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .threads,
            createdAt: Date(timeIntervalSince1970: 1_765_000_000)
        )
        let p2 = Place(
            id: UUID(uuidString: "00000000-0000-4000-8250-300000000002")!,
            name: "Fika Fika Cafe",
            address: "台北市中山區伊通街33號",
            latitude: 25.0512,
            longitude: 121.5349,
            googlePlaceId: nil,
            category: .cafe,
            status: .visited,
            rating: nil,
            note: nil,
            sourceUrl: nil,
            sourcePlatform: .instagram,
            createdAt: Date(timeIntervalSince1970: 1_765_000_100)
        )
        let samplePlaces = [p1, p2]
        let now = Date(timeIntervalSince1970: 1_796_050_000)

        let activeThreadID = UUID(uuidString: "00000000-0000-4000-8250-400000000001")!
        let activeTurns: [LiveUnifiedSearchChatTurn] = [
            LiveUnifiedSearchChatTurn(role: .user, text: "幫我把中山區收藏排一個輕鬆 2 天行程"),
            LiveUnifiedSearchChatTurn(
                role: .assistant,
                text: "幫你整理了 **中山區 2 天不趕行程**：\n\n• **Day 1 午後**：先到 **Fika Fika Cafe** 喝一杯北歐淺焙，順路逛赤峰街選物店。\n• **Day 1 晚餐**：步行到 **讚鐵板燒**，剛好避開尖峰人潮。",
                matchedPlaceIDs: [p2.id, p1.id]
            )
        ]

        let sampleThreads: [SavvyAIChatThreadRecord] = [
            SavvyAIChatThreadRecord(
                id: activeThreadID,
                title: "幫我把中山區收藏排一個輕鬆 2 天行程",
                cityRawValue: LiveCityFilter.taipei.rawValue,
                createdAt: now.addingTimeInterval(-300),
                updatedAt: now.addingTimeInterval(-25),
                turns: activeTurns.map { $0.toHistoryRecord() }
            ),
            SavvyAIChatThreadRecord(
                id: UUID(uuidString: "00000000-0000-4000-8250-400000000002")!,
                title: "上海法租界一日散步咖啡路線",
                cityRawValue: LiveCityFilter.shanghai.rawValue,
                createdAt: now.addingTimeInterval(-7200),
                updatedAt: now.addingTimeInterval(-5400),
                turns: [
                    SavvyAIChatTurnRecord(role: .user, text: "上海法租界一日散步咖啡路線"),
                    SavvyAIChatTurnRecord(role: .assistant, text: "**安福路 → 武康路** 安排兩間手沖與獨立書店，步調很舒服。"),
                    SavvyAIChatTurnRecord(role: .user, text: "傍晚想加一間本幫菜"),
                    SavvyAIChatTurnRecord(role: .assistant, text: "傍晚可步行轉進 **永康路** 附近的小館，記得提早半小時抽號碼牌。")
                ]
            ),
            SavvyAIChatThreadRecord(
                id: UUID(uuidString: "00000000-0000-4000-8250-400000000003")!,
                title: "下雨天台北室內約會備案",
                cityRawValue: LiveCityFilter.taipei.rawValue,
                createdAt: now.addingTimeInterval(-90000),
                updatedAt: now.addingTimeInterval(-86400),
                turns: [
                    SavvyAIChatTurnRecord(role: .user, text: "下雨天台北室內約會備案"),
                    SavvyAIChatTurnRecord(role: .assistant, text: "推薦從 **松菸誠品** 串聯周邊室內展演空間與深夜咖啡廳。")
                ]
            ),
            SavvyAIChatThreadRecord(
                id: UUID(uuidString: "00000000-0000-4000-8250-400000000004")!,
                title: "北京胡同胡亂走＋宵夜清單",
                cityRawValue: LiveCityFilter.beijing.rawValue,
                createdAt: now.addingTimeInterval(-270000),
                updatedAt: now.addingTimeInterval(-259200),
                turns: [
                    SavvyAIChatTurnRecord(role: .user, text: "北京胡同胡亂走＋宵夜清單"),
                    SavvyAIChatTurnRecord(role: .assistant, text: "從 **五道營胡同** 往南走到 **北鑼鼓巷**，收尾吃炭火銅鍋涮肉。")
                ]
            )
        ]

        let proofView = VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Build 250 · Account-Scoped Persistent Savvy AI Chat History")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(hex: "111111"))
                Text("Header clock.arrow.circlepath trigger · Monochrome Edits 歷史對話紀錄 · Zero nested sheet flash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(hex: "6E6E73"))
            }

            HStack(alignment: .top, spacing: 22) {
                // LEFT: Panel A — Full-Screen Conversation with History Button
                VStack(alignment: .leading, spacing: 10) {
                    Text("A · FULL-SCREEN AI CHAT + HEADER HISTORY BUTTON")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    VStack(spacing: 0) {
                        Capsule()
                            .fill(Color(hex: "C7C7CC"))
                            .frame(width: 36, height: 5)
                            .padding(.top, 8)
                        LiveUnifiedFullScreenAISheetContainer(
                            query: .constant(""),
                            turns: activeTurns,
                            places: samplePlaces,
                            aiState: .idle,
                            activeCity: .taipei,
                            prefersTripPrompts: false,
                            isChatExpanded: .constant(true),
                            onSendFollowUp: { _ in },
                            onStopAI: {},
                            onNewChat: {},
                            onClearQuery: {},
                            onUpgradeToPro: { _ in },
                            onOpenPlace: { _ in },
                            onOpenCityPlanner: { _ in },
                            onCaptureURL: { _ in },
                            onDismiss: {},
                            savedThreads: sampleThreads,
                            activeThreadID: activeThreadID,
                            isShowingHistory: .constant(false),
                            onSelectHistoryThread: { _ in },
                            onDeleteHistoryThread: { _ in }
                        )
                    }
                    .frame(width: 416, height: 700)
                    .background(EditsPalette.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 8)
                }

                // RIGHT: Panel B — Monochrome Edits 歷史對話紀錄
                VStack(alignment: .leading, spacing: 10) {
                    Text("B · MONOCHROME EDITS 歷史對話紀錄 LIST")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color(hex: "6E6E73"))

                    VStack(spacing: 0) {
                        Capsule()
                            .fill(Color(hex: "C7C7CC"))
                            .frame(width: 36, height: 5)
                            .padding(.top, 8)
                        LiveUnifiedChatHistoryView(
                            threads: sampleThreads,
                            activeThreadID: activeThreadID,
                            onBack: {},
                            onNewChat: {},
                            onSelectThread: { _ in },
                            onDeleteThread: { _ in },
                            onDismiss: {},
                            referenceDate: now
                        )
                    }
                    .frame(width: 416, height: 700)
                    .background(EditsPalette.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .stroke(Color(hex: "E5E5EA"), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 8)
                }
            }
        }
        .padding(28)
        .frame(width: 910, height: 860, alignment: .topLeading)
        .background(Color(hex: "F8F8FA"))
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .environment(\.appLanguageSettings, lang)

        let size = CGSize(width: 910, height: 860)
        let host = UIHostingController(rootView: proofView)
        host.overrideUserInterfaceStyle = .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "F8F8FA"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 400_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(Color(hex: "F8F8FA")).setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        let dest = outDir.appendingPathComponent("61-build250-ai-chat-history.png")
        try png.write(to: dest, options: .atomic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
#endif
    }

    @MainActor
    private func animatedStateCard(
        title: String,
        subtitle: String,
        mood: SavvyCompanionMood,
        frozenPhase: Double
    ) -> some View {
        VStack(spacing: 12) {
            ZStack {
                SavvyMiniCompanionEyes(
                    size: 56,
                    mood: mood,
                    frozenPhase: frozenPhase
                )
            }
            .frame(width: 96, height: 86)

            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(hex: "111111"))
                Text(subtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color(hex: "E5E5EA"), lineWidth: 1))
    }

    func testMapHeatZoneEngineScoringDistrictsPerformanceAndPropertyInvariants() throws {
        // 1. District extraction across Taipei, Shanghai, Beijing, English, and non-administrative exclusions.
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "106台灣台北市大安區永康街1號"), "大安區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "臺北市中山區中山北路二段20巷"), "中山區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "台北市信義區松壽路11號"), "信義區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "中国上海市黄浦区南京西路100号"), "黃浦區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "上海市静安区愚园路18号"), "靜安區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "北京市朝阳区三里屯路19号"), "朝陽區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "北京市东城区南锣鼓巷8号"), "東城區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "北京市海淀区中关村大街1号"), "海淀區")
        XCTAssertEqual(LiveMapHeatZoneEngine.extractSingleDistrict(from: "Da'an District, Taipei"), "Da'an District")
        XCTAssertNil(LiveMapHeatZoneEngine.extractSingleDistrict(from: "陽光小區3棟"))
        XCTAssertNil(LiveMapHeatZoneEngine.extractSingleDistrict(from: "松菸文創園區"))

        // 2. Empty & invalid coordinates fail safely without crashing.
        var badNaN = fixtures[0]
        badNaN.latitude = .nan
        var badZero = fixtures[1]
        badZero.latitude = 0
        badZero.longitude = 0
        var badRange = fixtures[2]
        badRange.latitude = 120
        XCTAssertTrue(LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: [badNaN, badZero, badRange]).isEmpty)
        XCTAssertTrue(LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: []).isEmpty)

        // 3. Primary social discovery weighting: recency (1.5x within 14d) + cross-platform bonus (1.35x >= 2 platforms).
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let recentISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3 * 86_400))
        let staleISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(-40 * 86_400))

        func makePost(id: String, platform: String, publishedAt: String, name: String, address: String, lat: Double, lon: Double, placeID: String) -> LivePublicDiscoveryPost {
            LivePublicDiscoveryPost(
                id: id,
                platform: platform,
                sourceURL: "https://www.threads.com/@foodie/post/\(id)",
                authorName: "Foodie",
                authorHandle: "foodie_\(id)",
                title: "很好吃推薦 \(name)",
                publishedAt: publishedAt,
                verifiedAt: publishedAt,
                visibility: "public",
                locationEvidence: "author_location_tag",
                cover: nil,
                place: LivePublicDiscoveryPlace(
                    provider: "google_places",
                    providerPlaceID: placeID,
                    name: name,
                    address: address,
                    latitude: lat,
                    longitude: lon,
                    coordinateSystem: "WGS84",
                    category: "food"
                )
            )
        }

        let daanRecentThreads = makePost(id: "d1", platform: "threads", publishedAt: recentISO, name: "大安拉麵", address: "台北市大安區永康街10號", lat: 25.0330, lon: 121.5295, placeID: "ChIJ_Daan1")
        let daanRecentIG = makePost(id: "d2", platform: "instagram", publishedAt: recentISO, name: "大安拉麵", address: "台北市大安區永康街10號", lat: 25.0330, lon: 121.5295, placeID: "ChIJ_Daan1")
        let xinyiStale1 = makePost(id: "x1", platform: "threads", publishedAt: staleISO, name: "信義咖啡", address: "台北市信義區松壽路20號", lat: 25.0360, lon: 121.5670, placeID: "ChIJ_Xinyi1")
        let xinyiStale2 = makePost(id: "x2", platform: "threads", publishedAt: staleISO, name: "信義咖啡", address: "台北市信義區松壽路20號", lat: 25.0360, lon: 121.5670, placeID: "ChIJ_Xinyi1")

        let daanVenue = LivePublicDiscoveryVenue(id: daanRecentThreads.place.identity, place: daanRecentThreads.place, posts: [daanRecentThreads, daanRecentIG])
        let xinyiVenue = LivePublicDiscoveryVenue(id: xinyiStale1.place.identity, place: xinyiStale1.place, posts: [xinyiStale1, xinyiStale2])

        var savedDaan = fixtures[0]
        savedDaan.latitude = 25.0330
        savedDaan.longitude = 121.5295
        savedDaan.address = "台北市大安區永康街10號"

        let forward = LiveMapHeatZoneEngine.compute(discoveryVenues: [xinyiVenue, daanVenue], savedPlaces: [savedDaan], referenceDate: now)
        let reversed = LiveMapHeatZoneEngine.compute(discoveryVenues: [daanVenue, xinyiVenue], savedPlaces: [savedDaan], referenceDate: now)
        XCTAssertEqual(forward, reversed, "Heat zone computation must be deterministic regardless of input order")
        XCTAssertEqual(forward.count, 2)
        XCTAssertEqual(forward[0].label, "大安區")
        XCTAssertTrue(forward[0].isSocialBacked)
        XCTAssertEqual(forward[0].subtitle(language: .traditionalChinese), "大家在討論")
        XCTAssertEqual(forward[0].subtitle(language: .english), "Trending")
        // Da'an: (1.5 + 1.5) * 1.35 = 4.05 > Xinyi: (1.0 + 1.0) * 1.0 = 2.0
        XCTAssertEqual(forward[0].heatScore, 4.05, accuracy: 0.001)
        XCTAssertEqual(forward[1].heatScore, 2.0, accuracy: 0.001)
        XCTAssertTrue(forward[0].hotPlaceIDs.contains("public:\(daanVenue.id)"))
        XCTAssertTrue(forward[0].hotPlaceIDs.contains("saved:\(savedDaan.id.uuidString)"))

        func makePlace(
            id: UUID = UUID(),
            name: String,
            address: String,
            lat: Double,
            lon: Double,
            category: PlaceCategory = .cafe,
            sourceUrl: String? = nil,
            sourcePlatform: SourcePlatform = .other
        ) -> Place {
            Place(
                id: id,
                name: name,
                address: address,
                latitude: lat,
                longitude: lon,
                googlePlaceId: nil,
                category: category,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: sourceUrl,
                sourcePlatform: sourcePlatform,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }

        // 4. Smart saved fallback when discoveryVenues is empty -> isSocialBacked == false.
        let savedCluster: [Place] = (0..<3).map { i in
            let url: String? = i == 0 ? "https://www.instagram.com/p/zhongshan/" : nil
            let platform: SourcePlatform = i == 0 ? .instagram : .other
            return makePlace(
                id: UUID(uuidString: "00000000-0000-4000-8000-00000000010\(i)")!,
                name: "中山店 \(i)",
                address: "台北市中山區南京西路\(10 + i)號",
                lat: 25.0525 + Double(i) * 0.0004,
                lon: 121.5205 + Double(i) * 0.0003,
                sourceUrl: url,
                sourcePlatform: platform
            )
        }
        let fallbackZones = LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: savedCluster, referenceDate: now)
        XCTAssertEqual(fallbackZones.count, 1)
        XCTAssertEqual(fallbackZones[0].label, "中山區")
        XCTAssertFalse(fallbackZones[0].isSocialBacked)
        XCTAssertEqual(fallbackZones[0].subtitle(language: .traditionalChinese), "熱門聚集")
        XCTAssertEqual(fallbackZones[0].subtitle(language: .english), "Hot area")
        XCTAssertEqual(fallbackZones[0].placeCount, 3)

        // 5. O(n) 500-place performance check.
        let districts = [
            ("台北市大安區復興南路", 25.0330, 121.5435),
            ("台北市中山區林森北路", 25.0540, 121.5250),
            ("台北市信義區松高路", 25.0385, 121.5665),
            ("上海市黃浦區淮海中路", 31.2240, 121.4730),
            ("上海市靜安區南京西路", 31.2280, 121.4480),
            ("北京市朝陽區三里屯路", 39.9340, 116.4540)
        ]
        let largeCorpus: [Place] = (0..<500).map { i in
            let d = districts[i % districts.count]
            let isSocial = i.isMultiple(of: 2)
            let url: String? = isSocial ? "https://www.threads.com/@u/post/\(i)" : nil
            let platform: SourcePlatform = isSocial ? .threads : .other
            return makePlace(
                name: "店家 \(i)",
                address: "\(d.0)\(i + 1)號",
                lat: d.1 + Double(i % 7) * 0.0003,
                lon: d.2 + Double((i / 7) % 7) * 0.0003,
                sourceUrl: url,
                sourcePlatform: platform
            )
        }
        let started = CFAbsoluteTimeGetCurrent()
        let perfZones = LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: largeCorpus, referenceDate: now)
        let elapsed = CFAbsoluteTimeGetCurrent() - started
        XCTAssertLessThan(elapsed, 0.5, "500-place heat zone computation must remain fast O(n), took \(elapsed)s")
        XCTAssertEqual(perfZones.count, LiveMapHeatZoneEngine.maxZones)

        // 6. 100-trial seeded property test verifying cap, sorting, radius bounds, and non-empty labels/IDs.
        var rng: UInt64 = 0x5A77_2140
        func nextUnit() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 11) & 0x1F_FFFF) / Double(0x1F_FFFF)
        }
        for _ in 0..<100 {
            let count = Int(nextUnit() * 35)
            let sample: [Place] = (0..<count).map { idx in
                let d = districts[idx % districts.count]
                let hasSource = nextUnit() > 0.4
                let addr = nextUnit() > 0.2 ? "\(d.0)\(idx)號" : ""
                let url: String? = hasSource ? "https://www.instagram.com/p/item\(idx)" : nil
                let platform: SourcePlatform = hasSource ? .instagram : .other
                return makePlace(
                    name: "隨機店 \(idx)",
                    address: addr,
                    lat: d.1 + (nextUnit() - 0.5) * 0.04,
                    lon: d.2 + (nextUnit() - 0.5) * 0.04,
                    sourceUrl: url,
                    sourcePlatform: platform
                )
            }
            let result = LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: sample, referenceDate: now)
            XCTAssertLessThanOrEqual(result.count, LiveMapHeatZoneEngine.maxZones)
            for (i, zone) in result.enumerated() {
                XCTAssertFalse(zone.label.isEmpty)
                XCTAssertFalse(zone.hotPlaceIDs.isEmpty)
                XCTAssertGreaterThanOrEqual(zone.placeCount, 1)
                XCTAssertGreaterThanOrEqual(zone.discussionCount, 1)
                XCTAssertGreaterThanOrEqual(zone.radiusMeters, LiveMapHeatZoneEngine.minRadiusMeters)
                XCTAssertLessThanOrEqual(zone.radiusMeters, LiveMapHeatZoneEngine.maxRadiusMeters)
                XCTAssertTrue(zone.center.latitude.isFinite && zone.center.longitude.isFinite)
                if i > 0 {
                    XCTAssertGreaterThanOrEqual(result[i - 1].heatScore, zone.heatScore)
                }
            }
        }
    }

    func testMapHeatZonesOverviewComponentLightAndDark() async throws {
        let spots: [(String, String, Double, Double, PlaceCategory)] = [
            ("醇一拉麵 總店", "台北市大安區市民大道四段123號", 25.0445, 121.5515, .food),
            ("永康牛肉麵", "台北市大安區金山南路二段31巷", 25.0328, 121.5290, .food),
            ("Rufous Coffee", "台北市大安區復興南路二段339號", 25.0258, 121.5435, .cafe),
            ("大安咖啡館", "台北市大安區復興南路二段310號", 25.0270, 121.5438, .cafe),
            ("大安甜點鋪", "台北市大安區永康街14巷", 25.0334, 121.5298, .cafe),
            ("中山赤峰咖啡", "台北市中山區赤峰街17巷", 25.0545, 121.5200, .cafe),
            ("中山拉麵", "台北市中山區中山北路二段20巷", 25.0536, 121.5218, .food),
            ("中山書店", "台北市中山區南京西路25巷", 25.0530, 121.5208, .shopping),
            ("信義微風餐酒", "台北市信義區松壽路11號", 25.0362, 121.5673, .bar),
            ("Onns Shisha Bar", "台北市信義區忠孝東路四段553巷", 25.0418, 121.5635, .bar),
            ("信義威秀咖啡", "台北市信義區松壽路20號", 25.0358, 121.5670, .cafe)
        ]
        let savedPlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8000-0000000002%02d", idx))!,
                name: s.0,
                address: s.1,
                latitude: s.2,
                longitude: s.3,
                googlePlaceId: nil,
                category: s.4,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: "https://www.threads.com/@taipei/post/\(idx)",
                sourcePlatform: idx.isMultiple(of: 2) ? .threads : .instagram,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        let pins = savedPlaces.compactMap(LiveMapPlace.saved)
        let zones = LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: savedPlaces)
        XCTAssertGreaterThanOrEqual(zones.count, 3)

        let taipeiOverview = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.0420, longitude: 121.5450),
            span: MKCoordinateSpan(latitudeDelta: 0.082, longitudeDelta: 0.082)
        )
        try await recordComponent("map-heat-zones") {
            LiveInteractiveMapSurface(
                position: .constant(.region(taipeiOverview)),
                pins: pins,
                routes: [],
                activePinID: nil,
                friends: [],
                publicVenues: [],
                heatZones: zones,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                onSelect: { _ in XCTFail("Rendering must not select a pin") },
                onCameraSettled: { _, _ in }
            )
            .ignoresSafeArea()
        }
    }

    func testFriendsMapComponentLightAndDark() async throws {
        let json = #"""
        [{"id":"11111111-1111-4111-8111-111111111111","name":"測試咖啡店","address":"測試街1號","latitude":25.03,"longitude":121.54,"coordinate_system":"WGS84","location_provider":"apple_maps","category":"cafe","status":"visited","stars":null,"caption":null,"shared_at":"2026-11-14T10:00:00Z","author_id":"fixture-a","author_name":"名字非常長的測試朋友小安","author_handle":null,"author_avatar_url":null,"visible_to_followers":true},
         {"id":"22222222-2222-4222-8222-222222222222","name":"測試咖啡店","address":"測試街1號","latitude":25.03,"longitude":121.54,"coordinate_system":"WGS84","location_provider":"apple_maps","category":"cafe","status":"wantToGo","stars":null,"caption":null,"shared_at":"2026-11-14T10:00:00Z","author_id":"fixture-b","author_name":"小明","author_handle":null,"author_avatar_url":null,"visible_to_followers":true}]
        """#
        let posts = try JSONDecoder().decode([SharedPlacePost].self, from: Data(json.utf8))
        let friends = LiveFriendMapPlace.projections(posts: posts)
        let pins = LiveFriendMapPlace.groupedByVenue(friends).compactMap { $0.first?.pin }
        XCTAssertEqual(pins.count, 1)
        XCTAssertEqual(friends.count, 2)
        try await recordComponent("friends-map") {
            LiveInteractiveMapSurface(
                position: .constant(.region(MKCoordinateRegion(center: .init(latitude: 25.03, longitude: 121.54),
                    span: .init(latitudeDelta: 0.008, longitudeDelta: 0.008)))),
                pins: pins, routes: [], activePinID: nil, friends: friends,
                ownerSubject: "component-fixture", sessionGeneration: 0,
                onSelect: { _ in XCTFail("Rendering must not select a friend venue") },
                onCameraSettled: { _, _ in })
        }
    }

    func testBottomTabOrderAndSavedCoverFullBleedGeometry() throws {
        XCTAssertEqual(LivePlanningMapRoot.bottomTabOrder, [.saved, .map, .friends, .trips])

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        let tabPillStart = try XCTUnwrap(mapRootSource.range(of: "private var bottomTabPill: some View"))
        let tabPillSlice = String(mapRootSource[tabPillStart.lowerBound...])
        let idxSaved = try XCTUnwrap(tabPillSlice.range(of: "\"bookmark\""))
        let idxMap = try XCTUnwrap(tabPillSlice.range(of: "\"map\""))
        let idxFriends = try XCTUnwrap(tabPillSlice.range(of: "\"person.2\""))
        let idxTrips = try XCTUnwrap(tabPillSlice.range(of: "\"suitcase\""))
        XCTAssertLessThan(idxSaved.lowerBound, idxMap.lowerBound)
        XCTAssertLessThan(idxMap.lowerBound, idxFriends.lowerBound)
        XCTAssertLessThan(idxFriends.lowerBound, idxTrips.lowerBound)

        let businessPhotoSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveBusinessPhoto.swift"),
            encoding: .utf8
        )
        let coverStart = try XCTUnwrap(businessPhotoSource.range(of: "struct LiveSavedPlaceCover: View"))
        let coverEnd = try XCTUnwrap(businessPhotoSource.range(of: "struct LiveSocialPostPhoto", range: coverStart.upperBound..<businessPhotoSource.endIndex))
        let coverSlice = String(businessPhotoSource[coverStart.lowerBound..<coverEnd.lowerBound])
        XCTAssertFalse(coverSlice.contains("GooglePlacesPhotoSourceMark("), "Saved Grid cards must not render per-card Google Maps attribution strips")
        XCTAssertTrue(coverSlice.contains(".frame(width: size.width, height: size.height)"), "Saved cover images must lock strictly to card geometry")
        XCTAssertTrue(coverSlice.contains(".clipped()"))

        let detailSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(detailSource.contains("GooglePlacesPhotoSourceMark(style: .footer)"), "Place Detail must keep Google Maps attribution")
    }

    func testDynamicIslandAIMascotLayoutDockSwipeAndFourTabWiring() throws {
        // 1. Dynamic Island geometry on iPhone 14 Pro / 15 Pro / 16 Pro (topSafeAreaInset >= 54)
        for inset in [CGFloat(54), 59, 62] {
            let layout = LiveDynamicIslandLayout.resolve(topSafeAreaInset: inset)
            XCTAssertTrue(layout.hasDynamicIsland)
            XCTAssertGreaterThan(layout.eyeCenterYOnScreen, 48.7, "White eyes must sit strictly below the physical Dynamic Island cutout")
            XCTAssertGreaterThanOrEqual(layout.peekingHeight, 28)
            XCTAssertLessThanOrEqual(layout.peekingHeight, 36)
            XCTAssertGreaterThanOrEqual(LiveDynamicIslandLayout.hitTargetMinHeight, 44)
        }

        // 2. Non-island / Simulator / edge-case safeAreaInsets gracefully hug the top bezel (y = 0)
        for inset in [CGFloat(0), 20, 47, -12, .nan] {
            let layout = LiveDynamicIslandLayout.resolve(topSafeAreaInset: inset)
            XCTAssertFalse(layout.hasDynamicIsland)
            XCTAssertEqual(layout.topOffset, 0)
            XCTAssertGreaterThan(layout.peekingHeight, 24)
        }

        // 3. Animatable liquid-drop shape stays finite and non-empty across normal, overshoot, and non-finite inputs
        let islandLayout = LiveDynamicIslandLayout.resolve(topSafeAreaInset: 59)
        let islandRect = CGRect(x: 0, y: 0, width: islandLayout.totalShapeWidth, height: islandLayout.totalShapeHeight)
        for stretch in [CGFloat(-0.18), 0, 0.22, 1.5, .nan, .infinity] {
            let path = DynamicIslandLiquidDropShape(
                stretch: stretch,
                chinWidth: islandLayout.chinWidth,
                anchorHeight: islandLayout.anchorHeight,
                filletRadius: islandLayout.filletRadius
            ).path(in: islandRect)
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(path.boundingRect.origin.x.isFinite && path.boundingRect.origin.y.isFinite)
            XCTAssertTrue(path.boundingRect.width.isFinite && path.boundingRect.height.isFinite)
        }
        XCTAssertTrue(DynamicIslandLiquidDropShape().path(in: .zero).isEmpty)

        // 4. One-handed upward dock swipe detector never collides with taps, downward drags, or horizontal page swipes
        XCTAssertTrue(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: 0, height: -28), dockIsCollapsed: true))
        XCTAssertTrue(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: 14, height: -44), dockIsCollapsed: true))
        XCTAssertFalse(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: 0, height: -44), dockIsCollapsed: false))
        XCTAssertFalse(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: 0, height: -20), dockIsCollapsed: true))
        XCTAssertFalse(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: 0, height: 48), dockIsCollapsed: true))
        XCTAssertFalse(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: -60, height: -32), dockIsCollapsed: true))
        XCTAssertFalse(LiveDockUpwardSwipeDetector.shouldSummonAskSavvy(translation: CGSize(width: CGFloat.nan, height: -40), dockIsCollapsed: true))

        // 5. 4-tab wiring + Dynamic Island AI mascot + Friends Tab + Friends Tools upward sheet contracts
        XCTAssertEqual(LivePlanningMapRoot.bottomTabOrder, [.saved, .map, .friends, .trips])
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .saved), 0)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .map), 1)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .friends), 2)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .trips), 3)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .mosey), 3)
        XCTAssertEqual(LivePlanningMapRoot.tabIndex(for: .passport), 0)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("LiveDynamicIslandAIMascot("))
        XCTAssertTrue(mapRootSource.contains("showsPrimaryButton: false"))
        XCTAssertTrue(mapRootSource.contains("onSwipeUpToAskSavvy:"))
        XCTAssertTrue(mapRootSource.contains("LiveFriendsTabView("))
        XCTAssertTrue(mapRootSource.contains("LiveFriendsUpwardGlassSheet("))
        XCTAssertTrue(mapRootSource.contains("case .friends:"))
    }

    func testSavedGridWithLandscapePhotosAndReorderedTabBarRendersCleanly() async throws {
        func makeLandscapeImage(top: UIColor, bottom: UIColor, accent: UIColor) -> UIImage {
            let size = CGSize(width: 960, height: 540) // Wide 16:9 landscape to stress 3:4 full-bleed crop
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let cg = ctx.cgContext
                let colors = [top.cgColor, bottom.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                }
                accent.withAlphaComponent(0.85).setFill()
                cg.fillEllipse(in: CGRect(x: 260, y: 110, width: 440, height: 320))
                UIColor.white.withAlphaComponent(0.28).setFill()
                cg.fill(CGRect(x: 0, y: 380, width: size.width, height: 160))
            }
        }

        let specs: [(name: String, address: String, cat: PlaceCategory, visited: Bool, top: UIColor, bottom: UIColor, accent: UIColor)] = [
            ("Fika Fika Cafe", "台北市中山區伊通街33號", .cafe, false,
             UIColor(red: 0.85, green: 0.64, blue: 0.45, alpha: 1), UIColor(red: 0.34, green: 0.21, blue: 0.14, alpha: 1), UIColor(red: 0.96, green: 0.88, blue: 0.74, alpha: 1)),
            ("阿城鵝肉 吉林店", "台北市中山區吉林路105號", .food, true,
             UIColor(red: 0.78, green: 0.36, blue: 0.24, alpha: 1), UIColor(red: 0.28, green: 0.12, blue: 0.10, alpha: 1), UIColor(red: 0.98, green: 0.78, blue: 0.42, alpha: 1)),
            ("Simple Kaffa 興波咖啡", "台北市中正區忠孝東路二段27號", .cafe, true,
             UIColor(red: 0.26, green: 0.38, blue: 0.32, alpha: 1), UIColor(red: 0.12, green: 0.16, blue: 0.14, alpha: 1), UIColor(red: 0.86, green: 0.74, blue: 0.56, alpha: 1)),
            ("Draft Land Taipei", "台北市大安區忠孝東路四段248巷2號", .bar, false,
             UIColor(red: 0.22, green: 0.28, blue: 0.46, alpha: 1), UIColor(red: 0.08, green: 0.10, blue: 0.18, alpha: 1), UIColor(red: 0.92, green: 0.48, blue: 0.34, alpha: 1)),
            ("好丘信義店", "台北市信義區松勤街54號", .food, false,
             UIColor(red: 0.62, green: 0.72, blue: 0.52, alpha: 1), UIColor(red: 0.22, green: 0.30, blue: 0.20, alpha: 1), UIColor(red: 0.95, green: 0.90, blue: 0.76, alpha: 1)),
            ("華山1914文化創意產業園區", "台北市中正區八德路一段1號", .attraction, false,
             UIColor(red: 0.48, green: 0.56, blue: 0.68, alpha: 1), UIColor(red: 0.18, green: 0.22, blue: 0.28, alpha: 1), UIColor(red: 0.90, green: 0.84, blue: 0.72, alpha: 1)),
        ]

        var seededPlaces: [Place] = []
        for (index, item) in specs.enumerated() {
            let url = try XCTUnwrap(URL(string: "https://cdn.savvy.example/landscape-proof-\(index).jpg"))
            CachedImageStore.shared.store(makeLandscapeImage(top: item.top, bottom: item.bottom, accent: item.accent), for: url)
            var place = Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8216-%012d", index + 1))!,
                name: item.name, address: item.address,
                latitude: 25.04 + Double(index) * 0.004, longitude: 121.53 + Double(index) * 0.005,
                googlePlaceId: nil, category: item.cat,
                status: item.visited ? .visited : .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                coordinateSystem: .wgs84, sourceImageUrl: nil, extractedDishes: nil,
                priceRange: nil, recommender: nil, googleRating: 4.6,
                googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 60))
            )
            place.businessPhotoUrls = [url.absoluteString]
            seededPlaces.append(place)
        }

        let vaultURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("saved-grid-proof-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: vaultURL) }
        let mapVM = MapViewModel(
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: vaultURL),
            usesRemotePersistence: false
        )
        mapVM.places = seededPlaces
        let now = Date()
        let rawPage = try LivePublicDiscoveryModelTests.page(now: now)
        let deps = LivePlanningDependencies(
            outing: LiveOutingModel(ownerSubject: "component-fixture", sessionGeneration: 0, backend: PublicGuideComponentBackend(), sessionIsCurrent: { true }),
            plan: LiveRoutePlan(ownerSubject: "component-fixture", sessionGeneration: 0, makeDirections: { _ in GuideComponentDirections() }, sessionIsCurrent: { true }),
            discovery: LivePublicDiscoveryModel(backend: DiscoveryComponentBackend(page: rawPage), sessionIsCurrent: { true }, now: { now }),
            sessionIsCurrent: { true }
        )

        try await recordComponent("saved-grid-and-tab-order", fullBleed: true) {
            LivePlanningMapRoot(
                mapVM: mapVM,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                onOpenAccount: {},
                onCapture: {},
                dependencies: deps
            )
        }
    }

    func testMapPinsShowPhotosImmediatelyWithoutTapAtOverviewZoom() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let surfaceSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift"),
            encoding: .utf8
        )
        let artworkStart = try XCTUnwrap(surfaceSource.range(of: "private var artwork: some View"))
        let artworkSlice = String(surfaceSource[artworkStart.lowerBound...])
        let idxVisual = try XCTUnwrap(artworkSlice.range(of: "if let pinVisual {"))
        let idxDetails = try XCTUnwrap(artworkSlice.range(of: "else if showsDetails {"))
        XCTAssertLessThan(idxVisual.lowerBound, idxDetails.lowerBound, "publicVenue pins must show circular photo when pinVisual != nil even when showsDetails == false")

        func makePinPhoto(top: UIColor, bottom: UIColor, badge: UIColor) -> UIImage {
            let size = CGSize(width: 120, height: 120)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let cg = ctx.cgContext
                let colors = [top.cgColor, bottom.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                }
                badge.setFill()
                cg.fillEllipse(in: CGRect(x: 24, y: 24, width: 72, height: 72))
                UIColor.white.withAlphaComponent(0.35).setFill()
                cg.fillEllipse(in: CGRect(x: 38, y: 34, width: 26, height: 26))
            }
        }

        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let futureExpiry = formatter.string(from: now.addingTimeInterval(3600))
        let verifiedAt = formatter.string(from: now.addingTimeInterval(-60))

        let photoA = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a1/Taipei_Cafe.jpg/320px-Taipei_Cafe.jpg"))
        let photoB = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/taipei-ramen-public.jpg"))
        let photoC = try XCTUnwrap(URL(string: "https://scontent.cdninstagram.com/v/taipei-bar-public.jpg"))
        let photoD = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b2/Taipei_Park.jpg/320px-Taipei_Park.jpg"))

        let imagesByURL: [URL: UIImage] = [
            photoA: makePinPhoto(top: UIColor(red: 0.86, green: 0.52, blue: 0.28, alpha: 1), bottom: UIColor(red: 0.34, green: 0.16, blue: 0.10, alpha: 1), badge: UIColor(red: 0.98, green: 0.86, blue: 0.62, alpha: 1)),
            photoB: makePinPhoto(top: UIColor(red: 0.78, green: 0.26, blue: 0.32, alpha: 1), bottom: UIColor(red: 0.28, green: 0.08, blue: 0.12, alpha: 1), badge: UIColor(red: 0.99, green: 0.78, blue: 0.44, alpha: 1)),
            photoC: makePinPhoto(top: UIColor(red: 0.22, green: 0.34, blue: 0.56, alpha: 1), bottom: UIColor(red: 0.08, green: 0.12, blue: 0.24, alpha: 1), badge: UIColor(red: 0.94, green: 0.52, blue: 0.38, alpha: 1)),
            photoD: makePinPhoto(top: UIColor(red: 0.24, green: 0.52, blue: 0.38, alpha: 1), bottom: UIColor(red: 0.10, green: 0.22, blue: 0.16, alpha: 1), badge: UIColor(red: 0.86, green: 0.92, blue: 0.70, alpha: 1)),
        ]

        var savedCafe = Place(
            id: UUID(uuidString: "00000000-0000-4000-8217-000000000001")!,
            name: "興波咖啡 Simple Kaffa", address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442, longitude: 121.5295, googlePlaceId: nil, category: .cafe,
            status: .wantToGo, rating: nil, note: nil, sourceUrl: "https://example.com/simple-kaffa",
            sourcePlatform: .other, coordinateSystem: .wgs84, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil, googleRating: 4.7,
            googlePriceLevel: nil, openingHours: nil, createdAt: now
        )
        savedCafe.businessPhotoUrls = [photoA.absoluteString]

        var savedPark = Place(
            id: UUID(uuidString: "00000000-0000-4000-8217-000000000002")!,
            name: "華山1914文創園區", address: "台北市中正區八德路一段1號",
            latitude: 25.0440, longitude: 121.5465, googlePlaceId: nil, category: .attraction,
            status: .visited, rating: nil, note: nil, sourceUrl: nil,
            sourcePlatform: .other, coordinateSystem: .wgs84, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil, googleRating: 4.6,
            googlePriceLevel: nil, openingHours: nil, createdAt: now
        )
        savedPark.businessPhotoUrls = nil // hydrated via mapSafeOnly (Wikimedia)

        let publicPlaceB = LivePublicDiscoveryPlace(
            provider: "apple_maps", providerPlaceID: "apple-ramen-217",
            name: "勝王拉麵", address: "台北市中山區林森北路306號",
            latitude: 25.0555, longitude: 121.5255, coordinateSystem: "WGS84", category: "food"
        )
        let publicPostB = LivePublicDiscoveryPost(
            id: "instagram:Ramen217", platform: "instagram",
            sourceURL: "https://www.instagram.com/p/Ramen217/",
            authorName: "RamenTW", authorHandle: "ramentw", title: "勝王拉麵必吃",
            publishedAt: verifiedAt, verifiedAt: verifiedAt, visibility: "public",
            locationEvidence: "reviewed_match",
            cover: LivePublicDiscoveryCover(url: photoB.absoluteString, expiresAt: futureExpiry, permission: "public"),
            place: publicPlaceB, highlightRank: 1, multiVenue: false, publishedOn: nil
        )
        let publicVenueB = LivePublicDiscoveryVenue(id: "apple_maps:apple-ramen-217", place: publicPlaceB, posts: [publicPostB, publicPostB])

        let publicPlaceC = LivePublicDiscoveryPlace(
            provider: "apple_maps", providerPlaceID: "apple-bar-217",
            name: "Draft Land Taipei", address: "台北市大安區忠孝東路四段248巷2號",
            latitude: 25.0355, longitude: 121.5525, coordinateSystem: "WGS84", category: "bar"
        )
        let publicPostC = LivePublicDiscoveryPost(
            id: "threads:Draft217", platform: "threads",
            sourceURL: "https://www.threads.com/@taipeibar/post/Draft217",
            authorName: "TaipeiBar", authorHandle: "taipeibar", title: "Draft Land cocktails",
            publishedAt: verifiedAt, verifiedAt: verifiedAt, visibility: "public",
            locationEvidence: "reviewed_match",
            cover: LivePublicDiscoveryCover(url: photoC.absoluteString, expiresAt: futureExpiry, permission: "public"),
            place: publicPlaceC, highlightRank: 1, multiVenue: false, publishedOn: nil
        )
        let publicVenueC = LivePublicDiscoveryVenue(id: "apple_maps:apple-bar-217", place: publicPlaceC, posts: [publicPostC])

        let pinA = try XCTUnwrap(LiveMapPlace.saved(savedCafe))
        let pinD = try XCTUnwrap(LiveMapPlace.saved(savedPark))
        let pinB = try XCTUnwrap(LiveMapPlace.discovery(publicVenueB))
        let pinC = try XCTUnwrap(LiveMapPlace.discovery(publicVenueC))
        let allPins = [pinA, pinD, pinB, pinC]
        let allPublicVenues = [publicVenueB, publicVenueC]

        let store = LiveMapPinImageStore(
            remoteImageLoader: { url in imagesByURL[url] },
            mapSafeHydrator: { place in place.id == savedPark.id ? [photoD] : [] },
            lookAroundLoader: { _ in nil }
        )
        let coverMap = LiveInteractiveMapSurface.buildPublicCoverURLByPlaceID(pins: allPins, publicVenues: allPublicVenues, now: now)
        await store.prefetch(pins: allPins, publicCoverURLs: coverMap)
        XCTAssertEqual(allPins.compactMap { store.visual(for: $0) }.count, 4, "All 4 pins (2 saved + 2 publicVenue) must decode photos without tapping")

        // Overview zoom (span = 0.036 > detailLabelMaxLatitudeDelta 0.015 -> showsDetails == false, activePinID == nil)
        let taipeiOverview = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.0450, longitude: 121.5390),
            span: MKCoordinateSpan(latitudeDelta: 0.036, longitudeDelta: 0.036)
        )
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: taipeiOverview.span, isActive: false))

        try await recordComponent("map-pins-photos-without-tap", fullBleed: true) {
            LiveInteractiveMapSurface(
                position: .constant(.region(taipeiOverview)),
                pins: allPins,
                routes: [],
                activePinID: nil,
                friends: [],
                publicVenues: allPublicVenues,
                heatZones: [],
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                pinImageStore: store,
                onSelect: { _ in XCTFail("Rendering must not tap any pin") },
                onCameraSettled: { _, _ in }
            )
            .ignoresSafeArea()
        }
    }

    func testHeatZoneClusterSuppressionAndQuickScopeFilter() throws {
        let spots: [(String, String, Double, Double, PlaceStatus, String?)] = [
            ("醇一拉麵", "台北市大安區市民大道四段123號", 25.0445, 121.5515, .wantToGo, "https://www.threads.com/@tw/post/1"),
            ("永康牛肉麵", "台北市大安區金山南路二段31巷", 25.0328, 121.5290, .visited, "https://www.threads.com/@tw/post/2"),
            ("大安咖啡館", "台北市大安區復興南路二段310號", 25.0332, 121.5294, .wantToGo, "https://www.instagram.com/p/daan3/"),
            ("大安甜點鋪", "台北市大安區永康街14巷", 25.0335, 121.5299, .wantToGo, "https://www.instagram.com/p/daan4/"),
            ("淡水河畔茶屋", "新北市淡水區中正路100號", 25.1680, 121.4410, .visited, nil),
            ("淡水老街豆花", "新北市淡水區中正路108號", 25.1682, 121.4412, .wantToGo, nil)
        ]
        let savedPlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8218-0000000000%02d", idx))!,
                name: s.0, address: s.1, latitude: s.2, longitude: s.3,
                googlePlaceId: nil, category: .food, status: s.4,
                rating: nil, note: nil, sourceUrl: s.5,
                sourcePlatform: s.5 == nil ? .other : .threads,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        let pins = savedPlaces.compactMap(LiveMapPlace.saved)
        let daanOnlyZone = LiveMapHeatZone(
            id: "heat:daan",
            label: "大安區",
            center: CLLocationCoordinate2D(latitude: 25.0332, longitude: 121.5294),
            radiusMeters: 420,
            discussionCount: 3,
            placeCount: 3,
            heatScore: 4.5,
            isSocialBacked: true,
            hotPlaceIDs: Set(pins[1...3].map(\.id))
        )

        // Cluster overlapping Daan heat zone must be suppressed.
        let overlappingCluster = LiveExplorePinGroup(
            pins: Array(pins[1...3]),
            center: CLLocationCoordinate2D(latitude: 25.0332, longitude: 121.5294)
        )
        XCTAssertTrue(LiveMapHeatZoneEngine.shouldSuppressClusterPill(group: overlappingCluster, heatZones: [daanOnlyZone]))

        // Single pin is never suppressed by shouldSuppressClusterPill.
        let singleDaanPin = LiveExplorePinGroup(pins: [pins[1]], center: pins[1].coordinate)
        XCTAssertFalse(LiveMapHeatZoneEngine.shouldSuppressClusterPill(group: singleDaanPin, heatZones: [daanOnlyZone]))

        // Distant cluster (~17km away in Tamsui, disjoint hotPlaceIDs) must remain visible.
        let distantCluster = LiveExplorePinGroup(
            pins: Array(pins[4...5]),
            center: CLLocationCoordinate2D(latitude: 25.1681, longitude: 121.4411)
        )
        XCTAssertFalse(LiveMapHeatZoneEngine.shouldSuppressClusterPill(group: distantCluster, heatZones: [daanOnlyZone]))

        // Quick scope filtering: all / wantToGo / hot.
        XCTAssertEqual(LiveMapQuickScope.all.filter(pins: pins, heatZones: [daanOnlyZone]).count, 6)
        let wantPins = LiveMapQuickScope.wantToGo.filter(pins: pins, heatZones: [daanOnlyZone])
        XCTAssertEqual(wantPins.count, 4)
        XCTAssertTrue(wantPins.allSatisfy { $0.place.status == .wantToGo })

        let hotPins = LiveMapQuickScope.hot.filter(pins: pins, heatZones: [daanOnlyZone])
        XCTAssertEqual(Set(hotPins.map(\.id)), Set(pins[1...3].map(\.id)))
        XCTAssertEqual(LiveMapQuickScope.wantToGo.filterHeatZones([daanOnlyZone], visiblePinIDs: Set(wantPins.map(\.id))).count, 1)
        XCTAssertEqual(LiveMapQuickScope.wantToGo.filterHeatZones([daanOnlyZone], visiblePinIDs: Set([pins[5].id])).count, 0)
    }

    func testTaxiCardModelAndSocialSummaryPrivacyAndNoteNormalization() throws {
        let model = try XCTUnwrap(LivePlaceTaxiCardModel.make(
            name: "  興波咖啡 Simple Kaffa  ",
            address: "100台灣台北市中正區忠孝東路二段27號"
        ))
        XCTAssertEqual(model.name, "興波咖啡 Simple Kaffa")
        XCTAssertEqual(model.address, "台北市中正區忠孝東路2段27號")
        XCTAssertEqual(model.copyableText, "興波咖啡 Simple Kaffa 台北市中正區忠孝東路2段27號")
        XCTAssertNil(LivePlaceTaxiCardModel.make(name: "   ", address: "\n"))

        XCTAssertNil(LivePlaceNotePersistence.normalize("   \n  "))
        XCTAssertEqual(LivePlaceNotePersistence.normalize("  只收現金、必點肉桂捲 "), "只收現金、必點肉桂捲")

        // Private note URLs must NEVER be promoted into LivePlaceSocialSummary.
        var privateNoteOnly = fixtures[0]
        privateNoteOnly.sourceUrl = nil
        privateNoteOnly.note = "https://private.example.invalid/secret-link 必點拿鐵"
        let privatePin = try XCTUnwrap(LiveMapPlace.saved(privateNoteOnly))
        XCTAssertNil(LivePlaceSocialSummary.build(pin: privatePin, publicVenue: nil, language: .traditionalChinese))

        // Public venue + saved sourceUrl produces structured social entries with deduplicated links.
        var socialPlace = fixtures[0]
        socialPlace.sourceUrl = "https://www.threads.com/@taipei_coffee/post/Kaffa01"
        socialPlace.sourcePlatform = .threads
        socialPlace.extractedDishes = ["阿里山手沖", "皺皺蜂蜜蛋糕"]
        socialPlace.recommender = "@taipei_coffee"
        let socialPin = try XCTUnwrap(LiveMapPlace.saved(socialPlace))
        let summary = try XCTUnwrap(LivePlaceSocialSummary.build(pin: socialPin, publicVenue: nil, language: .traditionalChinese))
        XCTAssertEqual(summary.items.count, 1)
        XCTAssertEqual(summary.items[0].platformBadge, "Threads")
        XCTAssertEqual(summary.items[0].author, "@taipei_coffee")
        XCTAssertTrue(summary.items[0].excerpt?.contains("阿里山手沖") == true)
        XCTAssertEqual(summary.items[0].sourceURL?.absoluteString, "https://www.threads.com/@taipei_coffee/post/Kaffa01")
    }

    func testPlaceDetailSocialTaxiAndNoteComponentProof() async throws {
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let verifiedAt = formatter.string(from: now.addingTimeInterval(-3600))

        var place = Place(
            id: UUID(uuidString: "00000000-0000-4000-8218-000000000101")!,
            name: "興波咖啡 Simple Kaffa",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5295,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: "必點阿里山手沖＋皺皺蜂蜜蛋糕，平日早點去不用排隊。",
            sourceUrl: "https://www.threads.com/@taipei_coffee/post/SimpleKaffa01",
            sourcePlatform: .threads,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: ["阿里山手沖", "皺皺蜂蜜蛋糕"],
            priceRange: "$$",
            recommender: "@taipei_coffee",
            googleRating: 4.7,
            googlePriceLevel: 2,
            openingHours: "每日 10:00 – 17:00",
            createdAt: now
        )
        place.businessPhotoUrls = nil
        let pin = try XCTUnwrap(LiveMapPlace.saved(place))

        let publicPlace = LivePublicDiscoveryPlace(
            provider: "apple_maps",
            providerPlaceID: "apple-simple-kaffa-218",
            name: place.name,
            address: place.address,
            latitude: place.latitude,
            longitude: place.longitude,
            coordinateSystem: "WGS84",
            category: "cafe"
        )
        let publicPost = LivePublicDiscoveryPost(
            id: "threads:SimpleKaffa01",
            platform: "threads",
            sourceURL: "https://www.threads.com/@taipei_coffee/post/SimpleKaffa01",
            authorName: "台北咖啡散步",
            authorHandle: "taipei_coffee",
            title: "華山旁邊最強手沖！皺皺半熟蜂蜜蛋糕配淺焙藝伎真的無敵，記得坐吧台看師傅沖煮。",
            publishedAt: verifiedAt,
            verifiedAt: verifiedAt,
            visibility: "public",
            locationEvidence: "reviewed_match",
            cover: nil,
            place: publicPlace,
            highlightRank: 1,
            multiVenue: false,
            publishedOn: "2026-12-01"
        )
        let venue = LivePublicDiscoveryVenue(id: "apple_maps:apple-simple-kaffa-218", place: publicPlace, posts: [publicPost])

        try await recordComponent("place-detail-social-taxi-note", fullBleed: true) {
            LivePlaceDetail(
                pin: pin,
                isSaving: false,
                saveError: nil,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                publicVenue: venue,
                onSave: nil,
                onDirections: { XCTFail("Render must not open directions") },
                onAddToOuting: nil,
                canAddToOuting: false,
                onClose: { XCTFail("Render must not close") },
                onChangeVisitStatus: { _ in },
                onSaveNote: { _ in }
            )
        }

        // Also smoke-render the full-screen Taxi Card sheet itself.
        let taxiModel = try XCTUnwrap(LivePlaceTaxiCardModel.make(name: place.name, address: place.address))
        try await recordComponent("place-detail-taxi-card", fullBleed: true) {
            LivePlaceTaxiCardSheet(model: taxiModel, onClose: {}, onCopyAddress: { _ in })
        }
    }

    func testInlineNotePersistsThroughOwningMapViewModelAndSurvivesVisitStatusToggle() async throws {
        // 1. Source contract: LivePlaceDetail must never bypass the owning MapViewModel by writing
        //    directly to SaveLocalVaultService, and LivePlanningMapRoot must wire onSaveNote -> mapVM.updatePlace.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let detailSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift"),
            encoding: .utf8
        )
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(
            detailSource.contains("SaveLocalVaultService.shared.saveConfirmedPlace"),
            "LivePlaceDetail must persist notes/status through owning callbacks, never bypassing mapVM via SaveLocalVaultService"
        )
        XCTAssertTrue(
            mapRootSource.contains("onSaveNote:") && mapRootSource.contains("try await updatePlaceNote(note, placeID: place.id)"),
            "LivePlanningMapRoot.placeCard must wire onSaveNote through updatePlaceNote"
        )
        XCTAssertTrue(
            mapRootSource.contains("private func updatePlaceNote(") && mapRootSource.contains("try await mapVM.updatePlace(place)"),
            "LivePlanningMapRoot.updatePlaceNote must persist through mapVM.updatePlace"
        )

        // 2. End-to-end owning MapViewModel persistence: editing note via mapVM.updatePlace updates
        //    both in-memory mapVM.places AND the local vault, survives reopening, and survives a
        //    subsequent wantToGo -> visited status toggle without clobbering the note.
        let vaultDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("live-place-note-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let vaultURL = vaultDir.appendingPathComponent("vault.json")
        let vault = SaveLocalVaultService(overrideVaultURL: vaultURL)
        let mapVM = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        var initial = fixtures[0]
        initial.status = .wantToGo
        initial.note = "舊筆記"
        mapVM.places = [initial]
        _ = try vault.saveConfirmedPlace(initial, ownerSubject: nil)

        // Simulate LivePlanningMapRoot.updatePlaceNote -> mapVM.updatePlace
        var noteUpdated = try XCTUnwrap(mapVM.places.first(where: { $0.id == initial.id }))
        noteUpdated.note = LivePlaceNotePersistence.normalize("  必點肉桂捲、只收現金  ")
        try await mapVM.updatePlace(noteUpdated)

        XCTAssertEqual(mapVM.places.first(where: { $0.id == initial.id })?.note, "必點肉桂捲、只收現金")

        // Simulate subsequent LivePlanningMapRoot.updateVisitStatus reading from mapVM.places
        var statusUpdated = try XCTUnwrap(mapVM.places.first(where: { $0.id == initial.id }))
        statusUpdated.status = .visited
        try await mapVM.updatePlace(statusUpdated)

        let finalInMemory = try XCTUnwrap(mapVM.places.first(where: { $0.id == initial.id }))
        XCTAssertEqual(finalInMemory.status, .visited)
        XCTAssertEqual(
            finalInMemory.note,
            "必點肉桂捲、只收現金",
            "Toggling visit status must preserve the note persisted through MapViewModel.updatePlace"
        )
        let vaultRecord = try vault.recentRecords(limit: 25).first(where: { $0.id == initial.id })
        XCTAssertEqual(vaultRecord?.status, .visited)
        XCTAssertEqual(vaultRecord?.sourceText, "必點肉桂捲、只收現金")
    }

    func testLegacyMetadataNoteSplittingRecombiningPropertiesAndUniversalTaxiCopy() throws {
        // 1. Exact Build 218 screenshot payload from 醇一拉麵 總店: pure legacy metadata -> empty personalNote.
        let screenshotLegacyPayload = """
        Source URL: https://www.instagram.com/p/DdIe-3-j9QU/?stkn=abc123
        Venue name: 醇一拉麵 總店
        Highlight
        : 環境明亮乾淨又溫馨
        Highlight: Recommended item: ☀️ 鴨鰹櫛醬油
        """
        let splitPureLegacy = LivePlaceNotePersistence.split(rawNote: screenshotLegacyPayload)
        XCTAssertEqual(splitPureLegacy.personalNote, "")
        XCTAssertEqual(LivePlaceNotePersistence.normalize(splitPureLegacy.personalNote), nil)
        let preservedLegacy = try XCTUnwrap(splitPureLegacy.legacyMetadata)
        XCTAssertTrue(preservedLegacy.contains("Source URL: https://www.instagram.com/p/DdIe-3-j9QU/?stkn=abc123"))
        XCTAssertTrue(preservedLegacy.contains("Venue name: 醇一拉麵 總店"))
        XCTAssertTrue(preservedLegacy.contains(": 環境明亮乾淨又溫馨"))
        XCTAssertTrue(preservedLegacy.contains("Highlight: Recommended item: ☀️ 鴨鰹櫛醬油"))

        // Recombining an edited personal note preserves legacy metadata and round-trips cleanly.
        let editedCombined = try XCTUnwrap(LivePlaceNotePersistence.recombine(
            personalNote: "  必點鴨鰹醬油拉麵，晚上排隊約15分鐘  ",
            preservingLegacyMetadata: preservedLegacy
        ))
        let splitEdited = LivePlaceNotePersistence.split(rawNote: editedCombined)
        XCTAssertEqual(splitEdited.personalNote, "必點鴨鰹醬油拉麵，晚上排隊約15分鐘")
        XCTAssertEqual(splitEdited.legacyMetadata, preservedLegacy)

        // Clearing the personal note still preserves legacy metadata (never destructive).
        let clearedCombined = LivePlaceNotePersistence.recombine(
            personalNote: "   \n ",
            preservingLegacyMetadata: preservedLegacy
        )
        XCTAssertEqual(clearedCombined, preservedLegacy)
        XCTAssertEqual(LivePlaceNotePersistence.split(rawNote: clearedCombined).personalNote, "")

        // Pure user-written note stays 100% untouched with nil legacyMetadata.
        let pureUserNote = "窗邊位置很棒\n只收現金\n記得先預約"
        let splitUser = LivePlaceNotePersistence.split(rawNote: pureUserNote)
        XCTAssertEqual(splitUser.personalNote, pureUserNote)
        XCTAssertNil(splitUser.legacyMetadata)
        XCTAssertEqual(
            LivePlaceNotePersistence.recombine(personalNote: pureUserNote, preservingLegacyMetadata: nil),
            pureUserNote
        )
        XCTAssertNil(LivePlaceNotePersistence.recombine(personalNote: "   ", preservingLegacyMetadata: nil))

        // 2. 100-trial round-trip property across mixed user notes + legacy metadata blocks.
        let userSamples = [
            "",
            "必點招牌乾拌麵",
            "只收現金\n建議11:30前到",
            "Ask for window seat — great pour-over",
            "週末要訂位\n\n停車在旁邊地下室"
        ]
        let legacyBlocks: [String?] = [
            nil,
            screenshotLegacyPayload,
            "Source: Threads\nPlace name: Simple Kaffa\nAddress: 台北市中正區忠孝東路二段27號\nCategory: cafe",
            "Link: https://maps.app.goo.gl/xyz\nMap URL: https://maps.google.com/?q=1\nCoordinates: 25.04,121.55\nHighlights\n：湯頭清爽"
        ]
        for trial in 0..<100 {
            let personal = userSamples[trial % userSamples.count]
            let legacy = legacyBlocks[(trial / userSamples.count) % legacyBlocks.count]
            let combined = LivePlaceNotePersistence.recombine(
                personalNote: personal,
                preservingLegacyMetadata: legacy
            )
            let roundTripped = LivePlaceNotePersistence.split(rawNote: combined)
            XCTAssertEqual(
                roundTripped.personalNote,
                LivePlaceNotePersistence.normalize(personal) ?? "",
                "Trial \(trial): personal note must round-trip cleanly"
            )
            XCTAssertEqual(
                roundTripped.legacyMetadata,
                LivePlaceNotePersistence.normalize(legacy),
                "Trial \(trial): legacy metadata must be preserved across edits"
            )
        }

        // 3. Source contracts: opaque white nav bar (no .toolbarBackground(.hidden)) & universal Taxi Card copy label.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let detailSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(
            detailSource.contains(".toolbarBackground(.hidden, for: .navigationBar)"),
            "LivePlaceDetail must use an opaque white navigation bar so iOS 26 toolbar pills never overlap content"
        )
        XCTAssertTrue(
            detailSource.contains(".toolbarBackground(.visible, for: .navigationBar)")
                && detailSource.contains(".toolbarBackground(EditsPalette.canvas, for: .navigationBar)")
        )
        XCTAssertFalse(detailSource.contains("滴滴"))
        XCTAssertFalse(detailSource.contains("Didi"))
        XCTAssertTrue(detailSource.contains("copy(\"Copy address\", \"複製地址\", \"复制地址\", \"住所をコピー\", \"주소 복사\")"))
        XCTAssertTrue(detailSource.contains("copy(\"Copied\", \"已複製\", \"已复制\", \"コピー済み\", \"복사됨\")"))
    }

    func testPlaceDetailCleanPrivateNoteComponentProof() async throws {
        let now = Date()
        let legacyRawNote = """
        Source URL: https://www.instagram.com/p/DdIe-3-j9QU/?stkn=fixture
        Venue name: 醇一拉麵 總店
        Highlight
        : 環境明亮乾淨又溫馨
        Highlight: Recommended item: ☀️ 鴨鰹櫛醬油
        """
        var place = Place(
            id: UUID(uuidString: "00000000-0000-4000-8219-000000000101")!,
            name: "醇一拉麵 總店",
            address: "台北市大安區市民大道四段123號",
            latitude: 25.0445,
            longitude: 121.5515,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: legacyRawNote,
            sourceUrl: "https://www.instagram.com/p/DdIe-3-j9QU/",
            sourcePlatform: .instagram,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: ["鴨鰹櫛醬油拉麵", "鹽味雞白湯"],
            priceRange: "$$",
            recommender: "@taipei_ramen",
            googleRating: 4.5,
            googlePriceLevel: 2,
            openingHours: "每日 11:30 – 21:00",
            createdAt: now
        )
        place.businessPhotoUrls = nil
        let pin = try XCTUnwrap(LiveMapPlace.saved(place))
        var saveNoteCalls = 0

        try await recordComponent("place-detail-clean-private-note", fullBleed: true) {
            LivePlaceDetail(
                pin: pin,
                isSaving: false,
                saveError: nil,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                onSave: nil,
                onDirections: { XCTFail("Render must not open directions") },
                onAddToOuting: nil,
                canAddToOuting: false,
                onClose: { XCTFail("Render must not close") },
                onChangeVisitStatus: { _ in },
                onSaveNote: { _ in
                    saveNoteCalls += 1
                }
            )
        }
        XCTAssertEqual(saveNoteCalls, 0, "Opening and closing a legacy-metadata place without editing must not fire spurious saves")
    }

    func testPlaceDetailGuideAndPersonalNoteStripAllScreenshotDebugDumpsAndRoundTrip() throws {
        // Exact raw note dumps captured from the 3 user screenshots.
        let screenshot1Dump = """
        Address clue: 臺北市中正區金山南路一段8號
        Category clue: Evidence tier: likely
        Category clue: Evidence tier: weakCandidate
        Location clue: 臺北市中正區金山南路一段8號
        Analysis pipeline: collected metadata/caption/OCR anchors, scored candidate evidence, and kept unresolved fields for review
        Evidence tier: likely
        Google Places refined match: 鮑福記鮑魚雞湯火鍋
        Google Places address: 100023台灣臺北市中正區金山南路一段8號
        Google Places coordinates: 25.0423534, 121.5292885
        """
        let screenshot2Dump = """
        Category clue: Evidence tier: likely
        Address clue: 台北市大安區杭州南路二段61巷39號
        Category clue: Evidence tier: weakCandidate
        Location clue: 台北市大安區杭州南路二段61巷39號
        Location clue: 東門
        Analysis pipeline: collected metadata/caption/OCR anchors, scored candidate evidence, and kept unresolved fields for review
        Evidence tier: likely
        Google Places refined match: 芙香家鐵鍋鬆餅
        Google Places address: 106台灣臺北市大安區錦泰里杭州南路二段61巷39號
        Google Places coordinates: 25.0300718, 121.5245422
        """
        let screenshot3Dump = """
        Google Places result
        Coordinate system: WGS84
        Search: 雞 soup
        Distance: 4.3 km away
        Price: $$
        Hours: 星期一: 11:30 – 14:00, 17:30 – 20:00
        External reviews: 262
        """

        let forbiddenMarkers = [
            "Address clue:", "Category clue:", "Location clue:",
            "Analysis pipeline:", "Evidence tier:",
            "Google Places refined match:", "Google Places address:", "Google Places coordinates:",
            "Google Places result", "Coordinate system:", "Search:", "Distance:", "External reviews:"
        ]

        // 1. All 3 screenshot dumps produce empty personalNote, nil guideSummary, and nil durable legacy metadata.
        for (index, dump) in [screenshot1Dump, screenshot2Dump, screenshot3Dump].enumerated() {
            let split = LivePlaceNotePersistence.split(rawNote: dump)
            XCTAssertEqual(split.personalNote, "", "Screenshot \(index + 1) dump must never appear in personalNote")
            XCTAssertNil(
                LivePlaceNotePersistence.durableLegacyGuideMetadata(from: split.legacyMetadata),
                "Screenshot \(index + 1) raw debug dump must be stripped when saving edits"
            )
            var place = fixtures[0]
            place.note = dump
            place.placeHighlights = nil
            place.recommendedItems = nil
            place.extractedDishes = nil
            place.vibeTags = nil
            place.accessNotes = nil
            XCTAssertNil(LivePlaceGuideSummary.build(place: place), "Screenshot \(index + 1) dump must never become Guide content")
            XCTAssertNil(ShareRoutePayloadSanitizer.publicNote(dump), "Screenshot \(index + 1) dump must never leak in public share notes")
        }

        // Screenshot 3 legacy Hours: line is cleanly recovered for infoCard instead of personalNote.
        XCTAssertEqual(
            LivePlaceNotePersistence.legacyOpeningHours(from: screenshot3Dump),
            "星期一: 11:30 – 14:00, 17:30 – 20:00"
        )

        // 2. Imported bare source URLs (matching place.sourceUrl) and SavvyMemory/1 envelopes (valid or corrupt)
        // never leak into personalNote, while standalone user-typed URLs stay preserved.
        XCTAssertEqual(
            LivePlaceNotePersistence.split(
                rawNote: "https://www.instagram.com/p/abc123/",
                sourceURL: "https://www.instagram.com/p/abc123/"
            ).personalNote,
            ""
        )
        XCTAssertEqual(
            LivePlaceNotePersistence.split(
                rawNote: "https://maps.google.com/?q=Chicken+Soup",
                sourceURL: "https://maps.google.com/?q=Chicken+Soup"
            ).personalNote,
            ""
        )
        XCTAssertEqual(
            LivePlaceNotePersistence.split(
                rawNote: "https://inline.app/booking/chicken-soup",
                sourceURL: "https://www.instagram.com/p/abc123/"
            ).personalNote,
            "https://inline.app/booking/chicken-soup"
        )
        XCTAssertEqual(
            LivePlaceNotePersistence.split(rawNote: "SavvyMemory/1\n{\"v\":1,\"note\":\"記得先訂位\"}").personalNote,
            "記得先訂位"
        )
        XCTAssertEqual(
            LivePlaceNotePersistence.split(rawNote: "SavvyMemory/1\nnot-valid-json").personalNote,
            ""
        )

        // 3. Mixed legacy debug dump + legacy Guide lines + real user personal note separate cleanly.
        let mixedRawNote = """
        跟朋友週五晚上去吃，記得先訂包廂

        \(screenshot1Dump)
        Highlight
        : 湯頭濃郁帶鮑魚鮮味
        Highlight: Recommended item: 鮑魚雞湯火鍋
        Access: 忠孝新生站步行 6 分鐘
        Vibe: 適合聚餐
        """
        var richPlace = fixtures[0]
        richPlace.name = "鮑福記鮑魚雞湯火鍋"
        richPlace.address = "台北市中正區金山南路1段8號"
        richPlace.note = mixedRawNote
        richPlace.placeHighlights = ["Evidence tier: likely", "鮑魚新鮮彈牙"]
        richPlace.recommendedItems = [RecommendedItem(name: "手工花枝漿", price: nil)]
        richPlace.vibeTags = nil
        richPlace.accessNotes = nil

        let mixedSplit = LivePlaceNotePersistence.split(rawNote: mixedRawNote)
        XCTAssertEqual(mixedSplit.personalNote, "跟朋友週五晚上去吃，記得先訂包廂")

        let guide = try XCTUnwrap(LivePlaceGuideSummary.build(place: richPlace))
        XCTAssertEqual(guide.mustOrder, ["手工花枝漿", "鮑魚雞湯火鍋"])
        XCTAssertEqual(guide.highlights, ["鮑魚新鮮彈牙", "湯頭濃郁帶鮑魚鮮味"])
        XCTAssertEqual(guide.tips, ["忠孝新生站步行 6 分鐘", "適合聚餐"])

        // Saving an edit strips raw debug dumps while keeping real user personal note and legacy Guide lines.
        let cleanedLegacy = LivePlaceNotePersistence.durableLegacyGuideMetadata(from: mixedSplit.legacyMetadata)
        let savedCombined = try XCTUnwrap(LivePlaceNotePersistence.recombine(
            personalNote: "改約週六中午，四人桌",
            preservingLegacyMetadata: cleanedLegacy
        ))
        for marker in forbiddenMarkers {
            XCTAssertFalse(savedCombined.contains(marker), "Saved note must strip internal debug marker \(marker)")
        }
        let afterEditSplit = LivePlaceNotePersistence.split(rawNote: savedCombined)
        XCTAssertEqual(afterEditSplit.personalNote, "改約週六中午，四人桌")
        richPlace.note = savedCombined
        let guideAfterEdit = try XCTUnwrap(LivePlaceGuideSummary.build(place: richPlace))
        XCTAssertEqual(guideAfterEdit.mustOrder, ["手工花枝漿", "鮑魚雞湯火鍋"])
        XCTAssertEqual(guideAfterEdit.highlights, ["鮑魚新鮮彈牙", "湯頭濃郁帶鮑魚鮮味"])
        XCTAssertEqual(guideAfterEdit.tips, ["忠孝新生站步行 6 分鐘", "適合聚餐"])

        // 4. 100-trial property test: debug metadata never leaks into personalNote or Guide across all permutations.
        let userNotes = [
            "",
            "只收現金",
            "週末要排隊\n建議 11:30 前到",
            "Ask for the window seat",
            "官網菜單 https://example.com/menu 很方便"
        ]
        let debugBlocks = [screenshot1Dump, screenshot2Dump, screenshot3Dump]
        let guideBlocks = [
            "",
            "Highlight: 湯頭清爽不油膩\nAccess: 捷運東門站步行 5 分鐘",
            "Highlight: Recommended item: 鐵鍋鬆餅\nVibe: 復古老宅"
        ]
        for trial in 0..<100 {
            let userNote = userNotes[trial % userNotes.count]
            let debugBlock = debugBlocks[(trial / userNotes.count) % debugBlocks.count]
            let guideBlock = guideBlocks[(trial / (userNotes.count * debugBlocks.count)) % guideBlocks.count]
            let assembled = [userNote, debugBlock, guideBlock]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")

            let split = LivePlaceNotePersistence.split(rawNote: assembled)
            XCTAssertEqual(split.personalNote, userNote, "Trial \(trial): personal note must preserve only user text")

            var trialPlace = fixtures[0]
            trialPlace.note = assembled
            trialPlace.placeHighlights = [debugBlock.components(separatedBy: "\n").first ?? ""]
            trialPlace.recommendedItems = nil
            trialPlace.extractedDishes = nil
            trialPlace.vibeTags = nil
            trialPlace.accessNotes = nil

            let trialGuide = LivePlaceGuideSummary.build(place: trialPlace)
            let allVisibleText = ([split.personalNote]
                + (trialGuide?.mustOrder ?? [])
                + (trialGuide?.highlights ?? [])
                + (trialGuide?.tips ?? [])).joined(separator: "\n")

            for marker in forbiddenMarkers {
                XCTAssertFalse(
                    allVisibleText.contains(marker),
                    "Trial \(trial): debug marker '\(marker)' leaked into Guide or Personal Note"
                )
            }
        }
    }

    func testPlaceDetailPreserveUserURLsAndMigrateLegacyOpeningHours() async throws {
        // 1. Concrete counterexamples for P2 #1: user-typed standalone URLs survive split & edit saves,
        //    while genuine imported source URLs (`Source URL:`, standalone `Source URL` header, or exact
        //    `place.sourceUrl` duplicate) are cleanly separated.
        let importedSourceURL = "https://www.instagram.com/p/DdIe-3-j9QU/"
        let bookingURL = "https://inline.app/booking/chunyi-ramen"
        let menuURL = "https://example.com/menu.pdf"

        // Standalone booking URL with nil sourceUrl or distinct sourceUrl stays in personalNote.
        for sourceURL in [nil, importedSourceURL] as [String?] {
            let splitSingle = LivePlaceNotePersistence.split(rawNote: bookingURL, sourceURL: sourceURL)
            XCTAssertEqual(splitSingle.personalNote, bookingURL)
            XCTAssertNil(splitSingle.legacyMetadata)
        }

        // Duplicate bare sourceUrl (case/trailing-slash normalized) is classified as legacy metadata,
        // while a sibling user booking URL on the next line stays in personalNote.
        let mixedURLNote = """
        HTTPS://WWW.INSTAGRAM.COM/p/DdIe-3-j9QU
        訂位連結
        \(bookingURL)
        \(menuURL)
        """
        let mixedURLSplit = LivePlaceNotePersistence.split(rawNote: mixedURLNote, sourceURL: importedSourceURL)
        XCTAssertEqual(mixedURLSplit.personalNote, "訂位連結\n\(bookingURL)\n\(menuURL)")
        XCTAssertEqual(mixedURLSplit.legacyMetadata, "HTTPS://WWW.INSTAGRAM.COM/p/DdIe-3-j9QU")

        // Standalone `Source URL` header pulls ONLY the immediately following bare URL, not subsequent user URLs.
        let headerAndUserURL = """
        Source URL
        \(importedSourceURL)
        \(bookingURL)
        """
        let headerSplit = LivePlaceNotePersistence.split(rawNote: headerAndUserURL, sourceURL: nil)
        XCTAssertEqual(headerSplit.personalNote, bookingURL)
        XCTAssertEqual(headerSplit.legacyMetadata, "Source URL\n\(importedSourceURL)")

        // Blank line terminates standalone header / Hours: block, and hyphenated user bullets are never
        // mistaken for wrapped opening-hours continuations.
        let hoursAndUserBullet = """
        Hours: 星期一: 11:30 – 14:00
        - 記得帶現金
        \(bookingURL)
        """
        let bulletSplit = LivePlaceNotePersistence.split(rawNote: hoursAndUserBullet, sourceURL: importedSourceURL)
        XCTAssertEqual(bulletSplit.personalNote, "- 記得帶現金\n\(bookingURL)")
        XCTAssertEqual(LivePlaceNotePersistence.legacyOpeningHours(from: hoursAndUserBullet), "星期一: 11:30 – 14:00")

        // 2. Concrete counterexamples for P2 #2: multi-line / wrapped / envelope legacy `Hours:` recovery
        //    and non-destructive migration across BOTH `onUpdatePlace` and `onSaveNote`-only paths.
        let multiLineHoursNote = """
        Google Places result
        Coordinate system: WGS84
        Hours: 星期一: 11:30
        – 14:00, 17:30 – 20:00
        星期二: 11:30 – 14:00, 17:30 – 20:00
        星期三: 休息
        External reviews: 262
        Highlight: 湯頭濃郁
        """
        let expectedMultiLineHours = "星期一: 11:30 – 14:00, 17:30 – 20:00\n星期二: 11:30 – 14:00, 17:30 – 20:00\n星期三: 休息"
        XCTAssertEqual(LivePlaceNotePersistence.legacyOpeningHours(from: multiLineHoursNote), expectedMultiLineHours)

        let emptyHeaderHours = "Hours:\nMonday: 09:00 – 18:00\nTuesday: 09:00 – 18:00"
        XCTAssertEqual(
            LivePlaceNotePersistence.legacyOpeningHours(from: emptyHeaderHours),
            "Monday: 09:00 – 18:00\nTuesday: 09:00 – 18:00"
        )

        let envelopeWithHoursAndURL = "SavvyMemory/1\n{\"v\":1,\"note\":\"\(bookingURL)\\nHours: 每日 11:00 – 21:00\"}"
        XCTAssertEqual(LivePlaceNotePersistence.legacyOpeningHours(from: envelopeWithHoursAndURL), "每日 11:00 – 21:00")
        XCTAssertEqual(LivePlaceNotePersistence.split(rawNote: envelopeWithHoursAndURL).personalNote, bookingURL)

        // Path A: Full-place edit (`LiveSavedPlaceEditorSheet` / `onUpdatePlace`) migrates legacy Hours
        // into `place.openingHours` before stripping debug metadata, even on unrelated name/address edits.
        var legacyPlace = fixtures[0]
        legacyPlace.openingHours = nil
        legacyPlace.sourceUrl = importedSourceURL
        legacyPlace.note = multiLineHoursNote
        XCTAssertTrue(LivePlaceNotePersistence.needsOpeningHoursMigration(for: legacyPlace))
        XCTAssertEqual(LivePlaceNotePersistence.effectiveOpeningHours(for: legacyPlace), expectedMultiLineHours)

        let initialSplit = LivePlaceNotePersistence.split(rawNote: legacyPlace.note, sourceURL: legacyPlace.sourceUrl)
        let migratedPlace = LivePlaceNotePersistence.applyingPersistedEdit(
            to: legacyPlace,
            name: "更新後的店名",
            personalNote: "訂位連結\n\(bookingURL)",
            preservedLegacyMetadata: initialSplit.legacyMetadata
        )
        XCTAssertEqual(migratedPlace.name, "更新後的店名")
        XCTAssertEqual(migratedPlace.openingHours, expectedMultiLineHours)
        XCTAssertFalse(LivePlaceNotePersistence.needsOpeningHoursMigration(for: migratedPlace))
        XCTAssertEqual(LivePlaceNotePersistence.effectiveOpeningHours(for: migratedPlace), expectedMultiLineHours)
        XCTAssertFalse((migratedPlace.note ?? "").contains("Hours:"), "Migrated note must strip legacy Hours: dump")
        XCTAssertFalse((migratedPlace.note ?? "").contains("Google Places result"))
        XCTAssertEqual(
            LivePlaceNotePersistence.split(rawNote: migratedPlace.note, sourceURL: migratedPlace.sourceUrl).personalNote,
            "訂位連結\n\(bookingURL)"
        )
        XCTAssertTrue((migratedPlace.note ?? "").contains("Highlight: 湯頭濃郁"))

        // Repeated edit idempotency on migrated place.
        let secondSplit = LivePlaceNotePersistence.split(rawNote: migratedPlace.note, sourceURL: migratedPlace.sourceUrl)
        let migratedAgain = LivePlaceNotePersistence.applyingPersistedEdit(
            to: migratedPlace,
            personalNote: secondSplit.personalNote,
            preservedLegacyMetadata: secondSplit.legacyMetadata
        )
        XCTAssertEqual(migratedAgain.openingHours, migratedPlace.openingHours)
        XCTAssertEqual(migratedAgain.note, migratedPlace.note)

        // Pre-existing structured openingHours must NEVER be overwritten by legacy `Hours:` in note.
        var alreadyStructured = legacyPlace
        alreadyStructured.openingHours = "每日 10:00 – 22:00"
        XCTAssertFalse(LivePlaceNotePersistence.needsOpeningHoursMigration(for: alreadyStructured))
        let structuredAfterEdit = LivePlaceNotePersistence.applyingPersistedEdit(
            to: alreadyStructured,
            personalNote: bookingURL,
            preservedLegacyMetadata: initialSplit.legacyMetadata
        )
        XCTAssertEqual(structuredAfterEdit.openingHours, "每日 10:00 – 22:00")
        XCTAssertFalse((structuredAfterEdit.note ?? "").contains("Hours:"))

        // Whitespace-only openingHours still triggers migration.
        var whitespaceHoursPlace = legacyPlace
        whitespaceHoursPlace.openingHours = "   \n  "
        XCTAssertTrue(LivePlaceNotePersistence.needsOpeningHoursMigration(for: whitespaceHoursPlace))
        let whitespaceMigrated = LivePlaceNotePersistence.applyingPersistedEdit(
            to: whitespaceHoursPlace,
            personalNote: bookingURL,
            preservedLegacyMetadata: initialSplit.legacyMetadata
        )
        XCTAssertEqual(whitespaceMigrated.openingHours, expectedMultiLineHours)

        // Path B: `onSaveNote`-only path (`canMigrateOpeningHours == false`) strips debug dumps
        // while retaining `Hours:` in `note` so opening hours are NEVER lost across repeated edits.
        var noteOnlyPlace = legacyPlace
        for editIndex in 0..<3 {
            let split = LivePlaceNotePersistence.split(rawNote: noteOnlyPlace.note, sourceURL: noteOnlyPlace.sourceUrl)
            let nextPersonal = editIndex == 0 ? "先訂位\n\(bookingURL)" : split.personalNote
            let persisted = LivePlaceNotePersistence.persistedNote(
                personalNote: nextPersonal,
                preservedLegacyMetadata: split.legacyMetadata,
                place: noteOnlyPlace,
                canMigrateOpeningHours: false
            )
            noteOnlyPlace.note = persisted
            XCTAssertNil(noteOnlyPlace.openingHours)
            XCTAssertEqual(
                LivePlaceNotePersistence.effectiveOpeningHours(for: noteOnlyPlace),
                expectedMultiLineHours,
                "onSaveNote-only edit \(editIndex) must never lose legacy opening hours"
            )
            XCTAssertEqual(
                LivePlaceNotePersistence.split(rawNote: noteOnlyPlace.note, sourceURL: noteOnlyPlace.sourceUrl).personalNote,
                "先訂位\n\(bookingURL)"
            )
            XCTAssertFalse((noteOnlyPlace.note ?? "").contains("Google Places result"))
            XCTAssertFalse((noteOnlyPlace.note ?? "").contains("External reviews:"))
            XCTAssertTrue((noteOnlyPlace.note ?? "").contains("Highlight: 湯頭濃郁"))
        }

        // 3. End-to-end MapViewModel persistence: migrated openingHours and user booking URL survive
        //    updatePlace and a subsequent visit-status toggle.
        let vaultDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("live-place-p2-migrate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultDir) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultDir.appendingPathComponent("vault.json"))
        let mapVM = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)
        mapVM.places = [legacyPlace]
        _ = try vault.saveConfirmedPlace(legacyPlace, ownerSubject: nil)

        try await mapVM.updatePlace(migratedPlace)
        var toggled = try XCTUnwrap(mapVM.places.first(where: { $0.id == legacyPlace.id }))
        toggled.status = .visited
        try await mapVM.updatePlace(toggled)

        let persistedInVM = try XCTUnwrap(mapVM.places.first(where: { $0.id == legacyPlace.id }))
        XCTAssertEqual(persistedInVM.openingHours, expectedMultiLineHours)
        XCTAssertEqual(
            LivePlaceNotePersistence.split(rawNote: persistedInVM.note, sourceURL: persistedInVM.sourceUrl).personalNote,
            "訂位連結\n\(bookingURL)"
        )

        // 4. 120-trial parameterized property test across user URLs, source URLs, opening hours modes,
        //    both persistence paths (`onUpdatePlace` vs `onSaveNote`-only), and repeated edit idempotency.
        let userPersonalSamples = [
            bookingURL,
            "訂位連結\n\(bookingURL)",
            "菜單 \(menuURL)\n\(bookingURL)\n- 只收現金",
            "https://maps.app.goo.gl/nearby-parking-lot",
            ""
        ]
        let sourceURLSamples: [String?] = [
            nil,
            importedSourceURL,
            "https://www.threads.net/@taipei_food/post/xyz"
        ]
        let hoursFixtures: [(noteBlock: String, expectedHours: String?)] = [
            ("Google Places result\nHours: 星期一: 11:30 – 14:00\nExternal reviews: 98", "星期一: 11:30 – 14:00"),
            (multiLineHoursNote, expectedMultiLineHours),
            ("Google Places result\nDistance: 1.2 km away\nHighlight: 復古裝潢", nil)
        ]
        let structuredHoursSamples: [String?] = [nil, "   ", "每日 12:00 – 21:00"]

        for trial in 0..<120 {
            let userPersonal = userPersonalSamples[trial % userPersonalSamples.count]
            let sourceURL = sourceURLSamples[(trial / userPersonalSamples.count) % sourceURLSamples.count]
            let hoursFixture = hoursFixtures[(trial / (userPersonalSamples.count * sourceURLSamples.count)) % hoursFixtures.count]
            let existingHours = structuredHoursSamples[(trial / 45) % structuredHoursSamples.count]
            let canMigrate = (trial % 2 == 0)

            var assembledParts: [String] = []
            if !userPersonal.isEmpty { assembledParts.append(userPersonal) }
            if let sourceURL { assembledParts.append(sourceURL) }
            assembledParts.append(hoursFixture.noteBlock)

            var place = fixtures[0]
            place.sourceUrl = sourceURL
            place.openingHours = existingHours
            place.note = assembledParts.joined(separator: "\n")

            let expectedBeforeHours = LivePlaceNotePersistence.normalize(existingHours) ?? hoursFixture.expectedHours
            XCTAssertEqual(
                LivePlaceNotePersistence.effectiveOpeningHours(for: place),
                expectedBeforeHours,
                "Trial \(trial): effectiveOpeningHours mismatch before edit"
            )

            let splitBefore = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl)
            XCTAssertEqual(
                splitBefore.personalNote,
                userPersonal,
                "Trial \(trial): user personal note (including standalone URLs) must survive split"
            )

            let afterFirstEdit: Place
            if canMigrate {
                afterFirstEdit = LivePlaceNotePersistence.applyingPersistedEdit(
                    to: place,
                    personalNote: splitBefore.personalNote,
                    preservedLegacyMetadata: splitBefore.legacyMetadata
                )
            } else {
                var copy = place
                copy.note = LivePlaceNotePersistence.persistedNote(
                    personalNote: splitBefore.personalNote,
                    preservedLegacyMetadata: splitBefore.legacyMetadata,
                    place: place,
                    canMigrateOpeningHours: false
                )
                afterFirstEdit = copy
            }

            // Invariant 1: Effective opening hours are NEVER lost across any edit path.
            XCTAssertEqual(
                LivePlaceNotePersistence.effectiveOpeningHours(for: afterFirstEdit),
                expectedBeforeHours,
                "Trial \(trial): opening hours lost after edit (canMigrate=\(canMigrate))"
            )
            // Invariant 2: Standalone user URLs and personal text round-trip faithfully.
            let splitAfter = LivePlaceNotePersistence.split(rawNote: afterFirstEdit.note, sourceURL: afterFirstEdit.sourceUrl)
            XCTAssertEqual(
                splitAfter.personalNote,
                userPersonal,
                "Trial \(trial): personal note lost after edit"
            )
            // Invariant 3: Raw provider debug dumps never survive edit saves.
            XCTAssertFalse((afterFirstEdit.note ?? "").contains("Google Places result"), "Trial \(trial)")
            XCTAssertFalse((afterFirstEdit.note ?? "").contains("External reviews:"), "Trial \(trial)")
            // Invariant 4: Second edit is strictly idempotent.
            let afterSecondEdit: Place
            if canMigrate {
                afterSecondEdit = LivePlaceNotePersistence.applyingPersistedEdit(
                    to: afterFirstEdit,
                    personalNote: splitAfter.personalNote,
                    preservedLegacyMetadata: splitAfter.legacyMetadata
                )
            } else {
                var copy = afterFirstEdit
                copy.note = LivePlaceNotePersistence.persistedNote(
                    personalNote: splitAfter.personalNote,
                    preservedLegacyMetadata: splitAfter.legacyMetadata,
                    place: afterFirstEdit,
                    canMigrateOpeningHours: false
                )
                afterSecondEdit = copy
            }
            XCTAssertEqual(afterSecondEdit.openingHours, afterFirstEdit.openingHours, "Trial \(trial): openingHours idempotency")
            XCTAssertEqual(afterSecondEdit.note, afterFirstEdit.note, "Trial \(trial): note idempotency")
        }
    }

    func testPlaceDetailShortShareLinkResolutionCanonicalizationAndShareExtensionEditsTheme() async throws {
        // 1. Short link resolution rewrites legacy sav-e-app.vercel.app host to savvy.jeezlabs.io and caches per place.
        let cache = LivePlaceShortLinkCache()
        var mintCalls = 0
        let place = fixtures[0]
        let resolvedFirst = await LivePlaceShortLinkResolver.resolve(
            for: place,
            isSaved: true,
            cache: cache,
            creator: { payload, sourceID in
                mintCalls += 1
                XCTAssertEqual(payload.name, place.name)
                XCTAssertEqual(sourceID, place.id)
                return URL(string: "https://sav-e-app.vercel.app/p/AbC123_x")!
            }
        )
        let firstURL = try XCTUnwrap(resolvedFirst)
        XCTAssertEqual(firstURL.absoluteString, "https://savvy.jeezlabs.io/p/AbC123_x")
        XCTAssertEqual(SharedPlaceData.shortCode(from: firstURL), "AbC123_x")
        XCTAssertEqual(mintCalls, 1)

        // Second call hits cache without duplicate backend mint.
        let resolvedSecond = await LivePlaceShortLinkResolver.resolve(
            for: place,
            isSaved: true,
            cache: cache,
            creator: { _, _ in
                mintCalls += 1
                return URL(string: "https://savvy.jeezlabs.io/p/ShouldNotMint")!
            }
        )
        let secondURL = try XCTUnwrap(resolvedSecond)
        XCTAssertEqual(secondURL, firstURL)
        XCTAssertEqual(mintCalls, 1)

        // 2. Offline / error fallback returns canonical savvy.jeezlabs.io URL without crashing.
        let otherPlace = fixtures[1]
        let resolvedFallback = await LivePlaceShortLinkResolver.resolve(
            for: otherPlace,
            isSaved: false,
            cache: cache,
            creator: { _, sourceID in
                XCTAssertNil(sourceID)
                throw URLError(.notConnectedToInternet)
            }
        )
        let fallbackURL = try XCTUnwrap(resolvedFallback)
        XCTAssertEqual(fallbackURL.host?.lowercased(), "savvy.jeezlabs.io")
        XCTAssertNil(cache.cachedURL(for: otherPlace.id), "Fallback base64 URL must not be cached as a minted short link")

        // 3. Share Extension Edits monochrome light contract & zero legacy doodle tokens.
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shareSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-EShareExtension/ShareViewController.swift"),
            encoding: .utf8
        )
        for editsToken in ["FFFFFF", "F2F2F5", "E5E5EA", "111111", "6E6E73", "FADCE8", "4946C7"] {
            XCTAssertTrue(shareSource.contains(editsToken), "Share Extension must define Edits token \(editsToken)")
        }
        for legacyToken in ["FDF8F3", "F26B4A", "B5E3F5", "D6E8C4", "F0CFA1", "2E2117", "Savvy ✨"] {
            XCTAssertFalse(shareSource.contains(legacyToken), "Share Extension must not retain legacy doodle token \(legacyToken)")
        }
        XCTAssertTrue(shareSource.contains("ShareDisplayHost.compactHost"))
        XCTAssertTrue(shareSource.contains("ShareBrandWordmarkPill"))
    }

    func testBuild220OnboardingSignInAndPaywallComponentProofs() async throws {
        // 1. Cutout Editorial Onboarding (warm ivory #F7F5F0 + real bundled venue photo stickers)
        try await recordComponent("onboarding-cutout-v2", fullBleed: true) {
            OnboardingView(isReplay: false, showsProPreviewOption: false, onComplete: {})
        }

        // 2. Cutout Editorial Sign-In (seamless warm ivory twin + anchored white card + expandable Email)
        try await recordComponent("signin-cutout", fullBleed: true) {
            SignInView()
                .environmentObject(PrivyAuthService.shared)
        }

        // 3. Edits Monochrome Light Paywall (loaded StoreKit 2 preview with Annual + Monthly plans)
        try await recordComponent("paywall-edits-v2", fullBleed: true) {
            SavvyPaywallView(
                trigger: .onboardingOffer,
                storeClient: SavvyPaywallPreviewClient.loaded
            )
        }
    }

    func testMapHeatZonesCleanComponentProof() async throws {
        let spots: [(String, String, Double, Double, PlaceCategory, PlaceStatus)] = [
            ("醇一拉麵 總店", "台北市大安區市民大道四段123號", 25.0445, 121.5515, .food, .wantToGo),
            ("永康牛肉麵", "台北市大安區金山南路二段31巷", 25.0328, 121.5290, .food, .visited),
            ("Rufous Coffee", "台北市大安區復興南路二段339號", 25.0258, 121.5435, .cafe, .wantToGo),
            ("大安咖啡館", "台北市大安區復興南路二段310號", 25.0270, 121.5438, .cafe, .wantToGo),
            ("大安甜點鋪", "台北市大安區永康街14巷", 25.0334, 121.5298, .cafe, .wantToGo),
            ("中山赤峰咖啡", "台北市中山區赤峰街17巷", 25.0545, 121.5200, .cafe, .wantToGo),
            ("中山拉麵", "台北市中山區中山北路二段20巷", 25.0536, 121.5218, .food, .visited),
            ("中山書店", "台北市中山區南京西路25巷", 25.0530, 121.5208, .shopping, .wantToGo),
            ("信義微風餐酒", "台北市信義區松壽路11號", 25.0362, 121.5673, .bar, .wantToGo),
            ("Onns Shisha Bar", "台北市信義區忠孝東路四段553巷", 25.0418, 121.5635, .bar, .wantToGo),
            ("信義威秀咖啡", "台北市信義區松壽路20號", 25.0358, 121.5670, .cafe, .visited)
        ]
        let savedPlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8218-0000000002%02d", idx))!,
                name: s.0, address: s.1, latitude: s.2, longitude: s.3,
                googlePlaceId: nil, category: s.4, status: s.5,
                rating: nil, note: nil,
                sourceUrl: "https://www.threads.com/@taipei/post/\(idx)",
                sourcePlatform: idx.isMultiple(of: 2) ? .threads : .instagram,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        let pins = savedPlaces.compactMap(LiveMapPlace.saved)
        let zones = LiveMapHeatZoneEngine.compute(discoveryVenues: [], savedPlaces: savedPlaces)
        XCTAssertGreaterThanOrEqual(zones.count, 3)

        let taipeiOverview = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.0420, longitude: 121.5450),
            span: MKCoordinateSpan(latitudeDelta: 0.082, longitudeDelta: 0.082)
        )
        let rawGroups = LiveExplorePinGroup.group(pins, span: LiveInteractiveMapSurface.clusteringSpan(for: taipeiOverview.span))
        let suppressedCount = rawGroups.filter { LiveMapHeatZoneEngine.shouldSuppressClusterPill(group: $0, heatZones: zones) }.count
        XCTAssertGreaterThan(suppressedCount, 0, "Overlapping cluster pills under active heat zones must be suppressed")

        try await recordComponent("map-heat-zones-clean", fullBleed: true) {
            LiveInteractiveMapSurface(
                position: .constant(.region(taipeiOverview)),
                pins: pins,
                routes: [],
                activePinID: nil,
                friends: [],
                publicVenues: [],
                heatZones: zones,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                onSelect: { _ in XCTFail("Rendering must not select a pin") },
                onCameraSettled: { _, _ in }
            )
            .ignoresSafeArea()
        }
    }

    func testTripsGeminiAIDayPlannerPromptScopingCachingMatchingAndErrorFallback() async throws {
        // 1. Prompt builder across 1/2/3 days in zh-Hant & EN (bounded <= 600 chars, no invented venues).
        for days in [1, 2, 3] {
            let zhPrompt = LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: days, language: .traditionalChinese)
            XCTAssertTrue(zhPrompt.contains("台北"))
            XCTAssertTrue(zhPrompt.contains("\(days) 天"))
            XCTAssertTrue(zhPrompt.contains("不要虛構"))
            XCTAssertLessThanOrEqual(zhPrompt.count, LiveGroundedAssistantClient.maxQueryLength)

            let enPrompt = LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: days, language: .english)
            XCTAssertTrue(enPrompt.contains("Taipei"))
            XCTAssertTrue(enPrompt.contains(days == 1 ? "1-day" : "\(days)-day"))
            XCTAssertTrue(enPrompt.contains("never invent"))
            XCTAssertLessThanOrEqual(enPrompt.count, LiveGroundedAssistantClient.maxQueryLength)
        }

        // 2. City scoping, wantToGo prioritization, 40-place cap, and zero private URL leakage in notes.
        let leakyWantToGo = Place(
            id: UUID(uuidString: "00000000-0000-4000-8222-000000000001")!,
            name: "興波咖啡 Simple Kaffa",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5295,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: """
            必點阿里山手沖，參考 https://private.secret.example/token=xyz
            Source URL: https://www.instagram.com/p/PrivatePost123/
            Venue name: 興波咖啡 Simple Kaffa
            Highlight: 皺皺蜂蜜蛋糕
            """,
            sourceUrl: "https://www.instagram.com/p/PrivatePost123/",
            sourcePlatform: .instagram,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_010)
        )
        let shanghaiPlace = Place(
            id: UUID(uuidString: "00000000-0000-4000-8222-000000000999")!,
            name: "靜安咖啡",
            address: "上海市靜安區南京西路100號",
            latitude: 31.2243,
            longitude: 121.4465,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: "上海限定",
            sourceUrl: nil,
            sourcePlatform: .other,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_999)
        )
        let extraTaipeiPlaces: [Place] = (2...46).map { index in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8222-000000000%03d", index))!,
                name: "台北測試店 \(index)",
                address: "台北市大安區仁愛路四段\(index)號",
                latitude: 25.037 + Double(index) * 0.0005,
                longitude: 121.548,
                googlePlaceId: nil,
                category: index.isMultiple(of: 2) ? .food : .cafe,
                status: index <= 20 ? .visited : .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .other,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
            )
        }
        let allPlaces = [shanghaiPlace, leakyWantToGo] + extraTaipeiPlaces

        let request = try XCTUnwrap(
            LiveCityDayPlannerAI.buildRequest(
                city: .taipei,
                places: allPlaces,
                dayCount: 2,
                language: .traditionalChinese
            )
        )
        XCTAssertEqual(request.locale, "zh-Hant")
        XCTAssertEqual(request.city, "Taipei")
        XCTAssertEqual(request.supportsGroundingSources, true)
        XCTAssertEqual(request.places.count, LiveCityDayPlannerAI.maxPlaces)
        XCTAssertFalse(request.places.contains(where: { $0.id == shanghaiPlace.id.uuidString }))
        // All 27 Taipei wantToGo places must appear before any visited Taipei place.
        let firstVisitedIndex = request.places.firstIndex(where: { $0.status == "visited" }) ?? request.places.count
        let lastWantToGoIndex = request.places.lastIndex(where: { $0.status == "want_to_go" }) ?? -1
        XCTAssertLessThan(lastWantToGoIndex, firstVisitedIndex)

        let sanitizedEntry = try XCTUnwrap(request.places.first(where: { $0.id == leakyWantToGo.id.uuidString }))
        let sanitizedNote = try XCTUnwrap(sanitizedEntry.note)
        XCTAssertTrue(sanitizedNote.contains("必點阿里山手沖"))
        XCTAssertFalse(sanitizedNote.contains("https://"))
        XCTAssertFalse(sanitizedNote.contains("Source URL"))
        XCTAssertFalse(sanitizedNote.contains("PrivatePost123"))

        // 3. Matched-place resolution (case-insensitive, deduped, drops hallucinated IDs) + grounding sanitizer + caching.
        let secondPlace = extraTaipeiPlaces.last!
        let callCounter = LockedCounter()
        var cache = LiveCityDayPlannerAI.Cache()

        func fetchOrCached(days: Int) async throws -> LiveCityDayPlannerAI.PlanResult {
            if let hit = cache.result(for: days) { return hit }
            let generated = try await LiveCityDayPlannerAI.generate(
                city: .taipei,
                places: [leakyWantToGo, secondPlace, shanghaiPlace],
                dayCount: days,
                language: .traditionalChinese
            ) { req in
                callCounter.increment()
                XCTAssertEqual(req.city, "Taipei")
                return SaveAssistantQueryResponse(
                    answer: "Day 1｜上午先去興波咖啡喝阿里山手沖，中午順路去\(secondPlace.name)。",
                    matchedPlaceIds: [
                        leakyWantToGo.id.uuidString.lowercased(),
                        "99999999-9999-4999-8999-999999999999", // hallucinated UUID -> dropped
                        shanghaiPlace.id.uuidString,            // out-of-city -> dropped
                        secondPlace.id.uuidString,
                        leakyWantToGo.id.uuidString             // duplicate -> deduped
                    ],
                    detectedUrl: nil,
                    taxiCard: nil,
                    mode: "gemini",
                    model: "gemini-2.5-flash",
                    groundingPlaces: [
                        LiveAssistantGroundingPlace(title: "Simple Kaffa", uri: "https://maps.google.com/?cid=123", placeId: "g-1"),
                        LiveAssistantGroundingPlace(title: "Localhost Leak", uri: "https://localhost/evil", placeId: "g-bad")
                    ]
                )
            }
            cache.store(generated)
            return generated
        }

        let twoDayFirst = try await fetchOrCached(days: 2)
        XCTAssertEqual(twoDayFirst.dayCount, 2)
        XCTAssertEqual(twoDayFirst.source, .gemini)
        XCTAssertEqual(twoDayFirst.matchedPlaces.map(\.id), [leakyWantToGo.id, secondPlace.id])
        XCTAssertEqual(twoDayFirst.groundingPlaces.map(\.title), ["Simple Kaffa"])
        XCTAssertEqual(callCounter.value, 1)

        // Switch 2天 -> 1天 -> 2天: 1天 hits Gemini once; returning to 2天 hits cache without a 3rd call.
        _ = try await fetchOrCached(days: 1)
        XCTAssertEqual(callCounter.value, 2)
        let twoDayCached = try await fetchOrCached(days: 2)
        XCTAssertEqual(twoDayCached, twoDayFirst)
        XCTAssertEqual(callCounter.value, 2)

        // 4. Offline / network error propagation while offline geographic route stays usable.
        struct OfflineError: Error {}
        do {
            _ = try await LiveCityDayPlannerAI.generate(
                city: .taipei,
                places: [leakyWantToGo, secondPlace],
                dayCount: 2,
                language: .traditionalChinese
            ) { _ in
                throw OfflineError()
            }
            XCTFail("Expected offline error to propagate so UI shows retry banner")
        } catch is OfflineError {
            // Expected; verify offline baseline schedule still works cleanly.
            let offlinePlan = LiveCityDayPlanner.build(for: .taipei, places: [leakyWantToGo, secondPlace], dayCount: 2)
            XCTAssertEqual(offlinePlan.totalStops, 2)
        }
    }

    func testBuild222TripsGeminiAIPlannerComponentProof() async throws {
        let now = Date(timeIntervalSince1970: 1_733_300_000)
        let spots: [(String, String, String, Double, Double, PlaceCategory, PlaceStatus, String)] = [
            ("00000000-0000-4000-8222-000000000101", "阜杭豆漿", "台北市中正區忠孝東路一段108號", 25.0441, 121.5248, .food, .wantToGo, "早起排厚燒餅夾蛋"),
            ("00000000-0000-4000-8222-000000000102", "興波咖啡 Simple Kaffa", "台北市中正區忠孝東路二段27號", 25.0442, 121.5295, .cafe, .wantToGo, "必點阿里山手沖與皺皺蜂蜜蛋糕"),
            ("00000000-0000-4000-8222-000000000103", "永康牛肉麵", "台北市大安區金山南路二段31巷17號", 25.0327, 121.5284, .food, .wantToGo, "紅燒半筋半肉麵＋粉蒸排骨"),
            ("00000000-0000-4000-8222-000000000104", "鼎泰豐 信義店", "台北市大安區信義路二段194號", 25.0334, 121.5300, .food, .visited, "絲瓜蝦仁小籠包"),
            ("00000000-0000-4000-8222-000000000105", "富邦美術館", "台北市信義區松高路79號", 25.0389, 121.5681, .attraction, .wantToGo, "午後逛建築光影展"),
            ("00000000-0000-4000-8222-000000000106", "饒河街福州世祖胡椒餅", "台北市松山區饒河街249號", 25.0507, 121.5772, .food, .wantToGo, "夜市剛出爐最燙最酥")
        ]
        let taipeiPlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: s.0)!,
                name: s.1,
                address: s.2,
                latitude: s.3,
                longitude: s.4,
                googlePlaceId: nil,
                category: s.5,
                status: s.6,
                rating: nil,
                note: s.7,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(idx) * 60)
            )
        }

        let aiResult = LiveCityDayPlannerAI.PlanResult(
            dayCount: 2,
            answer: """
            Day 1｜中正・永康咖啡美食線
            • 上午：阜杭豆漿（建議 8:30 前到，厚燒餅夾蛋配冰豆漿）
            • 咖啡：興波咖啡 Simple Kaffa（步行 6 分鐘順路喝阿里山手沖）
            • 午餐：永康牛肉麵（轉進永康街，必點紅燒半筋半肉與粉蒸排骨）

            Day 2｜信義展演・松山夜市線
            • 下午：富邦美術館（先逛信義區自然光展廳，步調最剛好）
            • 晚餐：鼎泰豐 信義店（提前取號，絲瓜蝦仁小籠包最清爽）
            • 宵夜：饒河街福州世祖胡椒餅（搭捷運至松山站，出爐趁熱吃）
            """,
            matchedPlaces: [taipeiPlaces[0], taipeiPlaces[1], taipeiPlaces[2], taipeiPlaces[4], taipeiPlaces[5]],
            groundingPlaces: [
                LiveAssistantGroundingPlace(
                    title: "興波咖啡 Simple Kaffa",
                    uri: "https://maps.google.com/?q=Simple+Kaffa+Taipei",
                    placeId: "gm-simple-kaffa"
                )
            ],
            source: .gemini
        )
        let preloadedCache = LiveCityDayPlannerAI.Cache(resultsByDayCount: [2: aiResult])
        XCTAssertEqual(preloadedCache.result(for: 2)?.answer, aiResult.answer)

        try await recordComponent("trips-gemini-ai-planner", fullBleed: true) {
            LiveCityDayPlannerSheet(
                city: .taipei,
                places: taipeiPlaces,
                onOpenPlace: { _ in XCTFail("Render must not open place") },
                onClose: { XCTFail("Render must not close") },
                initialSelectedDays: 2
            )
        }
    }

    func testUnifiedProfileSheetStructureShareAndOfflineVaultHonesty() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let profileSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Profile/ProfileView.swift"),
            encoding: .utf8
        )

        // Edits Monochrome Light tokens
        XCTAssertTrue(profileSource.contains("Color(hex: \"F2F2F5\")"))
        XCTAssertTrue(profileSource.contains("Color(hex: \"111111\")"))
        XCTAssertTrue(profileSource.contains("Color(hex: \"6E6E73\")"))

        // Card 1: Identity, inline Saved/Visited counts, Edit button, and ShareLink using LiveProfileShareSummary
        XCTAssertTrue(profileSource.contains("compactIdentityAndShareCard"))
        XCTAssertTrue(profileSource.contains("LiveProfileShareSummary.text(places: passportPlaces, language: languageSettings.language)"))
        XCTAssertTrue(profileSource.contains(".accessibilityIdentifier(\"live.passport.shareProfile\")"))
        XCTAssertTrue(profileSource.contains(".accessibilityIdentifier(\"profile.edit\")"))
        XCTAssertTrue(profileSource.contains(".accessibilityIdentifier(\"profile.identity.counts\")"))

        // Card 2: Savvy Pro (preserving B7 !passportPlaces.isEmpty gate) + Honest Offline Travel Vault (local-only)
        XCTAssertTrue(profileSource.contains("compactProAndVaultCard"))
        XCTAssertTrue(profileSource.contains("免費 \\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點・升級無限收藏"))
        XCTAssertTrue(profileSource.contains("let loaded = try vault.confirmedPlaces(belongingTo: currentUserID)"))
        XCTAssertFalse(profileSource.contains("offlineVaultCachedPlaces.isEmpty ? passportPlaces"))

        // Card 3: Preferences & Account (Language, Sign Out, Delete Account) with ZERO nested "帳號設定" button
        XCTAssertTrue(profileSource.contains("compactPreferencesAndAccountCard"))
        let compactRange = try XCTUnwrap(profileSource.range(of: "private var compactAccountPage: some View"))
        let endRange = try XCTUnwrap(profileSource.range(of: "private var offlineVaultCachedPlaces: [Place]"))
        let compactSlice = String(profileSource[compactRange.lowerBound..<endRange.lowerBound])
        XCTAssertFalse(compactSlice.contains("帳號設定"), "Unified Profile sheet must not contain a duplicate nested Account settings entry")
        XCTAssertTrue(compactSlice.contains("profile.language"))
        XCTAssertTrue(compactSlice.contains("profile.signOut"))
        XCTAssertTrue(compactSlice.contains("profile.deleteAccount"))
    }

    func testBuild225UnifiedProfileSheetComponentProof() async throws {
        let now = Date(timeIntervalSince1970: 1_733_400_000)
        let spots: [(String, String, String, Double, Double, PlaceCategory, PlaceStatus)] = [
            ("00000000-0000-4000-8225-000000000101", "興波咖啡 Simple Kaffa", "台北市中正區忠孝東路二段27號", 25.0442, 121.5295, .cafe, .visited),
            ("00000000-0000-4000-8225-000000000102", "永康牛肉麵", "台北市大安區金山南路二段31巷17號", 25.0327, 121.5284, .food, .visited),
            ("00000000-0000-4000-8225-000000000103", "富邦美術館", "台北市信義區松高路79號", 25.0389, 121.5681, .attraction, .wantToGo),
            ("00000000-0000-4000-8225-000000000104", "鼎泰豐 信義店", "台北市大安區信義路二段194號", 25.0334, 121.5300, .food, .visited),
            ("00000000-0000-4000-8225-000000000105", "安福路咖啡館", "上海市徐匯區安福路193號", 31.2156, 121.4418, .cafe, .visited),
            ("00000000-0000-4000-8225-000000000106", "靜安餐酒館", "上海市靜安區延平路98號", 31.2279, 121.4426, .bar, .wantToGo)
        ]
        let samplePlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: s.0)!,
                name: s.1,
                address: s.2,
                latitude: s.3,
                longitude: s.4,
                googlePlaceId: nil,
                category: s.5,
                status: s.6,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(idx) * 60)
            )
        }
        let cachedPlaces = Array(samplePlaces.prefix(5))

        try await recordComponent("unified-profile-sheet", fullBleed: true) {
            ProfileView(
                savedPlaces: samplePlaces,
                opensAccountSettings: true,
                compactAccountOnly: true,
                previewOfflineVaultPlaces: cachedPlaces,
                requestsConnections: .constant(false)
            )
        }
    }

    private nonisolated static func makeReferralSummary(
        code: String,
        credited: Int,
        maxInvites: Int = 5,
        hasRedeemed: Bool = false
    ) -> SupabaseService.SaveReferralSummary {
        let bonusPlaces = (credited + (hasRedeemed ? 1 : 0)) * 10
        let bonusAI = (credited + (hasRedeemed ? 1 : 0)) * 2
        return SupabaseService.SaveReferralSummary(
            code: code,
            invitedCount: credited,
            creditedInvites: credited,
            maxInvites: maxInvites,
            hasRedeemed: hasRedeemed,
            bonusPlaces: bonusPlaces,
            bonusDailyAI: bonusAI,
            effectiveFreePlaceLimit: SAVEProAccessPolicy.freeSavedPlaceLimit + bonusPlaces,
            effectiveFreeDailyAILimit: SAVEProAccessPolicy.freeDailyAILimit + bonusAI,
            perInvitePlaces: 10,
            perInviteDailyAI: 2
        )
    }

    @MainActor
    func testProfileReferralSessionControllerOverlordGriefAndPropertyInvariants() async throws {
        // Seed 1: Cross-account stale fetch race — Account A's slow fetch resolves AFTER switch to Account B.
        actor FetchGate {
            var calls = 0
            private var firstContinuation: CheckedContinuation<SupabaseService.SaveReferralSummary, Error>?
            private var firstRegisteredWaiter: CheckedContinuation<Void, Never>?

            func fetch() async throws -> SupabaseService.SaveReferralSummary {
                calls += 1
                if calls == 1 {
                    return try await withCheckedThrowingContinuation { cont in
                        firstContinuation = cont
                        firstRegisteredWaiter?.resume()
                        firstRegisteredWaiter = nil
                    }
                }
                return LivePlanningSurfaceTests.makeReferralSummary(code: "SAVVY-BBBB02", credited: 2)
            }

            func waitUntilFirstRegistered() async {
                if firstContinuation != nil { return }
                await withCheckedContinuation { waiter in
                    if firstContinuation != nil {
                        waiter.resume()
                    } else {
                        firstRegisteredWaiter = waiter
                    }
                }
            }

            func resolveFirst(with summary: SupabaseService.SaveReferralSummary) {
                firstContinuation?.resume(returning: summary)
                firstContinuation = nil
            }
        }

        let fetchGate = FetchGate()
        let raceController = ProfileReferralSessionController(
            fetchSummary: { try await fetchGate.fetch() },
            redeemCode: { _ in Self.makeReferralSummary(code: "SAVVY-BBBB02", credited: 2, hasRedeemed: true) },
            copyResetDurationNs: 80_000_000
        )
        raceController.resetForSession(userID: "acct-A")
        let slowLoadA = Task { await raceController.loadSummary(language: .traditionalChinese) }
        await fetchGate.waitUntilFirstRegistered()
        XCTAssertTrue(raceController.isLoading)

        raceController.resetForSession(userID: "acct-B")
        XCTAssertFalse(raceController.isLoading, "Account B must not remain stuck on Account A's in-flight isLoading flag")
        await raceController.loadSummary(language: .traditionalChinese)
        XCTAssertEqual(raceController.summary?.code, "SAVVY-BBBB02")

        await fetchGate.resolveFirst(with: Self.makeReferralSummary(code: "SAVVY-AAAA01", credited: 0))
        await slowLoadA.value
        XCTAssertEqual(raceController.summary?.code, "SAVVY-BBBB02", "Stale Account A referral response must never overwrite Account B")

        // Seed 2 & 3a: Cross-account stale redeem race + double-tap idempotency & uppercase normalization.
        actor RedeemGate {
            var receivedCodes: [String] = []
            private var pending: CheckedContinuation<SupabaseService.SaveReferralSummary, Error>?
            private var registeredWaiter: CheckedContinuation<Void, Never>?

            func redeem(_ code: String) async throws -> SupabaseService.SaveReferralSummary {
                receivedCodes.append(code)
                return try await withCheckedThrowingContinuation { cont in
                    pending = cont
                    registeredWaiter?.resume()
                    registeredWaiter = nil
                }
            }

            func waitUntilRegistered() async {
                if pending != nil { return }
                await withCheckedContinuation { waiter in
                    if pending != nil {
                        waiter.resume()
                    } else {
                        registeredWaiter = waiter
                    }
                }
            }

            func resolve(with summary: SupabaseService.SaveReferralSummary) {
                pending?.resume(returning: summary)
                pending = nil
            }
        }

        let redeemGate = RedeemGate()
        let redeemRaceController = ProfileReferralSessionController(
            fetchSummary: { Self.makeReferralSummary(code: "SAVVY-AAAA01", credited: 0) },
            redeemCode: { code in try await redeemGate.redeem(code) }
        )
        redeemRaceController.resetForSession(userID: "acct-A")
        redeemRaceController.codeInput = "  savvy-ab12cd \n"
        let inFlightRedeem = Task { await redeemRaceController.redeem(language: .traditionalChinese) }
        await redeemGate.waitUntilRegistered()
        XCTAssertTrue(redeemRaceController.isRedeeming)

        await redeemRaceController.redeem(language: .traditionalChinese)
        let codesBeforeSwitch = await redeemGate.receivedCodes
        XCTAssertEqual(codesBeforeSwitch, ["SAVVY-AB12CD"], "Double-tap must normalize uppercase and send at most one RPC")

        redeemRaceController.resetForSession(userID: "acct-B")
        await redeemGate.resolve(with: Self.makeReferralSummary(code: "SAVVY-AAAA01", credited: 1, hasRedeemed: true))
        await inFlightRedeem.value
        XCTAssertNil(redeemRaceController.summary)
        XCTAssertNil(redeemRaceController.feedbackMessage)
        XCTAssertFalse(redeemRaceController.isRedeeming)

        // Seed 3b: Hostile empty / whitespace inputs never trigger RPCs.
        actor Counter {
            var count = 0
            func bump() { count += 1 }
        }
        let emptyCounter = Counter()
        let inputController = ProfileReferralSessionController(
            fetchSummary: { Self.makeReferralSummary(code: "SAVVY-HOST01", credited: 0) },
            redeemCode: { _ in
                await emptyCounter.bump()
                return Self.makeReferralSummary(code: "SAVVY-HOST01", credited: 0, hasRedeemed: true)
            }
        )
        for hostile in ["", " ", "   ", "\n\t  "] {
            inputController.codeInput = hostile
            XCTAssertFalse(inputController.canRedeem)
            await inputController.redeem(language: .english)
        }
        let emptyRPCs = await emptyCounter.count
        XCTAssertEqual(emptyRPCs, 0)

        // Seed 4: Rapid double-tap on Copy cancels prior reset timer.
        let copyController = ProfileReferralSessionController(
            fetchSummary: { Self.makeReferralSummary(code: "SAVVY-COPY01", credited: 0) },
            redeemCode: { _ in Self.makeReferralSummary(code: "SAVVY-COPY01", credited: 0) },
            copyResetDurationNs: 120_000_000
        )
        copyController.markCopied()
        XCTAssertTrue(copyController.copied)
        try await Task.sleep(nanoseconds: 70_000_000)
        copyController.markCopied()
        try await Task.sleep(nanoseconds: 70_000_000)
        XCTAssertTrue(copyController.copied, "Second copy tap must cancel the first timer")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(copyController.copied)

        // Seed 5: Recoverable load error + retry + all SaveReferralError variants preserve summary.
        actor FlakyBackend {
            var shouldFailLoad = true
            var nextError: Error?

            func load() throws -> SupabaseService.SaveReferralSummary {
                if shouldFailLoad {
                    shouldFailLoad = false
                    throw URLError(.notConnectedToInternet)
                }
                return LivePlanningSurfaceTests.makeReferralSummary(code: "SAVVY-RECOV1", credited: 1)
            }

            func setError(_ err: Error?) { nextError = err }

            func redeem() throws -> SupabaseService.SaveReferralSummary {
                if let err = nextError { throw err }
                return LivePlanningSurfaceTests.makeReferralSummary(code: "SAVVY-RECOV1", credited: 1, hasRedeemed: true)
            }
        }
        let flaky = FlakyBackend()
        let errorController = ProfileReferralSessionController(
            fetchSummary: { try await flaky.load() },
            redeemCode: { _ in try await flaky.redeem() }
        )
        await errorController.loadSummary(language: .traditionalChinese)
        XCTAssertNil(errorController.summary)
        XCTAssertNotNil(errorController.loadErrorMessage)
        await errorController.loadSummary(force: true, language: .traditionalChinese)
        XCTAssertNil(errorController.loadErrorMessage)
        XCTAssertEqual(errorController.summary?.code, "SAVVY-RECOV1")

        let errorCases: [Error] = [
            SupabaseService.SaveReferralError.invalidCode,
            SupabaseService.SaveReferralError.selfReferral,
            SupabaseService.SaveReferralError.alreadyRedeemed,
            SupabaseService.SaveReferralError.unavailable,
            URLError(.timedOut)
        ]
        for err in errorCases {
            await flaky.setError(err)
            errorController.codeInput = "SAVVY-TEST99"
            await errorController.redeem(language: .traditionalChinese)
            XCTAssertFalse(errorController.isRedeeming)
            XCTAssertNotNil(errorController.feedbackMessage)
            XCTAssertEqual(errorController.summary?.code, "SAVVY-RECOV1")
        }

        // Seed 6: Quota conservation property across all invite counts (0...5) and redeemed states.
        for invites in 0...5 {
            for redeemed in [false, true] {
                let summary = Self.makeReferralSummary(code: "SAVVY-Q\(invites)\(redeemed ? 1 : 0)", credited: invites, hasRedeemed: redeemed)
                let quotaController = ProfileReferralSessionController(
                    fetchSummary: { summary },
                    redeemCode: { _ in summary }
                )
                XCTAssertEqual(quotaController.effectiveFreePlaceLimit, SAVEProAccessPolicy.freeSavedPlaceLimit)
                await quotaController.loadSummary(language: .english)
                XCTAssertGreaterThanOrEqual(quotaController.effectiveFreePlaceLimit, SAVEProAccessPolicy.freeSavedPlaceLimit)
                XCTAssertEqual(quotaController.effectiveFreePlaceLimit, summary.effectiveFreePlaceLimit)
            }
        }
    }

    @MainActor
    func testBuild258ProfileRedesignFullAndReferralProof() async throws {
        let now = Date(timeIntervalSince1970: 1_733_400_000)
        let spots: [(String, String, String, Double, Double, PlaceCategory, PlaceStatus)] = [
            ("00000000-0000-4000-8258-000000000101", "興波咖啡 Simple Kaffa", "台北市中正區忠孝東路二段27號", 25.0442, 121.5295, .cafe, .visited),
            ("00000000-0000-4000-8258-000000000102", "永康牛肉麵", "台北市大安區金山南路二段31巷17號", 25.0327, 121.5284, .food, .visited),
            ("00000000-0000-4000-8258-000000000103", "富邦美術館", "台北市信義區松高路79號", 25.0389, 121.5681, .attraction, .wantToGo),
            ("00000000-0000-4000-8258-000000000104", "鼎泰豐 信義店", "台北市大安區信義路二段194號", 25.0334, 121.5300, .food, .visited),
            ("00000000-0000-4000-8258-000000000105", "安福路咖啡館", "上海市徐匯區安福路193號", 31.2156, 121.4418, .cafe, .visited),
            ("00000000-0000-4000-8258-000000000106", "靜安餐酒館", "上海市靜安區延平路98號", 31.2279, 121.4426, .bar, .wantToGo)
        ]
        let samplePlaces: [Place] = spots.enumerated().map { idx, s in
            Place(
                id: UUID(uuidString: s.0)!,
                name: s.1,
                address: s.2,
                latitude: s.3,
                longitude: s.4,
                googlePlaceId: nil,
                category: s.5,
                status: s.6,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(idx) * 60)
            )
        }
        let cachedPlaces = Array(samplePlaces.prefix(5))

        try await recordComponent(
            "profile-redesign-full",
            fullBleed: true,
            size: CGSize(width: 393, height: 1410)
        ) {
            ProfileView(
                savedPlaces: samplePlaces,
                opensAccountSettings: true,
                compactAccountOnly: true,
                previewOfflineVaultPlaces: cachedPlaces,
                requestsConnections: .constant(false)
            )
        }

        let sampleSummary = Self.makeReferralSummary(code: "SAVVY-GVM2LU", credited: 0)
        let referralController = ProfileReferralSessionController(
            fetchSummary: { sampleSummary },
            redeemCode: { _ in sampleSummary }
        )
        await referralController.loadSummary(language: .traditionalChinese)

        try await recordComponent(
            "profile-referral-sheet",
            fullBleed: true,
            size: CGSize(width: 393, height: 580)
        ) {
            ProfileReferralSheet(controller: referralController)
        }
    }

    func testSavedAddListModeRejectsNonListDraftsAndAcceptsMapShares() {
        for link in ["https://www.google.com/maps/placelists/list/abcdefghijkl",
                     "https://maps.app.goo.gl/abc123"] {
            XCTAssertTrue(SaveCaptureFlowView.isListLink(link))
        }
        for input in ["", "Cafe Taipei", "https://example.com/maps/list",
                      "https://maps.app.goo.gl", "https://maps.app.goo.gl.example.org/abc",
                      "https://www.google.com/maps/place/Cafe", "https://user@maps.app.goo.gl/a"] {
            XCTAssertFalse(SaveCaptureFlowView.isListLink(input))
        }
        var gate = SaveCaptureInitialModeGate()
        XCTAssertEqual(gate.consume(mode: .savedAdd, isGoogleTakeoutPresented: false, isBusy: false,
                                    hasPendingSingleCandidate: false, hasInitialText: false), .none)
    }

    func testSavedAddDraftStatePreservesNonLinkDraftsAcrossDismissalAndIsolatesSources() {
        var state = SaveCaptureDraftState()
        XCTAssertEqual(state.initialSavedAddSource, .link)

        // Link draft stays isolated from list and photo drafts.
        state.update("Taipei", for: .link)
        XCTAssertEqual(state.text(for: .link), "Taipei")
        XCTAssertEqual(state.text(for: .list), "")
        XCTAssertEqual(state.text(for: .photo), "")
        XCTAssertEqual(state.initialSavedAddSource, .link)

        // Switching to Import list and entering a Google Maps list URL preserves both drafts
        // and reopens directly on Import list after dismissal.
        let listURL = "https://maps.app.goo.gl/abc123"
        state.selectSource(.list)
        state.update(listURL, for: .list)
        XCTAssertEqual(state.text(for: .link), "Taipei")
        XCTAssertEqual(state.text(for: .list), listURL)
        XCTAssertEqual(state.initialSavedAddSource, .list)

        // Photo OCR draft is also preserved independently without clobbering link or list.
        state.selectSource(.photo)
        state.update("Simple Kaffa Taipei", for: .photo)
        XCTAssertEqual(state.text(for: .link), "Taipei")
        XCTAssertEqual(state.text(for: .list), listURL)
        XCTAssertEqual(state.text(for: .photo), "Simple Kaffa Taipei")
        XCTAssertEqual(state.initialSavedAddSource, .photo)

        // Clearing a submitted photo draft does not clobber link or list drafts, and resets reopen tab to .link.
        state.clear(.photo)
        XCTAssertEqual(state.text(for: .photo), "")
        XCTAssertEqual(state.text(for: .link), "Taipei")
        XCTAssertEqual(state.text(for: .list), listURL)
        XCTAssertEqual(state.initialSavedAddSource, .link)

        // Switching to an empty source (or whitespace-only draft) falls back to .link on reopen
        // while keeping the unfinished list draft intact when the user switches back.
        state.selectSource(.photo)
        state.update("   ", for: .photo)
        XCTAssertEqual(state.initialSavedAddSource, .link)
        XCTAssertEqual(state.text(for: .list), listURL)

        // Submitting Import list clears only .list, preserving the unsubmitted .link draft.
        state.selectSource(.list)
        XCTAssertEqual(state.initialSavedAddSource, .list)
        state.clear(.list)
        XCTAssertEqual(state.text(for: .list), "")
        XCTAssertEqual(state.text(for: .link), "Taipei")
        XCTAssertEqual(state.initialSavedAddSource, .link)

        // Hydrating an updated external link draft does not overwrite non-link drafts or active source.
        state.update(listURL, for: .list)
        let hydrated = state.withLinkDraft("Tokyo Ramen")
        XCTAssertEqual(hydrated.text(for: .link), "Tokyo Ramen")
        XCTAssertEqual(hydrated.text(for: .list), listURL)
        XCTAssertEqual(hydrated.initialSavedAddSource, .list)

        // Account switch / sign-out clears all sources cleanly.
        state.clearAll()
        XCTAssertEqual(state.text(for: .link), "")
        XCTAssertEqual(state.text(for: .list), "")
        XCTAssertEqual(state.text(for: .photo), "")
        XCTAssertEqual(state.initialSavedAddSource, .link)
    }

    func testSavedAddExternalLinkSyncDoesNotClobberLinkCluesOnNonLinkEdits() {
        var assistantLink: String? = "https://www.instagram.com/p/demo"
        var onboardingClue = "Taipei Cafe"

        // Unchanged link text (e.g. .list or .photo edits/clears) must not touch external link state.
        SaveCaptureDraftState.syncExternalLinkDraft(
            previousLink: assistantLink ?? onboardingClue,
            nextLink: assistantLink ?? onboardingClue,
            assistantCaptureLink: &assistantLink,
            pendingOnboardingClue: &onboardingClue
        )
        XCTAssertEqual(assistantLink, "https://www.instagram.com/p/demo")
        XCTAssertEqual(onboardingClue, "Taipei Cafe")

        // Clearing an assistant capture link clears only assistantCaptureLink, leaving onboardingClue intact.
        SaveCaptureDraftState.syncExternalLinkDraft(
            previousLink: assistantLink ?? onboardingClue,
            nextLink: "",
            assistantCaptureLink: &assistantLink,
            pendingOnboardingClue: &onboardingClue
        )
        XCTAssertNil(assistantLink)
        XCTAssertEqual(onboardingClue, "Taipei Cafe")

        // Once assistantCaptureLink is nil, link edits update pendingOnboardingClue.
        SaveCaptureDraftState.syncExternalLinkDraft(
            previousLink: onboardingClue,
            nextLink: "Osaka Ramen",
            assistantCaptureLink: &assistantLink,
            pendingOnboardingClue: &onboardingClue
        )
        XCTAssertNil(assistantLink)
        XCTAssertEqual(onboardingClue, "Osaka Ramen")
    }

    func testSavedAddDraftStatePropertyIsolationAndReopenInvariants() {
        let allSources = SaveCaptureAddSource.allCases
        let corpus = [
            "",
            " ",
            "\n\t  ",
            "Taipei ",
            "簡單咖啡 ☕️",
            "https://maps.app.goo.gl/abc123",
            "https://www.google.com/maps/placelists/list/abcdefghijkl",
            "https://www.instagram.com/p/demo123/",
            "1. Harbor Oven Pizza\n2. Fixture Tea House"
        ]

        for seed: UInt64 in [0x5A77_0743, 0xDEAD_BEEF_1225, 0xCAFE_BABE_0001] {
            var rng = seed
            func nextInt(_ upper: Int) -> Int {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return Int((rng >> 33) % UInt64(upper))
            }

            var state = SaveCaptureDraftState()
            var assistantLink: String? = nil
            var onboardingClue = ""
            var refDrafts: [SaveCaptureAddSource: String] = Dictionary(uniqueKeysWithValues: allSources.map { ($0, "") })
            var refSelected: SaveCaptureAddSource = .link

            for step in 0..<300 {
                let source = allSources[nextInt(allSources.count)]
                let text = corpus[nextInt(corpus.count)]
                let op = nextInt(6)

                switch op {
                case 0: // Edit a source's draft
                    let previousLink = assistantLink ?? onboardingClue
                    let snapshot = state.withLinkDraft(previousLink)
                    var updated = snapshot
                    updated.update(text, for: source)
                    SaveCaptureDraftState.syncExternalLinkDraft(
                        previousLink: previousLink,
                        nextLink: updated.text(for: .link),
                        assistantCaptureLink: &assistantLink,
                        pendingOnboardingClue: &onboardingClue
                    )
                    state = updated
                    if source == .link {
                        refDrafts[.link] = assistantLink ?? onboardingClue
                    } else {
                        refDrafts[source] = text
                    }
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        refSelected = source
                    } else if refSelected == source {
                        refSelected = .link
                    }
                    // Editing a non-link source must never mutate external link storage.
                    if source != .link {
                        XCTAssertEqual(assistantLink ?? onboardingClue, previousLink, "seed=\(seed) step=\(step)")
                    }

                case 1: // Switch active source tab
                    state.selectSource(source)
                    refSelected = source

                case 2: // Submit and clear only the submitted source
                    let previousLink = assistantLink ?? onboardingClue
                    var updated = state.withLinkDraft(previousLink)
                    updated.clear(source)
                    SaveCaptureDraftState.syncExternalLinkDraft(
                        previousLink: previousLink,
                        nextLink: updated.text(for: .link),
                        assistantCaptureLink: &assistantLink,
                        pendingOnboardingClue: &onboardingClue
                    )
                    state = updated
                    refDrafts[source] = ""
                    if refSelected == source { refSelected = .link }
                    if source == .link && assistantLink == nil {
                        refDrafts[.link] = onboardingClue
                    } else if source != .link {
                        XCTAssertEqual(assistantLink ?? onboardingClue, previousLink, "seed=\(seed) step=\(step)")
                    }

                case 3: // Dismiss and reopen Saved Add from external link storage
                    let reopened = state.withLinkDraft(assistantLink ?? onboardingClue)
                    let expectedReopenSource: SaveCaptureAddSource =
                        (refDrafts[refSelected] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? .link : refSelected
                    XCTAssertEqual(reopened.initialSavedAddSource, expectedReopenSource, "seed=\(seed) step=\(step)")
                    for checkSource in allSources {
                        XCTAssertEqual(reopened.text(for: checkSource), refDrafts[checkSource], "seed=\(seed) step=\(step) source=\(checkSource)")
                    }

                case 4: // External assistantCaptureLink injection (e.g. Map paste shortcut)
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    assistantLink = trimmed.isEmpty ? nil : trimmed
                    refDrafts[.link] = assistantLink ?? onboardingClue

                default: // Account switch / sign-out reset
                    state.clearAll()
                    assistantLink = nil
                    onboardingClue = ""
                    refDrafts = Dictionary(uniqueKeysWithValues: allSources.map { ($0, "") })
                    refSelected = .link
                }

                // Core invariants checked after every single transition
                let current = state.withLinkDraft(assistantLink ?? onboardingClue)
                for checkSource in allSources {
                    XCTAssertEqual(current.text(for: checkSource), refDrafts[checkSource], "seed=\(seed) step=\(step) source=\(checkSource)")
                }
                let expectedInitial: SaveCaptureAddSource =
                    (refDrafts[refSelected] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? .link : refSelected
                XCTAssertEqual(current.initialSavedAddSource, expectedInitial, "seed=\(seed) step=\(step)")
            }
        }
    }

    func testModernCaptureSheetContractNoPasteButtonArtifactAndPreservedIDs() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let captureSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Capture/SaveCaptureFlowView.swift"),
            encoding: .utf8
        )

        // Invisible ghost PasteButton opacity hack must remain gone; native PasteButton is strictly
        // guarded behind non-prompting detectPatterns(for: [.probableWebURL]) when a URL is present.
        XCTAssertFalse(captureSource.contains(".opacity(0.015)"), "Invisible opacity hack must be removed from SaveCaptureFlowView")
        XCTAssertTrue(captureSource.contains("UIPasteboard.general.detectPatterns(for: [.probableWebURL]"))
        XCTAssertTrue(captureSource.contains("if hasProbableClipboardURL && trimmedText.isEmpty && !isBusy {"))
        XCTAssertTrue(captureSource.contains("PasteButton(payloadType: String.self)"))
        XCTAssertTrue(captureSource.contains("UIPasteboard.general.string"), "Explicit tap on capture.paste must read UIPasteboard.general.string")

        // Preserve TextEditor so UI tests keep app.textViews["capture.input"]
        XCTAssertTrue(captureSource.contains("TextEditor(text: $sharedText)"))

        // Modern Edits Monochrome Light + Liquid Glass tokens
        XCTAssertTrue(captureSource.contains("Color(hex: \"F2F2F5\")"))
        XCTAssertTrue(captureSource.contains("Color(hex: \"E5E5EA\")"))
        XCTAssertTrue(captureSource.contains("Color(hex: \"111111\")"))
        XCTAssertTrue(captureSource.contains("Color(hex: \"6E6E73\")"))
        XCTAssertTrue(captureSource.contains("Color(hex: \"8E8E93\")"))
        XCTAssertTrue(captureSource.contains(".glassEffect(.regular.interactive(), in: Circle())"))

        // Every existing accessibilityIdentifier remains intact
        let requiredIDs = [
            "capture.flow",
            "capture.header",
            "capture.input",
            "capture.keyboardDone",
            "capture.paste",
            "capture.fromPhoto",
            "capture.importGoogleTakeout",
            "capture.analyze",
            "capture.savedCount",
            "capture.close",
            "capture.clear",
            "capture.error",
            "capture.readingPhoto",
            "capture.recentSave",
            "ai.quotaExhausted",
            "capture.quickConfirm.card",
            "capture.quickConfirm.save",
            "capture.quickConfirm.defer",
            "capture.quickConfirm.done"
        ]
        for identifier in requiredIDs {
            XCTAssertTrue(
                captureSource.contains("\"\(identifier)\""),
                "SaveCaptureFlowView must preserve accessibilityIdentifier \"\(identifier)\""
            )
        }
    }

    func testBuild228ModernCaptureSheetComponentProof() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-capture-proof.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        let now = Date(timeIntervalSince1970: 1_733_500_000)
        let existingPlaces: [Place] = (1...85).map { idx in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8228-000000000%03d", idx))!,
                name: idx == 85 ? "興波咖啡 Simple Kaffa" : "台北收藏店 \(idx)",
                address: "台北市中正區忠孝東路二段27號",
                latitude: 25.0442,
                longitude: 121.5295,
                googlePlaceId: nil,
                category: .cafe,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(idx) * 60)
            )
        }

        @ViewBuilder
        func sheetCard(caption: String, initialText: String) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(caption)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .padding(.leading, 4)

                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.black.opacity(0.18))
                        .frame(width: 38, height: 5)
                        .padding(.top, 9)
                        .padding(.bottom, 2)

                    SaveCaptureFlowView(
                        tripName: nil,
                        initialText: initialText,
                        existingPlaces: existingPlaces,
                        onDraftChange: { _ in },
                        onImport: { _ in [] },
                        onSaveGoogleTakeoutImport: { _ in
                            GoogleTakeoutSaveSummary(saved: 0, skippedDuplicates: 0, reviewDrafts: 0)
                        },
                        onComplete: { _ in },
                        onCancel: {},
                        onSearchNearby: {}
                    )
                }
                .frame(width: 393, height: 612)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            }
        }

        let composite = HStack(alignment: .top, spacing: 24) {
            sheetCard(caption: "Idle · 空狀態", initialText: "")
            sheetCard(
                caption: "Link Entered · 已貼上連結",
                initialText: "https://www.threads.com/@taipei_eats/post/SimpleKaffa2026"
            )
        }
        .padding(24)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, language)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)

        let size = CGSize(width: 858, height: 690)
        let host = UIHostingController(rootView: composite)
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 700_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Color(hex: "EFEFF4")).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(complete, "UIKit reported an incomplete modern capture sheet render")
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 5_000)

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("modern-capture-sheet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outURL = directory.appendingPathComponent("42-build228-modern-capture-sheet.png")
        try png.write(to: outURL, options: .atomic)
        print("LIVE_CAPTURE_COMPOSITE_PROOF \(outURL.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host")
#endif
    }

    func testSavedViewModesRolodexGeometryAndJourneyArchCalendarMenuContract() throws {
        // 1. LiveSavedViewMode enum & storage fallback
        XCTAssertEqual(LiveSavedViewMode.storageKey, "savvy.saved.viewMode")
        XCTAssertEqual(LiveSavedViewMode.allCases, [.gallery, .bytes, .rolodex, .cards])
        XCTAssertEqual(LiveSavedViewMode.resolved(from: "cards"), .cards)
        XCTAssertEqual(LiveSavedViewMode.cards.title(language: .traditionalChinese), "卡片")
        XCTAssertEqual(LiveSavedViewMode.cards.accessibilityIdentifier, "live.saved.viewMode.cards")
        XCTAssertEqual(LiveSavedViewMode.resolved(from: "bytes"), .bytes)
        XCTAssertEqual(LiveSavedViewMode.resolved(from: "rolodex"), .rolodex)
        XCTAssertEqual(LiveSavedViewMode.resolved(from: "unknown-value"), .gallery)
        XCTAssertEqual(LiveSavedViewMode.gallery.accessibilityIdentifier, "live.saved.viewMode.gallery")
        XCTAssertEqual(LiveSavedViewMode.bytes.accessibilityIdentifier, "live.saved.viewMode.bytes")
        XCTAssertEqual(LiveSavedViewMode.rolodex.accessibilityIdentifier, "live.saved.viewMode.rolodex")
        XCTAssertEqual(LiveSavedViewMode.gallery.title(language: .traditionalChinese), "畫廊")
        XCTAssertEqual(LiveSavedViewMode.bytes.title(language: .traditionalChinese), "圓點海")
        XCTAssertEqual(LiveSavedViewMode.rolodex.title(language: .traditionalChinese), "3D 翻碟")

        // 2. 3D Stack Rolodex geometry: center disc flattens & peeks right (+22pt); off-center discs tilt & fade
        let center = LiveSavedRolodexGeometry.transform(normalizedOffset: 0.0, reduceMotion: false)
        XCTAssertEqual(center.tiltDegrees, 0.0, accuracy: 0.001)
        XCTAssertEqual(center.xOffset, 22.0, accuracy: 0.001)
        XCTAssertTrue(center.isFocused)
        XCTAssertGreaterThan(center.scale, 1.0)
        XCTAssertEqual(center.opacity, 1.0, accuracy: 0.001)

        let above = LiveSavedRolodexGeometry.transform(normalizedOffset: -1.0, reduceMotion: false)
        let below = LiveSavedRolodexGeometry.transform(normalizedOffset: 1.0, reduceMotion: false)
        XCTAssertGreaterThan(above.tiltDegrees, 20.0)
        XCTAssertLessThan(below.tiltDegrees, -20.0)
        XCTAssertEqual(above.xOffset, 0.0, accuracy: 0.001)
        XCTAssertEqual(below.xOffset, 0.0, accuracy: 0.001)
        XCTAssertFalse(above.isFocused)
        XCTAssertFalse(below.isFocused)
        XCTAssertLessThan(above.scale, center.scale)
        XCTAssertLessThan(below.opacity, center.opacity)

        // Strict Reduce Motion fallback: zero tilt, zero lateral offset, flat scale & opacity
        for offset in [-1.5, -0.5, 0.0, 0.5, 1.5] {
            let flat = LiveSavedRolodexGeometry.transform(normalizedOffset: offset, reduceMotion: true)
            XCTAssertEqual(flat.tiltDegrees, 0.0, accuracy: 0.001)
            XCTAssertEqual(flat.xOffset, 0.0, accuracy: 0.001)
            XCTAssertEqual(flat.scale, 1.0, accuracy: 0.001)
            XCTAssertEqual(flat.opacity, 1.0, accuracy: 0.001)
        }

        // 3. Source contract: picker at top of LiveSavedV2ToolsUpwardSheet + Arch Calendar row in LiveJourneyMenuListSheet
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("@AppStorage(LiveSavedViewMode.storageKey)"))
        XCTAssertTrue(librarySource.contains("savedViewModePicker"))
        XCTAssertTrue(librarySource.contains("live.library.bytes"))
        XCTAssertTrue(librarySource.contains("live.library.rolodex"))
        XCTAssertTrue(librarySource.contains("live.library.rolodex.caption"))
        XCTAssertTrue(librarySource.contains("@AppStorage(\"savvy.memory.viewMode\")"))
        XCTAssertTrue(librarySource.contains("live.journey.menu.calendar"))
        XCTAssertTrue(librarySource.contains("拱門月曆"))
        XCTAssertTrue(librarySource.contains("散步牆"))
    }

    func testBuild230SavedBytesAndRolodexComponentProof() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-bytes-rolodex.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        let now = Date(timeIntervalSince1970: 1_733_600_000)
        let fullCatalog = LiveBundledBusinessPhoto.catalog
        let matchedCatalog: [LiveBundledBusinessPhoto] = fullCatalog.filter { entry in
            guard entry.fileURL != nil, entry.point.count >= 2 else { return false }
            let probe = Place(
                id: UUID(),
                name: entry.name,
                address: entry.streetAddress,
                latitude: entry.point[1],
                longitude: entry.point[0],
                googlePlaceId: nil,
                category: .food,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now
            )
            return LiveBundledBusinessPhoto.match(probe, in: fullCatalog) != nil
        }
        let catalog = matchedCatalog.isEmpty ? fullCatalog : matchedCatalog
        let bundledPlaces: [Place] = (0..<20).map { idx in
            let entry = catalog.isEmpty ? nil : catalog[idx % catalog.count]
            let name = entry?.name ?? "台北好店 \(idx + 1)"
            let address = entry?.streetAddress ?? "台北市大安區仁愛路四段\(idx + 1)號"
            let lat = (entry?.point.count ?? 0) >= 2 ? entry!.point[1] : 25.033 + Double(idx) * 0.002
            let lon = (entry?.point.count ?? 0) >= 2 ? entry!.point[0] : 121.543 + Double(idx) * 0.001
            let categories: [PlaceCategory] = [.food, .cafe, .attraction, .bar, .shopping]
            return Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8230-000000000%03d", idx + 1))!,
                name: name,
                address: address,
                latitude: lat,
                longitude: lon,
                googlePlaceId: nil,
                category: categories[idx % categories.count],
                status: idx.isMultiple(of: 3) ? .visited : .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(20 - idx) * 120)
            )
        }

        @ViewBuilder
        func phoneFrame<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .padding(.leading, 4)

                VStack(spacing: 0) {
                    HStack {
                        Text("收藏")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(Color(hex: "111111"))
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color(hex: "111111"))
                            .frame(width: 36, height: 36)
                            .background(Color(hex: "F2F2F5"), in: Circle())
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 52)
                    .padding(.bottom, 8)

                    content()
                }
                .frame(width: 393, height: 844, alignment: .top)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 42, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 42, style: .continuous)
                        .stroke(Color.black.opacity(0.09), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            }
        }

        let panel1 = phoneFrame(title: "1. Saved Tools · 畫廊｜圓點海｜3D 翻碟") {
            ZStack(alignment: .bottom) {
                LivePlanningLibraryView(
                    places: bundledPlaces,
                    isLoading: false,
                    onOpen: { _ in },
                    onCapture: {},
                    sharedQuery: .constant(""),
                    isSearchBarVisible: false,
                    overrideViewMode: .gallery
                )
                .blur(radius: 2.5)
                .opacity(0.62)

                LiveSavedV2ToolsUpwardSheet(
                    selectedCity: .taipei,
                    selectedStatus: nil,
                    selectedCategory: nil,
                    pendingReviewCount: 3,
                    onSelectCity: { _ in },
                    onSelectStatus: { _ in },
                    onSelectCategory: { _ in },
                    onResetFilters: {},
                    onOpenReviewInbox: {},
                    page: .constant(.display),
                    overrideViewMode: .bytes
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
        }

        let panel2 = phoneFrame(title: "2. 圓點海 · 5-Column Circular Bytes Canvas") {
            LivePlanningLibraryView(
                places: bundledPlaces,
                isLoading: false,
                onOpen: { _ in },
                onCapture: {},
                sharedQuery: .constant(""),
                isSearchBarVisible: false,
                overrideViewMode: .bytes
            )
        }

        let panel3 = phoneFrame(title: "3. 3D 翻碟 · Stack Rolodex + Lateral Peek") {
            LivePlanningLibraryView(
                places: Array(bundledPlaces.prefix(9)),
                isLoading: false,
                onOpen: { _ in },
                onCapture: {},
                sharedQuery: .constant(""),
                isSearchBarVisible: false,
                overrideViewMode: .rolodex,
                initialRolodexFocusedIndex: 2
            )
        }

        let composite = HStack(alignment: .top, spacing: 24) {
            panel1
            panel2
            panel3
        }
        .padding(24)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, language)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)

        let size = CGSize(width: 1_275, height: 922)
        let host = UIHostingController(rootView: composite)
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Color(hex: "EFEFF4")).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(complete, "UIKit reported an incomplete Build 230 Saved Bytes & Rolodex render")
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 10_000)

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("saved-bytes-rolodex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outURL = directory.appendingPathComponent("44-build230-saved-bytes-and-rolodex.png")
        try png.write(to: outURL, options: .atomic)
        print("LIVE_BYTES_ROLODEX_PROOF \(outURL.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host")
#endif
    }

    func testColdLaunchBootstrapGateAndUnclippedOpeningProgressBar() async throws {
        // 1. Pure bootstrap gate truth table
        XCTAssertTrue(
            MapViewModel.isBootstrappingPlaces(isLoading: false, hasLoadedPlaces: false, placesIsEmpty: true),
            "Cold launch before loadPlaces() runs must stay in loading state so 0-place starter card never flashes"
        )
        XCTAssertTrue(
            MapViewModel.isBootstrappingPlaces(isLoading: true, hasLoadedPlaces: false, placesIsEmpty: true)
        )
        XCTAssertFalse(
            MapViewModel.isBootstrappingPlaces(isLoading: false, hasLoadedPlaces: true, placesIsEmpty: true),
            "Genuine 0-place user must see the starter card once initial load completes"
        )
        XCTAssertFalse(
            MapViewModel.isBootstrappingPlaces(isLoading: false, hasLoadedPlaces: false, placesIsEmpty: false),
            "Populated places must display immediately"
        )
        XCTAssertFalse(
            MapViewModel.isBootstrappingPlaces(isLoading: false, hasLoadedPlaces: true, placesIsEmpty: false)
        )
        XCTAssertTrue(
            MapViewModel.isBootstrappingPlaces(isLoading: true, hasLoadedPlaces: true, placesIsEmpty: false)
        )

        // 2. Real MapViewModel lifecycle with isolated empty vault
        let vaultDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cold-launch-bootstrap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultDir) }
        let vault = SaveLocalVaultService(overrideVaultURL: vaultDir.appendingPathComponent("vault.json"))
        let mapVM = MapViewModel(saveLocalVaultService: vault, usesRemotePersistence: false)

        XCTAssertFalse(mapVM.hasLoadedPlaces)
        XCTAssertTrue(mapVM.places.isEmpty)
        XCTAssertTrue(mapVM.isBootstrappingPlaces)

        // Populating places immediately clears bootstrap gate
        mapVM.places = [fixtures[0]]
        XCTAssertFalse(mapVM.isBootstrappingPlaces)

        // Genuine 0-place completion: after loadPlaces() runs on empty vault, hasLoadedPlaces becomes true
        mapVM.places = []
        await mapVM.loadPlaces()
        XCTAssertTrue(mapVM.hasLoadedPlaces)
        XCTAssertFalse(mapVM.isLoading)
        XCTAssertFalse(mapVM.isBootstrappingPlaces)

        // 3. Source contracts for LivePlanningMapRoot, AuthLoadingView, and SakugaOpening/opening.css
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("mapVM.isLoading || (!mapVM.hasLoadedPlaces && mapVM.places.isEmpty)"))
        XCTAssertTrue(mapRootSource.contains("isLoadingPlaces: placesStillBootstrapping"))
        XCTAssertTrue(mapRootSource.contains("isLoading: placesStillBootstrapping"))

        let saveAppSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/App/SaveApp.swift"),
            encoding: .utf8
        )
        let authStart = try XCTUnwrap(saveAppSource.range(of: "struct AuthLoadingView: View"))
        let authEnd = try XCTUnwrap(saveAppSource.range(of: "private struct SaveInkEntryBrand: View"))
        let authSlice = String(saveAppSource[authStart.lowerBound..<authEnd.lowerBound])
        XCTAssertTrue(authSlice.contains("SavvyMinimalLaunchView()"))
        XCTAssertTrue(authSlice.contains("opening.loading"))
        XCTAssertFalse(authSlice.contains("ProgressView("), "AuthLoadingView must not show a spinning iOS ProgressView")
        XCTAssertFalse(authSlice.contains("稍等一下"), "AuthLoadingView must not show visible loading copy")
        XCTAssertFalse(authSlice.contains(".clipped()"), "AuthLoadingView must not clip the opening view")
        XCTAssertFalse(authSlice.contains(".frame(maxWidth: 400).padding(.horizontal, 16)"))

        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("LiveSavedSkeletonGrid("))
        XCTAssertTrue(librarySource.contains("live.saved.loading"))
        XCTAssertFalse(librarySource.contains("載入收藏…"), "Saved view must use silent Edits skeleton grid instead of loading text")
        XCTAssertFalse(librarySource.contains("Loading saved places…"), "Saved view must use silent Edits skeleton grid instead of loading text")

        let openingCSS = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Resources/SakugaOpening/opening.css"),
            encoding: .utf8
        )
        XCTAssertTrue(openingCSS.contains("--sk-progress-width:min(236px,calc(100vw - 96px))"))
        XCTAssertTrue(openingCSS.contains("margin-top:0"))
        XCTAssertFalse(openingCSS.contains("margin-top:-25px"))
    }

    func testBuild234RolodexLoweredCaptionStreakMenuDynamicEditsPaletteAndAdityaSignOut() throws {
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        // Pure Light EditsPalette (locked to prevent white-on-white inversion on dark-mode devices)
        XCTAssertFalse(librarySource.contains("traits.userInterfaceStyle == .dark"))
        XCTAssertTrue(librarySource.contains("static let canvas = Color.white"))
        XCTAssertTrue(librarySource.contains("Color(hex: \"F2F2F5\")"))
        XCTAssertTrue(librarySource.contains("Color(hex: \"111111\")"))
        XCTAssertTrue(librarySource.contains("Color(hex: \"6E6E73\")"))
        XCTAssertTrue(librarySource.contains("Color(hex: \"E5E5EA\")"))

        // Lowered 3D Rolodex Focused Byte Caption Pill
        XCTAssertTrue(librarySource.contains(".padding(.bottom, 10)"))
        XCTAssertFalse(librarySource.contains(".padding(.bottom, 98)"))

        // Walk Streak row in LiveJourneyMenuListSheet + thinkingContent Grokbot upgrade
        XCTAssertTrue(librarySource.contains("live.journey.menu.streak"))
        XCTAssertTrue(librarySource.contains("打卡連勝"))
        XCTAssertTrue(librarySource.contains("flame.fill"))
        XCTAssertTrue(librarySource.contains("memoryViewModeRaw = \"streak\""))
        XCTAssertTrue(librarySource.contains("activeMemoryViewMode != \"calendar\" && activeMemoryViewMode != \"streak\""))
        XCTAssertTrue(librarySource.contains("SavvyAIAvatar(size: SavvyAIAvatar.headerSize, mood: companionMood)"))
        let thinkingStart = try XCTUnwrap(librarySource.range(of: "private func thinkingContent("))
        let thinkingEnd = try XCTUnwrap(librarySource.range(of: "private func answeredContent(", range: thinkingStart.upperBound..<librarySource.endIndex))
        let thinkingRow = librarySource[thinkingStart.lowerBound..<thinkingEnd.lowerBound]
        XCTAssertFalse(thinkingRow.contains("CompanionEyes("))
        XCTAssertTrue(thinkingRow.contains("LiveThinkingDotsWave()"))

        let profileSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/Views/Profile/ProfileView.swift"),
            encoding: .utf8
        )
        // @AdityaSur11 Clean Sign Out overlay (Savvy Rose-Coral #FF4D6D)
        XCTAssertTrue(profileSource.contains("struct SavvySignOutConfirmationOverlay: View"))
        XCTAssertTrue(profileSource.contains("Color(hex: \"FF4D6D\")"))
        XCTAssertTrue(profileSource.contains("rectangle.portrait.and.arrow.right"))
        XCTAssertTrue(profileSource.contains("rotation3DEffect"))
        XCTAssertTrue(profileSource.contains("profile.signOut.confirm"))
        XCTAssertTrue(profileSource.contains("profile.signOut.cancel"))
        XCTAssertTrue(profileSource.contains("profile.signOut.overlay"))
    }

    func testBuild236TripPlannerHoursHistoryRealisticPromptAndFriendShareEdits() throws {
        // 1. Realistic prompt (no forced 5 slots; enforces neighborhood clustering + opening hours + anti-all-eating rhythm)
        let zhPrompt = LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: 2, language: .traditionalChinese)
        XCTAssertTrue(zhPrompt.contains("2 天"))
        XCTAssertTrue(zhPrompt.contains("3–4 站"))
        XCTAssertTrue(zhPrompt.contains("營業時間"))
        XCTAssertTrue(zhPrompt.contains("最多 2 頓正餐"))
        XCTAssertTrue(zhPrompt.contains("散步"))
        XCTAssertFalse(zhPrompt.contains("上午、午餐、下午咖啡、晚餐與宵夜"))
        XCTAssertLessThanOrEqual(zhPrompt.count, LiveGroundedAssistantClient.maxQueryLength)

        let enPrompt = LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: 2, language: .english)
        XCTAssertTrue(enPrompt.contains("2-day"))
        XCTAssertTrue(enPrompt.contains("3–4 stops/day"))
        XCTAssertTrue(enPrompt.contains("opening hours"))
        XCTAssertTrue(enPrompt.contains("max 2 main meals/day"))
        XCTAssertTrue(enPrompt.contains("non-food"))
        XCTAssertFalse(enPrompt.contains("morning, lunch, afternoon cafe, dinner, and late-night"))
        XCTAssertLessThanOrEqual(enPrompt.count, LiveGroundedAssistantClient.maxQueryLength)

        // 2. Opening hours extraction (direct field + Hours: note fallback) & real lat/lng in request
        let now = Date(timeIntervalSince1970: 1_733_800_000)
        let placeDirectHours = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-000000000001")!,
            name: "興波咖啡 Simple Kaffa",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5295,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: "必點阿里山手沖",
            sourceUrl: nil,
            sourcePlatform: .threads,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.7,
            googlePriceLevel: 2,
            openingHours: "Daily 10:00-17:00",
            createdAt: now
        )
        let placeNoteHours = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-000000000002")!,
            name: "永康牛肉麵",
            address: "台北市大安區金山南路二段31巷17號",
            latitude: 25.0327,
            longitude: 121.5284,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: "紅燒半筋半肉麵\nHours: 11:00-20:50 https://ignore.example/hours",
            sourceUrl: nil,
            sourcePlatform: .instagram,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.5,
            googlePriceLevel: 2,
            openingHours: nil,
            createdAt: now.addingTimeInterval(-60)
        )

        let req = try XCTUnwrap(
            LiveCityDayPlannerAI.buildRequest(
                city: .taipei,
                places: [placeDirectHours, placeNoteHours],
                dayCount: 2,
                language: .traditionalChinese
            )
        )
        let input1 = try XCTUnwrap(req.places.first(where: { $0.id == placeDirectHours.id.uuidString }))
        XCTAssertEqual(try XCTUnwrap(input1.latitude), 25.0442, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(input1.longitude), 121.5295, accuracy: 0.0001)
        XCTAssertEqual(input1.openingHours, "Daily 10:00-17:00")

        let input2 = try XCTUnwrap(req.places.first(where: { $0.id == placeNoteHours.id.uuidString }))
        XCTAssertEqual(input2.openingHours, "11:00-20:50")
        XCTAssertFalse(input2.openingHours?.contains("https://") ?? false)

        // 3. Multi-turn follow-up request & history clamping (max 8 recent valid turns)
        let rawHistory: [SaveAssistantHistoryTurn] = (1...10).map { i in
            SaveAssistantHistoryTurn(role: i.isMultiple(of: 2) ? "assistant" : "user", text: "Turn \(i)")
        } + [
            SaveAssistantHistoryTurn(role: "system", text: "ignored"),
            SaveAssistantHistoryTurn(role: "user", text: "   ")
        ]
        let followUp = try XCTUnwrap(
            LiveCityDayPlannerAI.buildFollowUpRequest(
                followUp: "不要太趕，改排大安區咖啡廳",
                history: rawHistory,
                city: .taipei,
                places: [placeDirectHours, placeNoteHours],
                language: .traditionalChinese
            )
        )
        XCTAssertEqual(followUp.query, "不要太趕，改排大安區咖啡廳")
        XCTAssertEqual(followUp.history?.count, 8)
        XCTAssertEqual(followUp.history?.first?.text, "Turn 3")
        XCTAssertEqual(followUp.history?.last?.text, "Turn 10")

        // 4. Backward-compatible Codable decoding when new fields are omitted
        let legacyJSON = """
        {"query":"Taipei coffee","locale":"en","city":"Taipei","places":[{"id":"p1","name":"Kaffa","address":null,"city":"Taipei","category":"cafe","status":"want_to_go","note":null}]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SaveAssistantQueryRequest.self, from: legacyJSON)
        XCTAssertNil(decoded.history)
        XCTAssertNil(decoded.places.first?.latitude)
        XCTAssertNil(decoded.places.first?.longitude)
        XCTAssertNil(decoded.places.first?.openingHours)

        // 5. Source contracts for unified Trip AI handoff & Edits Monochrome FriendShareReceiptView
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(librarySource.contains("依地理動線排列"))
        XCTAssertFalse(librarySource.contains("private func aiResultCard("), "Static one-shot AI text wall must be removed from LiveCityDayPlannerSheet")
        XCTAssertFalse(librarySource.contains("live.planner.ai.discuss"), "Standalone AI trip discussion button must not appear inside LiveCityDayPlannerSheet")
        XCTAssertFalse(librarySource.contains("Gemini AI 排行程"), "Standalone Gemini AI Day Plan row must not appear in LiveJourneyMenuListSheet")
        XCTAssertFalse(librarySource.contains("live.journey.menu.aiPlan"), "Standalone AI Day Plan menu ID must not appear in LiveJourneyMenuListSheet")

        let contentSource = try String(
            contentsOf: rootDir.appendingPathComponent("SAV-E/App/ContentView.swift"),
            encoding: .utf8
        )
        let shareStart = try XCTUnwrap(contentSource.range(of: "struct FriendShareReceiptView: View"))
        let shareEnd = try XCTUnwrap(contentSource.range(of: "struct MapDrawerActionErrorAlert: ViewModifier"))
        let shareSlice = String(contentSource[shareStart.lowerBound..<shareEnd.lowerBound])
        XCTAssertFalse(shareSlice.contains("saveCream"))
        XCTAssertFalse(shareSlice.contains("savePaper"))
        XCTAssertFalse(shareSlice.contains("saveCoral"))
        XCTAssertFalse(shareSlice.contains("saveHoney"))
        XCTAssertFalse(shareSlice.contains(".borderedProminent"))
        XCTAssertTrue(shareSlice.contains("friendShareReceipt.loading"))
        XCTAssertTrue(shareSlice.contains("friendShareReceipt.sender"))
        XCTAssertTrue(shareSlice.contains("friendShareReceipt.note"))
        XCTAssertTrue(shareSlice.contains("friendShareReceipt.save"))
        XCTAssertTrue(shareSlice.contains("friendShareReceipt.openMaps"))
        XCTAssertTrue(shareSlice.contains("safeHeroPhotoURL"))
    }

    func testBuild236UnifiedSearchAIConversationMultiTurnAndTripsHandoff() throws {
        // 1. Exact quick refinement chips (ZH & EN)
        XCTAssertEqual(
            LiveUnifiedSearchConversation.refinementChips(language: .traditionalChinese),
            ["不要太趕", "多加散步/逛街", "換成咖啡廳", "集中在同一區"]
        )
        XCTAssertEqual(
            LiveUnifiedSearchConversation.refinementChips(language: .english),
            ["Less rushed", "Add walking & browsing", "Swap in cafes", "Keep in one area"]
        )

        // 2. Multi-turn request includes history (excluding errors, clamped to 8), real lat/lng, openingHours, and inferred city continuity
        let now = Date(timeIntervalSince1970: 1_733_800_000)
        let taipeiCafe = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-100000000001")!,
            name: "興波咖啡 Simple Kaffa",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5295,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: "手沖阿里山\nSource URL: https://private.example/secret",
            sourceUrl: nil,
            sourcePlatform: .threads,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.7,
            googlePriceLevel: 2,
            openingHours: "10:00-17:00",
            createdAt: now
        )
        let taipeiWalk = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-100000000002")!,
            name: "華山1914文創園區",
            address: "台北市中正區八德路一段1號",
            latitude: 25.0441,
            longitude: 121.5294,
            googlePlaceId: nil,
            category: .attraction,
            status: .wantToGo,
            rating: nil,
            note: "看展覽散步\nHours: 09:30-21:00 https://ignore.example/hours",
            sourceUrl: nil,
            sourcePlatform: .instagram,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.5,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: now.addingTimeInterval(-60)
        )

        var turns: [LiveUnifiedSearchChatTurn] = [
            LiveUnifiedSearchChatTurn(role: .user, text: "幫我從收藏安排台北 2 天順路行程"),
            LiveUnifiedSearchChatTurn(role: .assistant, text: "Day 1 中正區：興波咖啡 → 華山散步"),
            LiveUnifiedSearchChatTurn(role: .assistant, text: "error ignored", isError: true, retryQuery: "retry")
        ]
        for idx in 1...8 {
            turns.append(
                LiveUnifiedSearchChatTurn(
                    role: idx.isMultiple(of: 2) ? .assistant : .user,
                    text: "Follow-up \(idx)"
                )
            )
        }

        let followUpRequest = try XCTUnwrap(
            LiveUnifiedSearchConversation.buildAssistantRequest(
                query: "不要太趕",
                places: [taipeiCafe, taipeiWalk],
                language: .traditionalChinese,
                activeCity: .all,
                turns: turns
            )
        )
        XCTAssertEqual(followUpRequest.query, "不要太趕")
        XCTAssertEqual(followUpRequest.city, "Taipei", "Follow-up turn must preserve inferred city from earlier user turn")
        XCTAssertEqual(followUpRequest.history?.count, 8, "History must clamp to 8 valid recent turns")
        XCTAssertFalse(followUpRequest.history?.contains(where: { $0.text == "error ignored" }) ?? true)
        XCTAssertEqual(followUpRequest.history?.first?.text, "Follow-up 1")
        XCTAssertEqual(followUpRequest.history?.last?.text, "Follow-up 8")

        let cafeInput = try XCTUnwrap(followUpRequest.places.first(where: { $0.id == taipeiCafe.id.uuidString }))
        XCTAssertEqual(try XCTUnwrap(cafeInput.latitude), 25.0442, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(cafeInput.longitude), 121.5295, accuracy: 0.0001)
        XCTAssertEqual(cafeInput.openingHours, "10:00-17:00")
        XCTAssertFalse(cafeInput.note?.contains("https://") ?? false)

        let walkInput = try XCTUnwrap(followUpRequest.places.first(where: { $0.id == taipeiWalk.id.uuidString }))
        XCTAssertEqual(walkInput.openingHours, "09:30-21:00")

        // 3. Defense-in-depth grounding sanitizer drops forged IDs & non-HTTPS grounding while preserving valid taxi card
        let response = SaveAssistantQueryResponse(
            answer: "已幫你放慢節奏，下午就在華山附近喝杯咖啡再散步。",
            matchedPlaceIds: [taipeiCafe.id.uuidString, UUID().uuidString],
            detectedUrl: nil,
            taxiCard: SaveAssistantTaxiCard(
                placeId: taipeiCafe.id.uuidString,
                localName: "興波咖啡 Simple Kaffa",
                localAddress: "台北市中正區忠孝東路二段27號"
            ),
            mode: "gemini",
            model: "gemini-2.5-flash",
            groundingPlaces: [
                LiveAssistantGroundingPlace(title: "Simple Kaffa", uri: "https://maps.google.com/?cid=123", placeId: "ChIJ1"),
                LiveAssistantGroundingPlace(title: "Unsafe", uri: "http://evil.example/x", placeId: "ChIJ2")
            ]
        )
        let sanitized = LiveUnifiedSearchConversation.sanitizeResponse(
            response,
            query: "不要太趕",
            places: [taipeiCafe, taipeiWalk],
            language: .traditionalChinese
        )
        XCTAssertEqual(sanitized.matches.map(\.id), [taipeiCafe.id])
        XCTAssertEqual(sanitized.taxiCard?.place.id, taipeiCafe.id)
        XCTAssertEqual(sanitized.groundingPlaces.count, 1)
        XCTAssertEqual(sanitized.groundingPlaces.first?.title, "Simple Kaffa")

        // 3b. Defense-in-depth JSON-envelope unwrap (never leaks raw "matchedPlaceIds" / "taxiCard" into chat bubbles)
        let fencedJSONWithLiteralNewline = """
        ```json
        {
          "answer": "Day 1（中正區）
        • 10:30 興波咖啡 Simple Kaffa
        • 13:00 華山1914文創園區散步",
          "matchedPlaceIds": ["\(taipeiCafe.id.uuidString)"],
          "taxiCard": null
        }
        ```
        """
        let leakedResp = SaveAssistantQueryResponse(
            answer: fencedJSONWithLiteralNewline,
            matchedPlaceIds: [taipeiCafe.id.uuidString],
            detectedUrl: nil,
            taxiCard: nil,
            mode: "gemini",
            model: "gemini-2.5-flash",
            groundingPlaces: nil
        )
        let unwrappedReply = LiveUnifiedSearchConversation.sanitizeResponse(
            leakedResp,
            query: "台北行程",
            places: [taipeiCafe, taipeiWalk],
            language: .traditionalChinese
        )
        XCTAssertTrue(unwrappedReply.answer.contains("興波咖啡 Simple Kaffa"))
        XCTAssertFalse(unwrappedReply.answer.contains("matchedPlaceIds"))
        XCTAssertFalse(unwrappedReply.answer.contains("taxiCard"))
        XCTAssertFalse(unwrappedReply.answer.contains("```"))

        // Truncated JSON envelope still extracts clean prose and never leaks JSON keys
        let truncatedEnvelope = """
        {"answer": "建議下午先去華山逛展，傍晚再吃晚餐。", "matchedPlaceIds": ["\(taipeiWalk.id.uuidString)"
        """
        let unwrappedTruncated = LiveGroundedAssistantClient.unwrapJSONEnvelopeAnswerIfNeeded(truncatedEnvelope)
        XCTAssertEqual(unwrappedTruncated, "建議下午先去華山逛展，傍晚再吃晚餐。")

        // Plain human prose passes through untouched
        XCTAssertEqual(
            LiveGroundedAssistantClient.unwrapJSONEnvelopeAnswerIfNeeded("興波咖啡早上 10 點開門，建議避開週末排隊。"),
            "興波咖啡早上 10 點開門，建議避開週末排隊。"
        )

        // 4. Unified Search + Savvy AI trip prompt chip expands to realistic anti-all-eating prompt
        let tripChipReq = try XCTUnwrap(
            LiveUnifiedSearchConversation.buildAssistantRequest(
                query: "台北 2 天順路行程",
                places: [taipeiCafe, taipeiWalk],
                language: .traditionalChinese,
                activeCity: .all,
                turns: []
            )
        )
        XCTAssertEqual(tripChipReq.city, "Taipei")
        XCTAssertTrue(tripChipReq.query.contains("3–4 站"))
        XCTAssertTrue(tripChipReq.query.contains("最多 2 頓正餐"))

        // 5. Source contracts: ALL AI search & trip planning lives purely inside unified Bottom Search + Savvy AI
        let rootDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapRootSource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"),
            encoding: .utf8
        )
        let librarySource = try String(
            contentsOf: rootDir.appendingPathComponent("Prototypes/DatePlanDemo/Main/LivePlanningLibrary.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mapRootSource.contains("struct LiveUnifiedSearchAIConversationSheet: View"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.newChat"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.refinementChips"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.taxiCard"))
        XCTAssertTrue(mapRootSource.contains("live.searchAI.collapse"))
        XCTAssertTrue(mapRootSource.contains("isUnifiedAIChatExpanded"))
        XCTAssertTrue(mapRootSource.contains("scrollDismissesKeyboard(.interactively)"))
        XCTAssertTrue(mapRootSource.contains("ScrollView(.vertical, showsIndicators: true)"))
        XCTAssertTrue(mapRootSource.contains("unifiedChatTurns = []"))
        XCTAssertTrue(mapRootSource.contains("unifiedChatCityContext = .all"))
        XCTAssertFalse(mapRootSource.contains("onLaunchAIPlan"), "Standalone AI launch closure must be removed from LivePlanningMapRoot")
        XCTAssertFalse(mapRootSource.contains("onDiscussWithAI"), "Standalone Trips AI handoff closure must be removed from LivePlanningMapRoot")
        if let convStart = mapRootSource.range(of: "struct LiveUnifiedSearchAIConversationSheet: View") {
            let convSlice = String(mapRootSource[convStart.lowerBound...])
            XCTAssertFalse(convSlice.contains(".simultaneousGesture("), "Conversation ScrollView must not have a competing simultaneousGesture")
        }
        XCTAssertTrue(librarySource.contains("live.searchAI.resumeChat"))
        XCTAssertTrue(librarySource.contains("unwrapJSONEnvelopeAnswerIfNeeded"))
        XCTAssertFalse(librarySource.contains("Gemini AI 排行程"), "Standalone Gemini AI Day Plan button must be removed")
        XCTAssertFalse(librarySource.contains("Gemini AI Day Plan"), "Standalone Gemini AI Day Plan button must be removed")
        XCTAssertFalse(librarySource.contains("live.planner.ai.discuss"), "Standalone LiveCityDayPlannerSheet AI button must be removed")
        XCTAssertFalse(librarySource.contains("onLaunchAIPlan"), "Dead onLaunchAIPlan parameter must be removed from LiveJourneyMenuListSheet")
        XCTAssertFalse(librarySource.contains("onDiscussWithAI"), "Dead onDiscussWithAI parameter must be removed from LiveCityDayPlannerSheet & LiveTripsHomeView")
        XCTAssertTrue(librarySource.contains("\"台北 2 天順路行程\""))
        XCTAssertTrue(librarySource.contains("\"上海一日散步行程\""))
    }

    func testBuild236UnifiedSearchAIChatVisualProof() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-build236-chat.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        let now = Date(timeIntervalSince1970: 1_733_800_000)
        let kaffa = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-200000000001")!,
            name: "興波咖啡 Simple Kaffa",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5295,
            googlePlaceId: nil,
            category: .cafe,
            status: .wantToGo,
            rating: nil,
            note: "手沖阿里山",
            sourceUrl: nil,
            sourcePlatform: .threads,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.7,
            googlePriceLevel: 2,
            openingHours: "10:00-17:00",
            createdAt: now
        )
        let huashan = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-200000000002")!,
            name: "華山1914文創園區",
            address: "台北市中正區八德路一段1號",
            latitude: 25.0441,
            longitude: 121.5294,
            googlePlaceId: nil,
            category: .attraction,
            status: .wantToGo,
            rating: nil,
            note: "散步看展",
            sourceUrl: nil,
            sourcePlatform: .instagram,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.6,
            googlePriceLevel: nil,
            openingHours: "09:30-21:00",
            createdAt: now.addingTimeInterval(-60)
        )
        let yongkang = Place(
            id: UUID(uuidString: "00000000-0000-4000-8236-200000000003")!,
            name: "永康牛肉麵",
            address: "台北市大安區金山南路二段31巷17號",
            latitude: 25.0327,
            longitude: 121.5284,
            googlePlaceId: nil,
            category: .food,
            status: .wantToGo,
            rating: nil,
            note: "紅燒半筋半肉麵",
            sourceUrl: nil,
            sourcePlatform: .threads,
            coordinateSystem: .wgs84,
            sourceImageUrl: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: 4.5,
            googlePriceLevel: 2,
            openingHours: "11:00-20:50",
            createdAt: now.addingTimeInterval(-120)
        )
        let samplePlaces = [kaffa, huashan, yongkang]

        let multiTurns: [LiveUnifiedSearchChatTurn] = [
            LiveUnifiedSearchChatTurn(
                role: .user,
                text: "幫我從台北收藏排 2 天順路行程，每天 3–4 站、不要全程一直吃"
            ),
            LiveUnifiedSearchChatTurn(
                role: .assistant,
                text: "Day 1（中正・華山生活圈）\n• 10:30 興波咖啡 Simple Kaffa（10:00 開門，先喝手沖）\n• 12:30 華山1914文創園區散步看展（步行 3 分鐘）\n• 17:30 永康牛肉麵晚餐（離峰少排隊）",
                matchedPlaceIDs: [kaffa.id, huashan.id, yongkang.id]
            ),
            LiveUnifiedSearchChatTurn(
                role: .user,
                text: "不要太趕"
            ),
            LiveUnifiedSearchChatTurn(
                role: .assistant,
                text: "沒問題，把上午拉鬆到 11:00 出門：先在興波咖啡慢坐一小時，再去華山逛小店與看展，傍晚順路去永康街吃碗牛肉麵收尾，全程不繞路。",
                matchedPlaceIDs: [kaffa.id, huashan.id],
                taxiCard: LiveGroundedTaxiCard(
                    place: kaffa,
                    localName: "興波咖啡 Simple Kaffa",
                    localAddress: "台北市中正區忠孝東路二段27號"
                )
            )
        ]

        let thinkingTurns: [LiveUnifiedSearchChatTurn] = Array(multiTurns.prefix(2)) + [
            LiveUnifiedSearchChatTurn(role: .user, text: "多加散步/逛街")
        ]

        @ViewBuilder
        func phoneFrame<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .padding(.leading, 4)

                content()
                    .frame(width: 393, height: 844, alignment: .bottom)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 42, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 42, style: .continuous)
                            .stroke(Color.black.opacity(0.09), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            }
        }

        let panel1 = phoneFrame(title: "1. Large Full-Height Scrollable AI Chat + Top Ear Clearance") {
            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("旅程")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text("台北 · 3 間收藏")
                        .font(.subheadline)
                        .foregroundStyle(EditsPalette.muted)
                    Spacer()
                }
                .padding(.top, 64)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // Top status clock + top-right Ampersand black corner ear to verify zero collision
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        LiveAmpersandStatusClock(
                            isShiftedLeft: false,
                            topSafeAreaInset: 54,
                            fixedDate: Date(timeIntervalSince1970: 1_733_800_000)
                        )
                        Spacer(minLength: 0)
                        LiveTopRightSettingsEar(
                            isExpanded: .constant(false),
                            pendingReviewCount: 0,
                            topSafeAreaInset: 54,
                            expandedWidth: 272,
                            onOpenAccount: {},
                            onOpenPaywall: {},
                            onOpenReviewInbox: {}
                        )
                    }
                    Spacer(minLength: 0)
                }

                Color.black.opacity(0.14)

                VStack(spacing: 8) {
                    LiveUnifiedSearchAIConversationSheet(
                        turns: multiTurns,
                        places: samplePlaces,
                        aiState: .answered(
                            query: "不要太趕",
                            answer: multiTurns.last?.text ?? "",
                            matchedPlaceIDs: [kaffa.id, huashan.id],
                            groundingPlaces: [],
                            detectedURL: nil
                        ),
                        activeCity: .taipei,
                        isKeyboardFocused: false,
                        onSendFollowUp: { _ in },
                        onStopAI: {},
                        onNewChat: {},
                        onDismissKeyboard: {},
                        onOpenPlace: { _ in },
                        onCaptureURL: { _ in },
                        onDismiss: {}
                    )
                    .padding(.top, 66)
                    .padding(.horizontal, 12)

                    // Real white Liquid Glass expanded bottom search+AI pill with black Grokbot avatar
                    LiveUnifiedBottomSearchBar(
                        query: .constant(""),
                        aiState: .answered(
                            query: "不要太趕",
                            answer: multiTurns.last?.text ?? "",
                            matchedPlaceIDs: [kaffa.id, huashan.id],
                            groundingPlaces: [],
                            detectedURL: nil
                        ),
                        onClear: {},
                        onAskSavvy: {},
                        onStopAI: {},
                        onDismiss: {}
                    )
                    .background(Color.white, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 22)
                }
            }
        }

        let panel2 = phoneFrame(title: "2. Compact Search + Resume AI Chat Pill + Trip Chips") {
            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("旅程")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text("台北 · 3 間收藏")
                        .font(.subheadline)
                        .foregroundStyle(EditsPalette.muted)
                    Spacer()
                }
                .padding(.top, 64)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        LiveAmpersandStatusClock(
                            isShiftedLeft: false,
                            topSafeAreaInset: 54,
                            fixedDate: Date(timeIntervalSince1970: 1_733_800_000)
                        )
                        Spacer(minLength: 0)
                        LiveTopRightSettingsEar(
                            isExpanded: .constant(false),
                            pendingReviewCount: 0,
                            topSafeAreaInset: 54,
                            expandedWidth: 272,
                            onOpenAccount: {},
                            onOpenPaywall: {},
                            onOpenReviewInbox: {}
                        )
                    }
                    Spacer(minLength: 0)
                }

                Color.black.opacity(0.10)

                VStack(spacing: 10) {
                    LiveUnifiedSearchAIUpwardSheet(
                        query: "",
                        places: samplePlaces,
                        aiState: .idle,
                        prefersTripPrompts: true,
                        resumableChatTurnCount: multiTurns.count,
                        onResumeChat: {},
                        onSelectPrompt: { _ in },
                        onAskSavvy: { _ in },
                        onStopAI: {},
                        onResetToSearch: {},
                        onOpenPlace: { _ in },
                        onOpenCityPlanner: { _ in },
                        onCaptureURL: { _ in },
                        onDismiss: {}
                    )
                    .padding(.horizontal, 16)

                    LiveUnifiedBottomSearchBar(
                        query: .constant(""),
                        aiState: .idle,
                        onClear: {},
                        onAskSavvy: {},
                        onStopAI: {},
                        onDismiss: {}
                    )
                    .background(Color.white, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 22)
                }
            }
        }

        let composite = HStack(alignment: .top, spacing: 24) {
            panel1
            panel2
        }
        .padding(24)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, language)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)

        let size = CGSize(width: 858, height: 922)
        let host = UIHostingController(rootView: composite)
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 900_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Color(hex: "EFEFF4")).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(complete, "UIKit reported an incomplete Build 236 unified chat render")
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 10_000)

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("build236-unified-chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outURL = directory.appendingPathComponent("54-build237-large-scrollable-ai-chat.png")
        try png.write(to: outURL, options: .atomic)
        print("LIVE_BUILD237_LARGE_CHAT_PROOF \(outURL.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host")
#endif
    }

    func testBuild236ShareAndTripDiscussComponentProof() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-build236.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        let now = Date(timeIntervalSince1970: 1_733_800_000)
        let fullCatalog = LiveBundledBusinessPhoto.catalog
        let matchedCatalog = fullCatalog.filter { $0.fileURL != nil && $0.point.count >= 2 }
        let catalog = matchedCatalog.isEmpty ? fullCatalog : matchedCatalog
        let taipeiPlaces: [Place] = (0..<24).map { idx in
            let entry = catalog.isEmpty ? nil : catalog[idx % catalog.count]
            let name = entry?.name ?? "台北精選店 \(idx + 1)"
            let address = entry?.streetAddress ?? "台北市大安區仁愛路四段\(idx + 1)號"
            let lat = (entry?.point.count ?? 0) >= 2 ? entry!.point[1] : 25.033 + Double(idx) * 0.001
            let lon = (entry?.point.count ?? 0) >= 2 ? entry!.point[0] : 121.543 + Double(idx) * 0.001
            return Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8236-000000000%03d", idx + 1))!,
                name: name,
                address: address,
                latitude: lat,
                longitude: lon,
                googlePlaceId: nil,
                category: idx.isMultiple(of: 2) ? .food : .cafe,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: 4.6,
                googlePriceLevel: 2,
                openingHours: "11:00–20:30",
                createdAt: now.addingTimeInterval(Double(24 - idx) * 60)
            )
        }

        let sampleReceipt = SharedPlaceReceipt(
            code: "AbC123_x",
            payload: SharedPlaceData(
                id: "simple-kaffa-taipei",
                name: "興波咖啡 Simple Kaffa",
                address: "台北市中正區忠孝東路二段27號",
                lat: 25.0442,
                lng: 121.5295,
                category: "咖啡",
                rating: 4.7,
                reviewCount: 2840,
                priceRange: "$$",
                hours: "每日 10:00 – 17:00",
                sourceLabel: "Threads",
                sourceURL: "https://www.threads.com/@taipei_coffee/post/SimpleKaffa01",
                photoURLs: [],
                note: "華山旁邊最強手沖！必點阿里山淺焙與皺皺半熟蜂蜜蛋糕，平日早點去坐吧台。"
            ),
            sourcePlaceID: nil,
            expiresAt: nil,
            sender: SharedPlaceSender(displayName: "Mina", handle: "mina")
        )

        @ViewBuilder
        func phoneFrame<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .padding(.leading, 4)

                content()
                    .frame(width: 393, height: 844, alignment: .top)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 42, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 42, style: .continuous)
                            .stroke(Color.black.opacity(0.09), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            }
        }

        let panel1 = phoneFrame(title: "1. 好友分享 · Edits Monochrome Light") {
            FriendShareReceiptView(
                destination: .embedded(sampleReceipt.payload),
                onSave: { _ in throw CancellationError() },
                initialReceiptForPreview: sampleReceipt
            )
        }

        let panel2 = phoneFrame(title: "2. 台北 順路行程 · 純地理動線清單") {
            LiveCityDayPlannerSheet(
                city: .taipei,
                places: taipeiPlaces,
                onOpenPlace: { _ in },
                onClose: {},
                initialSelectedDays: 2
            )
        }

        let composite = HStack(alignment: .top, spacing: 24) {
            panel1
            panel2
        }
        .padding(24)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, language)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)

        let size = CGSize(width: 858, height: 922)
        let host = UIHostingController(rootView: composite)
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 800_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Color(hex: "EFEFF4")).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(complete, "UIKit reported an incomplete Build 236 render")
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 10_000)

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("build236-share-trip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outURL = directory.appendingPathComponent("50-build236-share-and-trip-chat.png")
        try png.write(to: outURL, options: .atomic)
        print("LIVE_BUILD236_PROOF \(outURL.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host")
#endif
    }

    func testBuild234RolodexLowAndAdityaSignOutComponentProof() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-build234.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        let now = Date(timeIntervalSince1970: 1_733_700_000)
        let fullCatalog = LiveBundledBusinessPhoto.catalog
        let matchedCatalog: [LiveBundledBusinessPhoto] = fullCatalog.filter { entry in
            guard entry.fileURL != nil, entry.point.count >= 2 else { return false }
            let probe = Place(
                id: UUID(),
                name: entry.name,
                address: entry.streetAddress,
                latitude: entry.point[1],
                longitude: entry.point[0],
                googlePlaceId: nil,
                category: .food,
                status: .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now
            )
            return LiveBundledBusinessPhoto.match(probe, in: fullCatalog) != nil
        }
        let catalog = matchedCatalog.isEmpty ? fullCatalog : matchedCatalog
        let samplePlaces: [Place] = (0..<9).map { idx in
            let entry = catalog.isEmpty ? nil : catalog[idx % catalog.count]
            let name = entry?.name ?? "台北好店 \(idx + 1)"
            let address = entry?.streetAddress ?? "台北市大安區仁愛路四段\(idx + 1)號"
            let lat = (entry?.point.count ?? 0) >= 2 ? entry!.point[1] : 25.033 + Double(idx) * 0.002
            let lon = (entry?.point.count ?? 0) >= 2 ? entry!.point[0] : 121.543 + Double(idx) * 0.001
            return Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8234-000000000%03d", idx + 1))!,
                name: name,
                address: address,
                latitude: lat,
                longitude: lon,
                googlePlaceId: nil,
                category: idx.isMultiple(of: 2) ? .food : .cafe,
                status: idx.isMultiple(of: 3) ? .visited : .wantToGo,
                rating: nil,
                note: nil,
                sourceUrl: nil,
                sourcePlatform: .threads,
                coordinateSystem: .wgs84,
                sourceImageUrl: nil,
                extractedDishes: nil,
                priceRange: nil,
                recommender: nil,
                googleRating: nil,
                googlePriceLevel: nil,
                openingHours: nil,
                createdAt: now.addingTimeInterval(Double(9 - idx) * 120)
            )
        }

        @ViewBuilder
        func phoneFrame<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6E73"))
                    .padding(.leading, 4)

                content()
                    .frame(width: 393, height: 844, alignment: .top)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 42, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 42, style: .continuous)
                            .stroke(Color.black.opacity(0.09), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            }
        }

        let panel1 = phoneFrame(title: "1. 3D 翻碟 · Caption Pill Lowered Above Navbar") {
            VStack(spacing: 0) {
                HStack {
                    Text("收藏")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(hex: "111111"))
                        .frame(width: 36, height: 36)
                        .background(Color(hex: "F2F2F5"), in: Circle())
                }
                .padding(.horizontal, 18)
                .padding(.top, 52)
                .padding(.bottom, 6)

                LivePlanningLibraryView(
                    places: samplePlaces,
                    isLoading: false,
                    onOpen: { _ in },
                    onCapture: {},
                    sharedQuery: .constant(""),
                    isSearchBarVisible: false,
                    overrideViewMode: .rolodex,
                    initialRolodexFocusedIndex: 0
                )

                // Simulated bottom navbar so visual spacing right above dock is verified
                HStack(spacing: 10) {
                    HStack(spacing: 18) {
                        Image(systemName: "bookmark.fill").foregroundStyle(Color(hex: "111111"))
                        Image(systemName: "map").foregroundStyle(Color(hex: "6E6E73"))
                        Image(systemName: "figure.walk").foregroundStyle(Color(hex: "6E6E73"))
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 22)
                    .frame(height: 52)
                    .background(Color(hex: "F2F2F5"), in: Capsule())

                    Spacer()

                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(hex: "111111"))
                        .frame(width: 52, height: 52)
                        .background(Color(hex: "F2F2F5"), in: Circle())
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 22)
            }
        }

        let panel2 = phoneFrame(title: "2. @AdityaSur11 Clean Sign Out + Theme Row") {
            ZStack {
                ProfileView(
                    savedPlaces: samplePlaces,
                    opensAccountSettings: true,
                    compactAccountOnly: true,
                    previewOfflineVaultPlaces: Array(samplePlaces.prefix(5)),
                    requestsConnections: .constant(false)
                )

                SavvySignOutConfirmationOverlay(
                    onConfirm: {},
                    onCancel: {},
                    initialSettledForPreview: true
                )
            }
        }

        let composite = HStack(alignment: .top, spacing: 24) {
            panel1
            panel2
        }
        .padding(24)
        .background(Color(hex: "EFEFF4"))
        .environment(\.appLanguageSettings, language)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)

        let size = CGSize(width: 858, height: 922)
        let host = UIHostingController(rootView: composite)
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = UIColor(Color(hex: "EFEFF4"))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 900_000_000)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Color(hex: "EFEFF4")).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(complete, "UIKit reported an incomplete Build 234 render")
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 10_000)

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("build234-rolodex-signout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outURL = directory.appendingPathComponent("48-build234-rolodex-low-and-aditya-signout.png")
        try png.write(to: outURL, options: .atomic)
        print("LIVE_BUILD234_PROOF \(outURL.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host")
#endif
    }

    private func recordComponent<Content: View>(
        _ name: String, dynamicTypeSize: DynamicTypeSize = .large,
        fullBleed: Bool = false,
        size: CGSize = CGSize(width: 393, height: 852),
        beforeCapture: (@MainActor () async throws -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive },
            "Component proof requires the simulator test host's foreground UIWindowScene"
        )
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("live-planning-ui-proof", isDirectory: true)
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // Read-only, isolated defaults: no standard preference is read or changed. A fresh
        // suite has no app language value, so the injected supported language determines it.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "live-planning-proof.\(UUID().uuidString)"))
        let language = AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] })
        XCTAssertEqual(language.language, .traditionalChinese)

        for (label, scheme, style) in [
            ("light", ColorScheme.light, UIUserInterfaceStyle.light),
            ("dark", ColorScheme.dark, UIUserInterfaceStyle.dark)
        ] {
            let root = ZStack {
                DateTheme.canvas.ignoresSafeArea()
                if fullBleed {
                    content()
                } else {
                    content().padding(16)
                }
            }
            .frame(width: size.width, height: size.height)
            .environment(\.appLanguageSettings, language)
            .environment(\.locale, Locale(identifier: "zh-Hant"))
            .environment(\.dynamicTypeSize, dynamicTypeSize)
            .environment(\.colorScheme, scheme)
            .preferredColorScheme(scheme)
            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = style
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
            window.rootViewController = host
            window.isHidden = false
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.backgroundColor = UIColor(DateTheme.canvas)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            // Yield to UIKit/SwiftUI so TextField and the lazy collection actually mount.
            let settleDelay: UInt64 = ["map-heat-zones", "map-heat-zones-clean", "map-pins-photos-without-tap", "map-overview-photo-stack-muted"].contains(name)
                ? 2_200_000_000
                : (["place-detail", "place-detail-social-taxi-note", "place-detail-clean-private-note", "friends-map", "saved-grid-and-tab-order", "onboarding-cutout-v2", "signin-cutout", "paywall-edits-v2", "trips-gemini-ai-planner", "unified-profile-sheet"].contains(name) ? 800_000_000 : 150_000_000)
            try await Task.sleep(nanoseconds: settleDelay)
            try await beforeCapture?()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            XCTAssertTrue(host.view.window === window)
            XCTAssertEqual(host.view.bounds.size, size)
            XCTAssertEqual(host.traitCollection.userInterfaceStyle, style)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            format.preferredRange = .standard
            var complete = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor(DateTheme.canvas).resolvedColor(with: host.traitCollection).setFill()
                context.cgContext.fill(CGRect(origin: .zero, size: size))
                complete = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            XCTAssertTrue(complete, "UIKit reported an incomplete \(name)/\(label) hierarchy draw")
            try assertVisibleRender(image, expectedSize: size)
            let png = try XCTUnwrap(image.pngData())
            XCTAssertGreaterThan(png.count, 1_024, "A valid component capture must contain image content")
            let filename = "component-only-\(name)-\(label)-\(Int(size.width))x\(Int(size.height))pt-2x.png"
            try png.write(to: directory.appendingPathComponent(filename), options: .atomic)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = filename
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let receipt = XCTAttachment(string: "Component-only proof; real views, synthetic URL-free Places; "
            + "UIKit drawHierarchy; 393x852 points at 2x; Dynamic Type large; zh-Hant; "
            + "light and dark. Not full-app UI, live data, interaction or account proof. Output: \(directory.path)")
        receipt.name = "component-only-\(name)-receipt"
        receipt.lifetime = .keepAlways
        add(receipt)
        print("LIVE_PLANNING_COMPONENT_PROOF \(directory.path)")
#else
        throw XCTSkip("Component render proof runs only in the simulator test host; no device windows")
#endif
    }

    private func assertVisibleRender(_ image: UIImage, expectedSize: CGSize = CGSize(width: 393, height: 852)) throws {
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cgImage.width, Int(expectedSize.width * 2))
        XCTAssertEqual(cgImage.height, Int(expectedSize.height * 2))
        // A broad content check, not a visual baseline: reject uniform/empty canvases.
        let width = 64, height = 128
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        XCTAssertTrue(rendered)
        var darkest = 255, lightest = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let brightness = (Int(pixels[offset]) + Int(pixels[offset + 1]) + Int(pixels[offset + 2])) / 3
            darkest = min(darkest, brightness)
            lightest = max(lightest, brightness)
        }
        XCTAssertGreaterThan(lightest - darkest, 32, "Capture must contain visible foreground content")
    }

    private var fixtures: [Place] {
        let names = ["測試咖啡店", "測試公園", "測試餐廳", "測試書店"]
        let categories: [PlaceCategory] = [.cafe, .attraction, .food, .shopping]
        return names.indices.map { index in
            Place(id: UUID(uuidString: "00000000-0000-4000-8000-00000000000\(index + 1)")!,
                  name: names[index], address: "測試街 \(index + 1) 號",
                  latitude: 25.03 + Double(index) * 0.001, longitude: 121.54,
                  googlePlaceId: nil, category: categories[index],
                  status: index.isMultiple(of: 2) ? .wantToGo : .visited,
                  rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                  coordinateSystem: .wgs84, sourceImageUrl: nil, extractedDishes: nil,
                  priceRange: nil, recommender: nil, googleRating: nil,
                  googlePriceLevel: nil, openingHours: nil,
                  createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        }
    }

    func testLiveMapLoupePhysicsIsMonotonicBoundedAndRespectsReduceMotion() {
        let radius: CGFloat = 120
        var prev = LiveMapLoupePhysics.evaluate(distance: 0, radius: radius, reduceMotion: false)
        XCTAssertEqual(prev.scale, LiveMapLoupePhysics.peakScale, accuracy: 0.0001)
        XCTAssertEqual(prev.focusWeight, 1.0, accuracy: 0.0001)

        for step in stride(from: 0.0, through: 240.0, by: 3.0) {
            let d = CGFloat(step)
            let eval = LiveMapLoupePhysics.evaluate(distance: d, radius: radius, reduceMotion: false)
            XCTAssertGreaterThanOrEqual(eval.scale, LiveMapLoupePhysics.minOuterScale - 0.0001)
            XCTAssertLessThanOrEqual(eval.scale, LiveMapLoupePhysics.peakScale + 0.0001)
            XCTAssertGreaterThanOrEqual(eval.focusWeight, 0)
            XCTAssertLessThanOrEqual(eval.focusWeight, 1)
            XCTAssertLessThanOrEqual(eval.scale, prev.scale + 0.0001)
            XCTAssertLessThanOrEqual(eval.focusWeight, prev.focusWeight + 0.0001)
            prev = eval

            let reduced = LiveMapLoupePhysics.evaluate(distance: d, radius: radius, reduceMotion: true)
            XCTAssertEqual(reduced.scale, 1.0, accuracy: 0.0001)
            XCTAssertEqual(reduced.focusWeight, 0.0, accuracy: 0.0001)
        }

        for hostile in [CGFloat.nan, -40, .infinity, -.infinity] {
            let eval = LiveMapLoupePhysics.evaluate(distance: hostile, radius: radius, reduceMotion: false)
            XCTAssertTrue(eval.scale.isFinite)
            XCTAssertGreaterThanOrEqual(eval.scale, LiveMapLoupePhysics.minOuterScale - 0.0001)
            XCTAssertLessThanOrEqual(eval.scale, LiveMapLoupePhysics.peakScale + 0.0001)
        }
        XCTAssertEqual(LiveMapLoupePhysics.evaluate(distance: 10, radius: 0, reduceMotion: false).scale, 1.0, accuracy: 0.0001)
    }

    func testLiveMapLoupeFocusResolverEnforcesHysteresisPriorityAndRelease() {
        let a = LiveMapLoupeFocusResolver.Candidate(id: "pin:a", distance: 30, priority: 4)
        let bWithinMargin = LiveMapLoupeFocusResolver.Candidate(id: "pin:b", distance: 24, priority: 4)
        XCTAssertEqual(LiveMapLoupeFocusResolver.resolve(candidates: [a, bWithinMargin], currentFocusedID: "pin:a"), "pin:a")

        let bCloser = LiveMapLoupeFocusResolver.Candidate(id: "pin:b", distance: 12, priority: 4)
        XCTAssertEqual(LiveMapLoupeFocusResolver.resolve(candidates: [a, bCloser], currentFocusedID: "pin:a"), "pin:b")

        let publicPin = LiveMapLoupeFocusResolver.Candidate(id: "pin:pub", distance: 20, priority: 2)
        let savedPin = LiveMapLoupeFocusResolver.Candidate(id: "pin:saved", distance: 20.2, priority: 4)
        XCTAssertEqual(LiveMapLoupeFocusResolver.resolve(candidates: [publicPin, savedPin], currentFocusedID: nil), "pin:saved")

        let drifted = LiveMapLoupeFocusResolver.Candidate(id: "pin:a", distance: 90, priority: 4)
        XCTAssertNil(LiveMapLoupeFocusResolver.resolve(candidates: [drifted], currentFocusedID: "pin:a"))

        let nanCandidate = LiveMapLoupeFocusResolver.Candidate(id: "pin:nan", distance: CGFloat.nan, priority: 9)
        let negCandidate = LiveMapLoupeFocusResolver.Candidate(id: "pin:neg", distance: -5, priority: 9)
        XCTAssertNil(LiveMapLoupeFocusResolver.resolve(candidates: [nanCandidate, negCandidate], currentFocusedID: nil))
    }

    func testLiveMapAnnotationDiffPreservesUnchangedDeduplicatesAndUpdatesInPlace() {
        let existing: [LiveMapAnnotationDiff.Record] = [
            .init(id: "pin:a", latitude: 25.033, longitude: 121.565, visualSignature: 10),
            .init(id: "pin:b", latitude: 25.034, longitude: 121.566, visualSignature: 20),
            .init(id: "pin:old", latitude: 25.035, longitude: 121.567, visualSignature: 30)
        ]
        let desired: [LiveMapAnnotationDiff.Record] = [
            .init(id: "pin:a", latitude: 25.033, longitude: 121.565, visualSignature: 10),
            .init(id: "pin:b", latitude: 25.034, longitude: 121.566, visualSignature: 21),
            .init(id: "pin:new", latitude: 25.036, longitude: 121.568, visualSignature: 40),
            .init(id: "pin:new", latitude: 25.036, longitude: 121.568, visualSignature: 40)
        ]
        let plan = LiveMapAnnotationDiff.compute(existing: existing, desired: desired)
        XCTAssertEqual(plan.removeIDs, ["pin:old"])
        XCTAssertEqual(plan.updateIDs, ["pin:b"])
        XCTAssertEqual(plan.addIDs, ["pin:new"])
        XCTAssertTrue(Set(plan.removeIDs).isDisjoint(with: Set(plan.addIDs)))
        XCTAssertTrue(Set(plan.removeIDs).isDisjoint(with: Set(plan.updateIDs)))
        XCTAssertTrue(Set(plan.addIDs).isDisjoint(with: Set(plan.updateIDs)))
    }

    func testMapHeatZoneAndClusterZoomRegionMonotonicityAndPortraitSafeInvariants() throws {
        // 1. Portrait aspect-ratio inflation proof for Taipei Da'an heat zone (Image 1 regression):
        // Previously a square 0.012x0.012 span inflated vertically to ~0.022-0.024° on portrait iPhones
        // (>= heatZoneMinOverviewLatitudeDelta = 0.022), keeping the heat pill visible and turning
        // tap #2 into an identical-region no-op ("只能 zoom in 一次").
        let daanZone = LiveMapHeatZone(
            id: "daan",
            label: "大安區",
            center: CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5430),
            radiusMeters: 1200,
            discussionCount: 16,
            placeCount: 6,
            heatScore: 22,
            isSocialBacked: true,
            hotPlaceIDs: ["p1", "p2"]
        )
        let overviewSpan = MKCoordinateSpan(latitudeDelta: 0.1255, longitudeDelta: 0.070)
        let firstHeatZoom = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daanZone, currentSpan: overviewSpan)
        XCTAssertLessThanOrEqual(firstHeatZoom.span.latitudeDelta, LiveInteractiveMapSurface.heatZoneZoomSpan)
        // Portrait 2.2:1 inflation bound at Equator worst-case (cos 0° = 1.0): lon * 2.2 <= 0.015 < 0.022
        let worstCasePortraitLat = max(firstHeatZoom.span.latitudeDelta, firstHeatZoom.span.longitudeDelta * 2.2)
        XCTAssertLessThan(worstCasePortraitLat, LiveInteractiveMapSurface.heatZoneMinOverviewLatitudeDelta)
        XCTAssertLessThanOrEqual(worstCasePortraitLat, LiveInteractiveMapSurface.detailLabelMaxLatitudeDelta)

        // 2. Repeated consecutive heat-zone zooms strictly shrink both axes without ever repeating or zooming out.
        var span = overviewSpan
        for step in 1...5 {
            let next = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daanZone, currentSpan: span)
            XCTAssertTrue(next.span.latitudeDelta.isFinite && next.span.longitudeDelta.isFinite)
            XCTAssertLessThan(next.span.latitudeDelta, span.latitudeDelta, "Step \(step) must strictly shrink latitudeDelta")
            XCTAssertLessThan(next.span.longitudeDelta, span.longitudeDelta, "Step \(step) must strictly shrink longitudeDelta")
            // Simulate portrait MapKit vertical expansion before next tap
            let effectiveLat = max(next.span.latitudeDelta, next.span.longitudeDelta * 2.17)
            XCTAssertLessThan(effectiveLat, span.latitudeDelta, "Step \(step) must still strictly zoom in after portrait MapKit fit")
            span = MKCoordinateSpan(latitudeDelta: effectiveLat, longitudeDelta: next.span.longitudeDelta)
        }

        // 3. Invalid spans (NaN, 0, negative, infinite) degrade safely to valid street-level zoom.
        for badSpan in [
            MKCoordinateSpan(latitudeDelta: .nan, longitudeDelta: 0.07),
            MKCoordinateSpan(latitudeDelta: 0, longitudeDelta: 0),
            MKCoordinateSpan(latitudeDelta: -0.05, longitudeDelta: -0.05),
            MKCoordinateSpan(latitudeDelta: .infinity, longitudeDelta: .infinity)
        ] {
            let safe = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daanZone, currentSpan: badSpan)
            XCTAssertTrue(safe.span.latitudeDelta.isFinite && safe.span.latitudeDelta > 0)
            XCTAssertTrue(safe.span.longitudeDelta.isFinite && safe.span.longitudeDelta > 0)
            XCTAssertLessThan(max(safe.span.latitudeDelta, safe.span.longitudeDelta * 2.2),
                              LiveInteractiveMapSurface.heatZoneMinOverviewLatitudeDelta)
        }

        // 4. 100-trial seeded property test across global latitudes & spans for both heatZoneZoomRegion & clusterZoomRegion.
        var rng: UInt64 = 0x5A77_7001
        func nextUnit() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 11) & 0x1F_FFFF) / Double(0x20_0000)
        }
        let latitudes = [0.0, 22.3, 25.033, 35.68, 39.9, 51.5]
        let savedPins = fixtures.compactMap(LiveMapPlace.saved)
        let cluster = LiveExplorePinGroup(pins: savedPins, center: daanZone.center)

        for trial in 0..<100 {
            let lat = latitudes[trial % latitudes.count]
            let zone = LiveMapHeatZone(
                id: "z-\(trial)", label: "Zone \(trial)",
                center: CLLocationCoordinate2D(latitude: lat, longitude: 121.54),
                radiusMeters: 900, discussionCount: 10, placeCount: 4, heatScore: 15,
                isSocialBacked: true, hotPlaceIDs: []
            )
            let curLat = 0.002 + nextUnit() * 1.5
            let curLon = 0.001 + nextUnit() * curLat
            let current = MKCoordinateSpan(latitudeDelta: curLat, longitudeDelta: curLon)

            let hz = LiveInteractiveMapSurface.heatZoneZoomRegion(for: zone, currentSpan: current)
            XCTAssertLessThan(hz.span.latitudeDelta, curLat)
            XCTAssertLessThan(hz.span.longitudeDelta, curLon)
            let cosLat = max(0.2, cos(lat * .pi / 180.0))
            let portraitLat = max(hz.span.latitudeDelta, hz.span.longitudeDelta * cosLat * 2.17)
            XCTAssertLessThan(portraitLat, LiveInteractiveMapSurface.heatZoneMinOverviewLatitudeDelta)
            XCTAssertLessThanOrEqual(portraitLat, LiveInteractiveMapSurface.detailLabelMaxLatitudeDelta)

            if let cz = LiveInteractiveMapSurface.clusterZoomRegion(for: cluster, currentSpan: current) {
                XCTAssertTrue(cz.span.latitudeDelta.isFinite && cz.span.latitudeDelta > 0)
                XCTAssertTrue(cz.span.longitudeDelta.isFinite && cz.span.longitudeDelta > 0)
                XCTAssertLessThan(cz.span.latitudeDelta, curLat)
                XCTAssertLessThan(cz.span.longitudeDelta, curLon)
                let clusterPortraitLat = max(cz.span.latitudeDelta, cz.span.longitudeDelta * cosLat * 2.17)
                XCTAssertLessThan(clusterPortraitLat, curLat)
            }
        }

        // 5. Co-located pins still return nil from clusterZoomRegion so the chooser dialog opens.
        let p0 = fixtures[0]
        var p1 = fixtures[1]
        p1.latitude = p0.latitude + 0.00005
        p1.longitude = p0.longitude + 0.00005
        let coLocated = LiveExplorePinGroup(pins: [p0, p1].compactMap(LiveMapPlace.saved),
                                            center: CLLocationCoordinate2D(latitude: p0.latitude, longitude: p0.longitude))
        XCTAssertNil(LiveInteractiveMapSurface.clusterZoomRegion(for: coLocated, currentSpan: overviewSpan))
    }

    func testMapConsecutiveProgrammaticAndUserZoomInAndOutNeverSnapBackOrLock() async throws {
        final class ZoomHarnessController: ObservableObject {
            @Published var commandTick = 0
            var pendingRegion: MKCoordinateRegion?
            var animated = true
            var settledSpans: [CLLocationDegrees] = []
        }

        struct ZoomSequenceHarness: View {
            @State var position = MapCameraPosition.region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.04, longitude: 121.54),
                span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
            ))
            @State var visibleSpan = MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
            @State var visibleRegion: MKCoordinateRegion? = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.04, longitude: 121.54),
                span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
            )
            @ObservedObject var controller: ZoomHarnessController

            var body: some View {
                Map(position: $position, interactionModes: .all) {
                    if LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: visibleSpan) {
                        MapCircle(center: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.543), radius: 1200)
                            .foregroundStyle(Color.red.opacity(0.18))
                        Annotation("大安區", coordinate: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.543), anchor: .center) {
                            Text("大安區 · 16")
                        }
                    }
                    Annotation("Pin", coordinate: CLLocationCoordinate2D(latitude: 25.035, longitude: 121.540), anchor: .bottom) {
                        Text(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: visibleSpan, isActive: false) ? "Label" : "Dot")
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .automatic, pointsOfInterest: .all, showsTraffic: false))
                .onMapCameraChange(frequency: .onEnd) { ctx in
                    visibleSpan = ctx.region.span
                    visibleRegion = ctx.region
                    controller.settledSpans.append(ctx.region.span.latitudeDelta)
                }
                .onChange(of: position) { _, next in
                    if let region = next.region {
                        visibleSpan = region.span
                        visibleRegion = region
                    }
                }
                .onChange(of: controller.commandTick) { _, _ in
                    if let nextRegion = controller.pendingRegion {
                        visibleSpan = nextRegion.span
                        visibleRegion = nextRegion
                        withAnimation(controller.animated ? .easeOut(duration: 0.24) : nil) {
                            position = .region(nextRegion)
                        }
                    }
                }
            }
        }

        let controller = ZoomHarnessController()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let host = UIHostingController(rootView: ZoomSequenceHarness(controller: controller))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 1_000_000_000)

        func allViews(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap { allViews($0) } }
        let mapView = try XCTUnwrap(allViews(host.view).compactMap { $0 as? MKMapView }.first)
        XCTAssertTrue(mapView.isZoomEnabled)
        let initialSpan = mapView.region.span
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: initialSpan))

        func waitForCameraSettle(after countBefore: Int, timeoutNanoseconds: UInt64 = 5_000_000_000) async throws {
            let deadline = ContinuousClock.now + .nanoseconds(Int64(timeoutNanoseconds))
            while controller.settledSpans.count <= countBefore && ContinuousClock.now < deadline {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        // 1. Heat-zone tap using LiveInteractiveMapSurface.heatZoneZoomRegion must cleanly dismiss overview
        // heat overlay (< 0.022) and enter street label zoom (<= 0.015) on a 393x852 portrait iPhone.
        let daan = LiveMapHeatZone(
            id: "daan", label: "大安區",
            center: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.543),
            radiusMeters: 1200, discussionCount: 16, placeCount: 6, heatScore: 22,
            isSocialBacked: true, hotPlaceIDs: []
        )
        let heatCountBefore = controller.settledSpans.count
        let hzRegion = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daan, currentSpan: initialSpan)
        controller.animated = true
        controller.pendingRegion = hzRegion
        controller.commandTick += 1
        try await waitForCameraSettle(after: heatCountBefore)

        let afterHeatSpan = mapView.region.span
        XCTAssertLessThan(afterHeatSpan.latitudeDelta, LiveInteractiveMapSurface.heatZoneMinOverviewLatitudeDelta,
                          "Heat-zone tap must settle strictly below overview heat-zone threshold on portrait iPhone")
        XCTAssertLessThanOrEqual(afterHeatSpan.latitudeDelta, LiveInteractiveMapSurface.detailLabelMaxLatitudeDelta,
                                 "Heat-zone tap must settle at street label zoom on portrait iPhone")
        XCTAssertFalse(LiveInteractiveMapSurface.shouldShowHeatZoneOverlay(visibleSpan: afterHeatSpan))
        XCTAssertTrue(LiveInteractiveMapSurface.shouldShowPinLabel(visibleSpan: afterHeatSpan, isActive: false))

        // 2. Two more consecutive programmatic zoom-ins (1 animated, 1 reduced-motion non-animated) strictly shrink span & fire onEnd.
        var previousLat = afterHeatSpan.latitudeDelta
        for (idx, animated) in [(1, true), (2, false)] {
            let countBefore = controller.settledSpans.count
            let nextRegion = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daan, currentSpan: mapView.region.span)
            controller.animated = animated
            controller.pendingRegion = nextRegion
            controller.commandTick += 1
            try await waitForCameraSettle(after: countBefore)
            let settledLat = mapView.region.span.latitudeDelta
            XCTAssertLessThan(settledLat, previousLat * 0.75, "Programmatic zoom #\(idx) (animated=\(animated)) must strictly zoom in without snapping back")
            XCTAssertGreaterThan(controller.settledSpans.count, countBefore, "onMapCameraChange(.onEnd) must fire for animated=\(animated)")
            previousLat = settledLat
        }

        // 3. Two consecutive user camera zoom-outs followed by three consecutive user zoom-ins never snap back or lock isZoomEnabled.
        // Zooming out first keeps all 3 subsequent 0.55x zoom-ins well above MKMapView's ~107m minimum altitude floor across iOS versions.
        var prevDist = mapView.camera.centerCoordinateDistance
        for step in 1...2 {
            let countBefore = controller.settledSpans.count
            let cam = mapView.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance = prevDist * 2.0
            mapView.setCamera(cam, animated: true)
            try await waitForCameraSettle(after: countBefore)
            let nextDist = mapView.camera.centerCoordinateDistance
            XCTAssertTrue(mapView.isZoomEnabled)
            XCTAssertGreaterThan(nextDist, prevDist * 1.3, "User zoom-out step \(step) must not snap back or stall")
            prevDist = nextDist
        }
        for step in 1...3 {
            let countBefore = controller.settledSpans.count
            let cam = mapView.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance = prevDist * 0.55
            mapView.setCamera(cam, animated: true)
            try await waitForCameraSettle(after: countBefore)
            let nextDist = mapView.camera.centerCoordinateDistance
            XCTAssertTrue(mapView.isZoomEnabled)
            XCTAssertLessThan(nextDist, prevDist * 0.85, "User zoom-in step \(step) must not snap back or stall")
            prevDist = nextDist
        }
    }

    func testUserLocationVisibility() {
        let statuses: [CLAuthorizationStatus] = [.notDetermined, .denied, .restricted, .authorizedAlways, .authorizedWhenInUse]
        for status in statuses {
            for simulatesDenied in [false, true] {
                for simulatesAllowed in [false, true] {
                    let effective = LocationService.effectiveMapAuthorization(
                        status: status, simulatesDenied: simulatesDenied, simulatesAllowed: simulatesAllowed
                    )
                    XCTAssertEqual(effective, (simulatesDenied || simulatesAllowed) ? .denied : status)
                }
            }
            for current in [false, true] {
                for interactive in [false, true] {
                    let permitted = status == .authorizedAlways || status == .authorizedWhenInUse
                    XCTAssertEqual(LiveLoupeMapRepresentable.shouldShowUserLocation(
                        authorization: status, isCurrentMap: current, isInteractive: interactive
                    ), permitted && current && interactive)
                }
            }
        }
    }

    func testUserLocationSelectionAndDismantleInvariants() {
        let region = MKCoordinateRegion(center: .init(latitude: 39.7392, longitude: -104.9903),
                                        span: .init(latitudeDelta: 0.008, longitudeDelta: 0.008))
        let representable = LiveLoupeMapRepresentable(
            position: .constant(.region(region)), singlePins: [], groupedPins: [],
            heatZonePills: [], heatZoneCircles: [], routes: [], activePinID: nil,
            isInteractive: true, isCurrentMap: true, reduceMotion: true, featureDeselectSerial: 0,
            onSelectPin: { _ in XCTFail("MKUserLocation must never route to onSelectPin") },
            onSelectGroup: { _ in XCTFail("MKUserLocation must never route to onSelectGroup") },
            onSelectHeatZone: { _ in XCTFail("MKUserLocation must never route to onSelectHeatZone") },
            onSelectFeatureAnnotation: { _ in XCTFail("MKUserLocation must never route to onSelectFeatureAnnotation") },
            onDeselectFeatureAnnotation: {}, onCameraSettled: { _, _ in }
        )
        let coordinator = representable.makeCoordinator()
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = coordinator
        coordinator.mapView = mapView

        // Selecting MKUserLocation must return nil custom view and never trigger saved-pin/group callbacks.
        let userLocation = MKUserLocation()
        XCTAssertNil(coordinator.mapView(mapView, viewFor: userLocation))
        coordinator.mapView(mapView, didSelect: userLocation)

        // Dismantling must force showsUserLocation off and clear delegate/mapView references.
        mapView.showsUserLocation = true
        LiveLoupeMapRepresentable.dismantleUIView(mapView, coordinator: coordinator)
        XCTAssertFalse(mapView.showsUserLocation)
        XCTAssertNil(mapView.delegate)
        XCTAssertNil(coordinator.mapView)
    }

    func testUserLocationOnNativeMapRespectsVisibilityAndLeavesCameraFree() async throws {
        let region = MKCoordinateRegion(center: .init(latitude: 39.7392, longitude: -104.9903),
                                        span: .init(latitudeDelta: 0.008, longitudeDelta: 0.008))
        func surface(active: Bool) -> LiveLoupeMapRepresentable {
            LiveLoupeMapRepresentable(
                position: .constant(.region(region)), singlePins: [], groupedPins: [],
                heatZonePills: [], heatZoneCircles: [], routes: [], activePinID: nil,
                isInteractive: true, isCurrentMap: active, reduceMotion: true, featureDeselectSerial: 0,
                onSelectPin: { _ in XCTFail("User location is not a saved pin") },
                onSelectGroup: { _ in }, onSelectHeatZone: { _ in }, onSelectFeatureAnnotation: { _ in },
                onDeselectFeatureAnnotation: {}, onCameraSettled: { _, _ in }
            )
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: surface(active: true))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func findMap(_ view: UIView) -> MKMapView? {
            if let map = view as? MKMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        try await Task.sleep(for: .milliseconds(500))
        let map = try XCTUnwrap(findMap(host.view))
        let status = LocationService.shared.mapAuthorization
        XCTAssertEqual(map.showsUserLocation, status == .authorizedAlways || status == .authorizedWhenInUse)
        XCTAssertEqual(map.userTrackingMode, .none)
        if map.showsUserLocation {
            try await Task.sleep(for: .seconds(2))
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            })
            attachment.name = "Native user location"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        host.rootView = surface(active: false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(map.showsUserLocation)
    }

    func testLiveMapCameraSyncStateInvariantsAndCounterexamples() {
        // 1. Initial mount applies non-animated; duplicate external update is a no-op.
        var state = LiveMapCameraSyncState()
        XCTAssertEqual(state.reconcileIncoming(signature: nil), .ignore)
        XCTAssertEqual(state.reconcileIncoming(signature: "r:initial"), .apply(animated: false))
        XCTAssertEqual(state.reconcileIncoming(signature: "r:initial"), .ignore)

        // 2. Programmatic regionThatFits drift echoed back to SwiftUI never re-triggers setRegion.
        XCTAssertTrue(state.recordMapSettledEcho(signature: "r:initial_fitted", currentBindingSignature: "r:initial"))
        // Unrelated update arriving BEFORE binding propagated must NOT snap back to r:initial.
        XCTAssertEqual(state.reconcileIncoming(signature: "r:initial"), .ignore)
        // Update delivering the echoed fitted region must also NOT re-apply.
        XCTAssertEqual(state.reconcileIncoming(signature: "r:initial_fitted"), .ignore)
        XCTAssertTrue(state.pendingEchoSignatures.isEmpty)

        // 3. Consecutive user zooms (including rapid coalesced zooms) never snap back.
        XCTAssertTrue(state.recordMapSettledEcho(signature: "r:zoom1", currentBindingSignature: "r:initial_fitted"))
        XCTAssertTrue(state.recordMapSettledEcho(signature: "r:zoom2", currentBindingSignature: "r:zoom1"))
        XCTAssertTrue(state.recordMapSettledEcho(signature: "r:zoom3", currentBindingSignature: "r:zoom2"))
        // SwiftUI coalesces zoom1/zoom2 and delivers zoom3 directly.
        XCTAssertEqual(state.reconcileIncoming(signature: "r:zoom3"), .ignore)
        XCTAssertTrue(state.pendingEchoSignatures.isEmpty)

        // 4. Re-issuing an earlier external target (e.g., Locate Me / Search same spot) AFTER user moved MUST apply!
        XCTAssertEqual(state.reconcileIncoming(signature: "r:initial"), .apply(animated: true))
        XCTAssertEqual(state.lastExternalSignature, "r:initial")

        // 5. Read-only .constant(...) binding: even after 20 user zooms without binding changing, never snaps back and stays bounded.
        var constState = LiveMapCameraSyncState()
        XCTAssertEqual(constState.reconcileIncoming(signature: "r:const"), .apply(animated: false))
        for step in 1...20 {
            XCTAssertTrue(constState.recordMapSettledEcho(signature: "r:user_\(step)", currentBindingSignature: "r:const"))
            XCTAssertLessThanOrEqual(constState.pendingEchoSignatures.count, LiveMapCameraSyncState.maxPendingEchoes)
            XCTAssertEqual(constState.reconcileIncoming(signature: "r:const"), .ignore,
                           "Read-only .constant binding must never snap back after user zoom #\(step)")
        }

        // 5b. Starting from .automatic (nil signature), user gesture echo marks map initialized so next external jump animates.
        var autoState = LiveMapCameraSyncState()
        XCTAssertEqual(autoState.reconcileIncoming(signature: nil), .ignore)
        XCTAssertTrue(autoState.recordMapSettledEcho(signature: "r:user_first", currentBindingSignature: nil))
        XCTAssertEqual(autoState.reconcileIncoming(signature: "r:user_first"), .ignore)
        XCTAssertEqual(autoState.reconcileIncoming(signature: "r:heat_tap"), .apply(animated: true))

        // 6. 200-trial seeded property test over arbitrary interleavings of user gestures, delayed SwiftUI ticks, and external jumps.
        var rng: UInt64 = 0xC0DE_2004
        func nextInt(_ upper: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int(rng % UInt64(upper))
        }
        var prop = LiveMapCameraSyncState()
        var bindingSig = "r:start"
        var deliveredToUIKit = bindingSig
        XCTAssertEqual(prop.reconcileIncoming(signature: bindingSig), .apply(animated: false))

        for step in 1...200 {
            let op = nextInt(4)
            switch op {
            case 0:
                // User pinch/pan settles at a brand-new map region and echoes to @Binding.
                let settled = "r:gesture_\(step)"
                if prop.recordMapSettledEcho(signature: settled, currentBindingSignature: bindingSig) {
                    bindingSig = settled
                }
                // Stale render pass carrying previously delivered signature must NEVER snap back.
                XCTAssertEqual(prop.reconcileIncoming(signature: deliveredToUIKit), .ignore)
            case 1:
                // SwiftUI delivers current @Binding value (an echo from prior gesture).
                deliveredToUIKit = bindingSig
                XCTAssertEqual(prop.reconcileIncoming(signature: deliveredToUIKit), .ignore)
            case 2:
                // Genuine external programmatic jump (heat zone / cluster / search / locate me).
                let external = "r:cmd_\(step)"
                bindingSig = external
                deliveredToUIKit = external
                XCTAssertEqual(prop.reconcileIncoming(signature: external), .apply(animated: true))
                XCTAssertTrue(prop.pendingEchoSignatures.isEmpty)
            default:
                // Repeated unrelated SwiftUI body re-evaluation with unchanged binding must be a no-op.
                XCTAssertEqual(prop.reconcileIncoming(signature: deliveredToUIKit), .ignore)
            }
            XCTAssertLessThanOrEqual(prop.pendingEchoSignatures.count, LiveMapCameraSyncState.maxPendingEchoes)
        }
    }

    func testLiveLoupeMapSurfaceContinuousUserAndProgrammaticZoomNeverSnapsBack() async throws {
        final class SurfaceZoomDriver: ObservableObject {
            @Published var commandTick = 0
            var pendingRegion: MKCoordinateRegion?
            var cameraChangeCount = 0
            var lastParentCameraRegion: MKCoordinateRegion?
        }

        struct SurfaceZoomHarness: View {
            @State var camera = MapCameraPosition.region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.04, longitude: 121.54),
                span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
            ))
            @State var searchRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.04, longitude: 121.54),
                span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
            )
            let pins: [LiveMapPlace]
            let heatZones: [LiveMapHeatZone]
            @ObservedObject var driver: SurfaceZoomDriver

            var body: some View {
                LiveInteractiveMapSurface(
                    position: $camera,
                    pins: pins,
                    routes: [],
                    isInteractive: true,
                    activePinID: nil,
                    friends: [],
                    publicVenues: [],
                    heatZones: heatZones,
                    ownerSubject: "zoom-repro",
                    sessionGeneration: 1,
                    onSelect: { _ in },
                    onCameraSettled: { _, region in
                        searchRegion = region
                    }
                )
                .onChange(of: driver.commandTick) { _, _ in
                    if let target = driver.pendingRegion {
                        camera = .region(target)
                        searchRegion = target
                    }
                }
                .onChange(of: camera) { _, next in
                    driver.cameraChangeCount += 1
                    driver.lastParentCameraRegion = next.region
                    if let region = next.region {
                        searchRegion = region
                    }
                }
            }
        }

        let daan = LiveMapHeatZone(
            id: "daan", label: "大安區",
            center: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.543),
            radiusMeters: 1200, discussionCount: 16, placeCount: 6, heatScore: 22,
            isSocialBacked: true, hotPlaceIDs: []
        )
        let savedPins = fixtures.compactMap(LiveMapPlace.saved)
        let driver = SurfaceZoomDriver()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let host = UIHostingController(rootView: SurfaceZoomHarness(pins: savedPins, heatZones: [daan], driver: driver))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 1_000_000_000)

        func allViews(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap { allViews($0) } }
        let mapView = try XCTUnwrap(allViews(host.view).compactMap { $0 as? MKMapView }.first)
        XCTAssertTrue(mapView.isZoomEnabled)

        func waitForSettle(after countBefore: Int, timeoutNanoseconds: UInt64 = 4_000_000_000) async throws {
            let deadline = ContinuousClock.now + .nanoseconds(Int64(timeoutNanoseconds))
            while driver.cameraChangeCount <= countBefore && ContinuousClock.now < deadline {
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            // Wait extra 500ms after binding sync to catch any delayed SwiftUI updateUIView snap-back animation.
            try await Task.sleep(nanoseconds: 500_000_000)
        }

        // 1. Four consecutive user zoom-ins directly on the real LiveLoupeMapRepresentable MKMapView.
        var prevDist = mapView.camera.centerCoordinateDistance
        for step in 1...4 {
            let countBefore = driver.cameraChangeCount
            let cam = mapView.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance = prevDist * 0.52
            mapView.setCamera(cam, animated: true)
            try await waitForSettle(after: countBefore)
            let afterDist = mapView.camera.centerCoordinateDistance
            XCTAssertGreaterThan(driver.cameraChangeCount, countBefore, "Parent @Binding position must sync on user zoom-in #\(step)")
            XCTAssertLessThan(
                afterDist,
                prevDist * 0.80,
                "Real LiveLoupeMapRepresentable user zoom-in #\(step) snapped back! prev=\(prevDist) after=\(afterDist)"
            )
            prevDist = afterDist
        }

        // 2. Two consecutive user zoom-outs.
        for step in 1...2 {
            let countBefore = driver.cameraChangeCount
            let cam = mapView.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance = prevDist * 2.1
            mapView.setCamera(cam, animated: true)
            try await waitForSettle(after: countBefore)
            let afterDist = mapView.camera.centerCoordinateDistance
            XCTAssertGreaterThan(
                afterDist,
                prevDist * 1.35,
                "Real LiveLoupeMapRepresentable user zoom-out #\(step) snapped back! prev=\(prevDist) after=\(afterDist)"
            )
            prevDist = afterDist
        }

        // 3. Programmatic heat-zone zoom followed by 3 consecutive user zoom-ins (exact user flow).
        let hzCountBefore = driver.cameraChangeCount
        let hzRegion = LiveInteractiveMapSurface.heatZoneZoomRegion(for: daan, currentSpan: mapView.region.span)
        driver.pendingRegion = hzRegion
        driver.commandTick += 1
        try await waitForSettle(after: hzCountBefore)
        XCTAssertLessThan(mapView.region.span.latitudeDelta, LiveInteractiveMapSurface.heatZoneMinOverviewLatitudeDelta)

        prevDist = mapView.camera.centerCoordinateDistance
        for step in 1...3 {
            let countBefore = driver.cameraChangeCount
            let cam = mapView.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance = prevDist * 0.55
            mapView.setCamera(cam, animated: true)
            try await waitForSettle(after: countBefore)
            let afterDist = mapView.camera.centerCoordinateDistance
            XCTAssertLessThan(
                afterDist,
                prevDist * 0.80,
                "Post-heat-zone user zoom-in #\(step) snapped back! prev=\(prevDist) after=\(afterDist)"
            )
            prevDist = afterDist
        }

        // 4. Re-issuing an identical external target (e.g. Locate Me / Search same spot after user pan) must still move camera.
        let awayCenter = mapView.region.center
        let panTarget = CLLocationCoordinate2D(latitude: awayCenter.latitude + 0.04, longitude: awayCenter.longitude + 0.04)
        let panCountBefore = driver.cameraChangeCount
        let panCam = mapView.camera.copy() as! MKMapCamera
        panCam.centerCoordinate = panTarget
        mapView.setCamera(panCam, animated: true)
        try await waitForSettle(after: panCountBefore)
        XCTAssertGreaterThan(abs(mapView.region.center.latitude - daan.center.latitude), 0.02)

        let recenterCountBefore = driver.cameraChangeCount
        driver.pendingRegion = hzRegion
        driver.commandTick += 1
        try await waitForSettle(after: recenterCountBefore)
        XCTAssertLessThan(
            abs(mapView.region.center.latitude - daan.center.latitude),
            0.005,
            "Re-issuing same external target after user pan must re-center map"
        )
    }

    func testMixedSocialShareTextURLDetectionAndAIQuotaSubmissionPolicy() {
        let validMixedCases: [(input: String, expectedHost: String)] = [
            ("https://www.instagram.com/p/ABC123/", "www.instagram.com"),
            ("這家超好吃 https://www.instagram.com/reel/C8xYz123/?igsh=abc 必點豚骨", "www.instagram.com"),
            ("超好吃咖啡廳https://www.threads.com/@foodie/post/ABC123def", "www.threads.com"),
            ("74 台北探店发布了一篇小红书笔记 😆 http://xhslink.com/m/5aBcDeFgHiJ 复制打开", "xhslink.com"),
            ("週末去這裡\nhttps://maps.app.goo.gl/xyz12345\n一定要預約", "maps.app.goo.gl"),
            ("Check out HTTPS://MAPS.GOOGLE.COM/?q=Taipei", "maps.google.com"),
            ("Share https://savvy.jeezlabs.io/p/AbC123_x with friends", "savvy.jeezlabs.io")
        ]

        for testCase in validMixedCases {
            let extracted = SaveSourceHandle.firstHTTPURL(in: testCase.input)
            XCTAssertNotNil(extracted, "Expected HTTP(S) URL in: \(testCase.input)")
            if let extracted, let url = URL(string: extracted) {
                XCTAssertEqual(url.host?.lowercased(), testCase.expectedHost, "Input: \(testCase.input)")
            }
            XCTAssertTrue(
                SaveSourceHandle.containsHTTPURL(testCase.input),
                "containsHTTPURL must accept mixed social text: \(testCase.input)"
            )
            XCTAssertTrue(
                SaveCaptureFlowView.canSubmit(draft: testCase.input, isBusy: false, isAIQuotaExhausted: true),
                "Mixed social link must stay submittable when AI quota is exhausted: \(testCase.input)"
            )
            XCTAssertTrue(
                SaveCaptureFlowView.canSubmit(draft: testCase.input, isBusy: false, isAIQuotaExhausted: false)
            )
            XCTAssertFalse(
                SaveCaptureFlowView.canSubmit(draft: testCase.input, isBusy: true, isAIQuotaExhausted: false),
                "Busy state must always block duplicate submit"
            )
        }

        let nonLinkCases: [String] = [
            "",
            "   \n\t  ",
            "興波咖啡 台北市中正區忠孝東路二段27號",
            "Visit Mr.Li at best.bar in Taipei",
            "Try cafe.tw or a.co sometime",
            "javascript:alert(1)",
            "mailto:hello@savvy.app",
            "ftp://example.com/place",
            "https://",
            "http://localhost/place",
            "https://notadottedhost/abc",
            "http://..."
        ]

        for nonLink in nonLinkCases {
            XCTAssertNil(
                SaveSourceHandle.firstHTTPURL(in: nonLink),
                "Must reject non-HTTP or bare-domain text: \(nonLink)"
            )
            XCTAssertFalse(
                SaveSourceHandle.containsHTTPURL(nonLink),
                "containsHTTPURL must reject: \(nonLink)"
            )
            XCTAssertFalse(
                SaveCaptureFlowView.canSubmit(draft: nonLink, isBusy: false, isAIQuotaExhausted: true),
                "Pure non-URL text must still respect AI quota exhaustion gate: \(nonLink)"
            )
            let trimmed = nonLink.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(
                SaveCaptureFlowView.canSubmit(draft: nonLink, isBusy: false, isAIQuotaExhausted: false),
                !trimmed.isEmpty,
                "Non-empty plain text stays submittable while AI quota is available: \(nonLink)"
            )
        }
    }

    func testCaptureInitialModeSingleFireAndClipboardPasteFeedback() {
        // 1. Screenshot shortcut (.photoPicker) fires exactly once and never re-triggers after dismiss.
        var photoGate = SaveCaptureInitialModeGate()
        XCTAssertEqual(
            photoGate.consume(
                mode: .photoPicker,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .openPhotoPicker
        )
        XCTAssertTrue(photoGate.hasConsumed)
        XCTAssertEqual(
            photoGate.consume(
                mode: .photoPicker,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .none,
            "Dismissing PhotosPicker without picking a photo must never re-trigger auto-launch"
        )

        // 2. Manual entry (.standard) never auto-launches PhotosPicker.
        var manualGate = SaveCaptureInitialModeGate()
        XCTAssertEqual(
            manualGate.consume(
                mode: .standard,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .none
        )

        // 3. Empty-clipboard launch shows feedback once when draft is empty, never overwrites pre-filled text.
        var emptyPasteGate = SaveCaptureInitialModeGate()
        XCTAssertEqual(
            emptyPasteGate.consume(
                mode: .emptyClipboardFeedback,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .showEmptyClipboardFeedback
        )
        XCTAssertEqual(
            emptyPasteGate.consume(
                mode: .emptyClipboardFeedback,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .none
        )

        var prefilledPasteGate = SaveCaptureInitialModeGate()
        XCTAssertEqual(
            prefilledPasteGate.consume(
                mode: .emptyClipboardFeedback,
                isGoogleTakeoutPresented: false,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: true
            ),
            .none
        )

        // 4. Busy / Takeout / Single-candidate states suppress side effects without prematurely consuming.
        var deferredGate = SaveCaptureInitialModeGate()
        XCTAssertEqual(
            deferredGate.consume(
                mode: .photoPicker,
                isGoogleTakeoutPresented: true,
                isBusy: false,
                hasPendingSingleCandidate: false,
                hasInitialText: false
            ),
            .none
        )
        XCTAssertFalse(deferredGate.hasConsumed)

        // 5. Clipboard helpers guard with hasStrings BEFORE reading UIPasteboard.string.
        var readCallsWhenEmpty = 0
        XCTAssertEqual(
            SaveCaptureClipboardAction.readTrimmedText(
                hasStrings: { false },
                readString: {
                    readCallsWhenEmpty += 1
                    return "https://example.com"
                }
            ),
            .emptyClipboard
        )
        XCTAssertEqual(readCallsWhenEmpty, 0, "Must never read pasteboard string when hasStrings is false")

        XCTAssertEqual(
            SaveCaptureClipboardAction.readTrimmedText(hasStrings: { true }, readString: { "   \n\t  " }),
            .emptyClipboard
        )
        XCTAssertEqual(
            SaveCaptureClipboardAction.readTrimmedText(hasStrings: { true }, readString: { nil }),
            .emptyClipboard
        )
        XCTAssertEqual(
            SaveCaptureClipboardAction.readTrimmedText(
                hasStrings: { true },
                readString: { "  這家超好吃 https://www.threads.com/@foodie/post/123 \n" }
            ),
            .pasted("這家超好吃 https://www.threads.com/@foodie/post/123")
        )

        var savedReadCallsWhenEmpty = 0
        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePasteAction(
                hasStrings: { false },
                readString: {
                    savedReadCallsWhenEmpty += 1
                    return "https://www.instagram.com/p/ABC/"
                }
            ),
            .emptyClipboard
        )
        XCTAssertEqual(savedReadCallsWhenEmpty, 0)
        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePasteAction(
                hasStrings: { true },
                readString: { "這家超好吃 https://www.instagram.com/p/ABC/ 推" }
            ),
            .captureLink("https://www.instagram.com/p/ABC/")
        )
        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePasteAction(
                hasStrings: { true },
                readString: { "  興波咖啡 Simple Kaffa  " }
            ),
            .captureLink("興波咖啡 Simple Kaffa")
        )
        XCTAssertEqual(
            LiveSavedCaptureClipboard.resolvePasteAction(hasStrings: { true }, readString: { "  \n " }),
            .emptyClipboard
        )

        // 6. All 5 languages provide non-empty localized empty-clipboard feedback.
        let languages: [AppLanguage] = [.english, .traditionalChinese, .simplifiedChinese, .japanese, .korean]
        for lang in languages {
            let general = SaveCaptureClipboardAction.emptyClipboardMessage(language: lang, forGoogleMapsList: false)
            let maps = SaveCaptureClipboardAction.emptyClipboardMessage(language: lang, forGoogleMapsList: true)
            XCTAssertFalse(general.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(maps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertNotEqual(general, maps)
        }
    }

    func testLivePlaceDetailShareFallbackForInvalidCoordinatesAndPrivateNoteSafety() async throws {
        let invalidCoords: [(lat: Double, lng: Double)] = [
            (0, 0),
            (.nan, 121.5295),
            (25.0442, .nan),
            (91.0, 121.5295),
            (-91.0, 121.5295),
            (25.0442, 181.0),
            (25.0442, -181.0),
            (.infinity, 121.5295),
            (25.0442, -.infinity)
        ]

        let privateNote = "SUPER_SECRET_PRIVATE_NOTE_NEVER_SHARE"
        for coord in invalidCoords {
            var place = fixtures[0]
            place.latitude = coord.lat
            place.longitude = coord.lng
            place.note = privateNote

            XCTAssertNil(
                LivePlaceShortLinkResolver.fallbackURL(for: place),
                "Invalid coords (\(coord.lat), \(coord.lng)) must not produce a broken share URL"
            )

            var creatorCalls = 0
            let cache = LivePlaceShortLinkCache()
            let resolved = await LivePlaceShortLinkResolver.resolve(
                for: place,
                isSaved: true,
                cache: cache,
                creator: { _, _ in
                    creatorCalls += 1
                    return URL(string: "https://savvy.jeezlabs.io/p/ShouldNotRun")!
                }
            )
            XCTAssertNil(resolved)
            XCTAssertEqual(creatorCalls, 0, "Invalid coords must not call short-link backend")

            let target = LivePlaceShortLinkResolver.shareTarget(
                for: place,
                resolvedURL: nil,
                displayName: place.name,
                displayAddress: place.address
            )
            switch target {
            case .plainText(let text, let subject):
                XCTAssertEqual(subject, place.name)
                XCTAssertTrue(text.contains(place.name), "Plain-text fallback must include place name")
                XCTAssertFalse(text.contains("http"), "Invalid-coord fallback must stay plain text without broken URL")
                XCTAssertFalse(text.contains(privateNote), "Plain-text fallback must never leak private notes")
            case .url(let url, _):
                XCTFail("Expected plain-text share fallback for invalid coords (\(coord.lat), \(coord.lng)), got URL \(url)")
            }
        }

        // Valid coordinates produce a canonical URL share target, preferring prefetched short URL.
        let validPlace = fixtures[0]
        let defaultTarget = LivePlaceShortLinkResolver.shareTarget(
            for: validPlace,
            resolvedURL: nil,
            displayName: validPlace.name,
            displayAddress: validPlace.address
        )
        switch defaultTarget {
        case .url(let url, let subject):
            XCTAssertEqual(subject, validPlace.name)
            XCTAssertEqual(url.host?.lowercased(), LivePlaceShortLinkResolver.canonicalShareHost)
        case .plainText:
            XCTFail("Valid place coordinates must share canonical Savvy URL")
        }

        let shortURL = try XCTUnwrap(URL(string: "https://savvy.jeezlabs.io/p/Short99"))
        XCTAssertEqual(
            LivePlaceShortLinkResolver.shareTarget(
                for: validPlace,
                resolvedURL: shortURL,
                displayName: validPlace.name,
                displayAddress: validPlace.address
            ),
            .url(shortURL, subject: validPlace.name)
        )
    }

    func testPhotoStackClusterPinsMutedBasemapAndPrefetchBudget() async throws {
        // 1. Editorial muted basemap is enforced so venue photography carries visual energy.
        XCTAssertEqual(LiveLoupeMapRepresentable.preferredEmphasisStyle, .muted)

        // 2. Build realistic Taipei cluster pins (mix of photo-backed & unloaded) and test invariants.
        func makeSolidImage(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            }
        }
        let imgA = makeSolidImage(.systemOrange)
        let imgB = makeSolidImage(.systemTeal)
        let visualA = LiveMapPinImageStore.LoadedPinVisual(image: imgA, isPostPreview: false, version: 0)
        let visualB = LiveMapPinImageStore.LoadedPinVisual(image: imgB, isPostPreview: false, version: 0)

        let rawPlaces: [Place] = (0..<6).map { idx in
            Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8319-0000000000%02d", idx))!,
                name: "台北美食 \(idx)",
                address: "台北市大安區永康街 \(idx + 1) 號",
                latitude: 25.0330 + Double(idx) * 0.0002,
                longitude: 121.5295 + Double(idx) * 0.0002,
                googlePlaceId: nil, category: .food, status: .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                coordinateSystem: .wgs84,
                sourceImageUrl: idx == 2 ? "https://example.invalid/cover-2.jpg" : nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        let pins = rawPlaces.compactMap(LiveMapPlace.saved)
        XCTAssertEqual(pins.count, 6)

        let visualsByID: [String: LiveMapPinImageStore.LoadedPinVisual] = [
            pins[3].id: visualA,
            pins[5].id: visualB
        ]
        let forwardGroup = LiveExplorePinGroup(pins: pins, center: pins[0].coordinate)
        let reversedGroup = LiveExplorePinGroup(pins: Array(pins.reversed()), center: pins[0].coordinate)
        let selForward = LiveInteractiveMapSurface.clusterPhotoSelection(for: forwardGroup) { visualsByID[$0.id] }
        let selReversed = LiveInteractiveMapSurface.clusterPhotoSelection(for: reversedGroup) { visualsByID[$0.id] }
        XCTAssertEqual(selForward.primary?.id, pins[3].id, "Already-loaded visual must be chosen as primary photo deterministically")
        XCTAssertEqual(selForward.secondary?.id, pins[5].id, "Second loaded visual must fill the stacked back card")
        XCTAssertEqual(selForward.primary?.id, selReversed.primary?.id, "Cluster photo selection must be permutation-invariant")
        XCTAssertEqual(selForward.secondary?.id, selReversed.secondary?.id, "Secondary photo selection must be permutation-invariant")

        // 3. Prefetch candidate budget: single pins + cluster leads are NEVER displaced by secondary back-cards.
        let singleGroup = LiveExplorePinGroup(pins: [pins[0]], center: pins[0].coordinate)
        let multiGroup = LiveExplorePinGroup(pins: Array(pins[1...5]), center: pins[1].coordinate)
        let tightBudget = LiveInteractiveMapSurface.selectPhotoPrefetchCandidates(
            from: [singleGroup, multiGroup],
            visualFor: { visualsByID[$0.id] },
            maxBudget: 2
        )
        XCTAssertEqual(tightBudget.map(\.id), [pins[0].id, pins[3].id])
        let roomyBudget = LiveInteractiveMapSurface.selectPhotoPrefetchCandidates(
            from: [singleGroup, multiGroup],
            visualFor: { visualsByID[$0.id] },
            maxBudget: 4
        )
        XCTAssertEqual(roomyBudget.map(\.id), [pins[0].id, pins[3].id, pins[5].id])

        // 4. Visual signature & cache key distinguish different bundled (version == 0) lead pins.
        let descA = LiveLoupeGroupDescriptor(
            id: "group:test",
            group: forwardGroup,
            coordinate: forwardGroup.center,
            symbolName: "bookmark.fill",
            count: 16,
            prominent: true,
            hasRecentTopic: false,
            primaryVisual: visualA,
            primaryVisualPinID: pins[3].id,
            secondaryVisual: visualB,
            secondaryVisualPinID: pins[5].id,
            accessibilityID: "group.test",
            accessibilityLabel: "16 saved places",
            accessibilityValue: "",
            accessibilityHint: "Zooms in"
        )
        let descB = LiveLoupeGroupDescriptor(
            id: "group:test",
            group: forwardGroup,
            coordinate: forwardGroup.center,
            symbolName: "bookmark.fill",
            count: 16,
            prominent: true,
            hasRecentTopic: false,
            primaryVisual: visualB,
            primaryVisualPinID: pins[5].id,
            secondaryVisual: visualA,
            secondaryVisualPinID: pins[3].id,
            accessibilityID: "group.test",
            accessibilityLabel: "16 saved places",
            accessibilityValue: "",
            accessibilityHint: "Zooms in"
        )
        XCTAssertNotEqual(descA.visualSignature, descB.visualSignature)
        XCTAssertNotEqual(descA.renderCacheKey(scale: 3), descB.renderCacheKey(scale: 3))

        // 5. Sprite rendering: photo-stack (58x58 with die-cut teardrop tip) when visual loaded, compact monochrome pill when nil.
        let photoSprite = LiveLoupePinRenderer.shared.groupClusterSprite(for: descA, scale: 3)
        XCTAssertEqual(photoSprite.image.size, CGSize(width: 58, height: 58))
        XCTAssertEqual(photoSprite.coreRect.width, LiveMapLoupePhysics.basePhotoDiameter)

        var hotOverflowDesc = descA
        hotOverflowDesc.hasRecentTopic = true
        let hotSprite = LiveLoupePinRenderer.shared.groupClusterSprite(for: hotOverflowDesc, scale: 3)
        XCTAssertEqual(hotSprite.image.size, CGSize(width: 58, height: 58))

        // 6. Die-cut arched-category vinyl sticker POI sprite across English, zh-Hant, empty, and long labels.
        for label in ["Cafe", "Bar", "Shop", "美食", "咖啡", "", "SuperLongCategoryNameForFuzzing"] {
            var singleDesc = LiveLoupeSinglePinDescriptor.makeForSavedPin(pins[0], visual: visualA)
            singleDesc.categoryStickerLabel = label
            let sticker = LiveLoupePinRenderer.shared.singlePinStickerSprite(for: singleDesc, scale: 3)
            XCTAssertEqual(sticker.image.size, CGSize(width: 84, height: 80))
            XCTAssertEqual(sticker.coreRect.midX, 42, accuracy: 0.5)
            XCTAssertEqual(sticker.coreRect.midY, 46, accuracy: 0.5)
        }

        // 7. Fine-grained Place.mapStickerLabel subtype inference + ASCII word-boundary counterexample proofs.
        func makeNamedPlace(_ name: String, category: PlaceCategory = .food, vibes: [String]? = nil, dishes: [String]? = nil) -> Place {
            var p = Place(
                id: UUID(), name: name, address: "台北市", latitude: 25.04, longitude: 121.54,
                googlePlaceId: nil, category: category, status: .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: dishes, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            p.vibeTags = vibes
            return p
        }
        XCTAssertEqual(makeNamedPlace("醇一拉麵").mapStickerLabel(language: .traditionalChinese), "拉麵")
        XCTAssertEqual(makeNamedPlace("醇一拉麵").mapStickerLabel(language: .english), "Ramen")
        XCTAssertEqual(makeNamedPlace("永康牛肉麵").mapStickerLabel(language: .traditionalChinese), "牛肉麵")
        XCTAssertEqual(makeNamedPlace("阜杭豆漿").mapStickerLabel(language: .traditionalChinese), "早餐")
        XCTAssertEqual(makeNamedPlace("東區選物店", category: .shopping).mapStickerLabel(language: .traditionalChinese), "選物")
        XCTAssertEqual(makeNamedPlace("Draft Land", category: .bar).mapStickerLabel(language: .traditionalChinese), "調酒")
        XCTAssertEqual(makeNamedPlace("MUME", category: .food, vibes: ["餐酒館"]).mapStickerLabel(language: .traditionalChinese), "餐酒館")
        XCTAssertEqual(makeNamedPlace("Simple Kaffa", category: .cafe, dishes: ["手沖咖啡"]).mapStickerLabel(language: .traditionalChinese), "手沖")
        // Word-boundary false-positive counterexamples: "photo" != "pho", "space" != "spa", "public" != "pub", "steak" != "tea".
        XCTAssertEqual(makeNamedPlace("Photo Studio", category: .attraction).mapStickerLabel(language: .english), "Sight")
        XCTAssertEqual(makeNamedPlace("Art Space", category: .attraction).mapStickerLabel(language: .english), "Sight")
        XCTAssertEqual(makeNamedPlace("Public Kitchen", category: .food).mapStickerLabel(language: .english), "Food")
        XCTAssertEqual(makeNamedPlace("Prime Steakhouse", category: .food).mapStickerLabel(language: .english), "Steak")
        // Rule-precedence, mixed CJK+ASCII boundary, and bigram invariants for the O(n) precompiled StickerSubtypeIndex.
        XCTAssertEqual(makeNamedPlace("台北拉麵配牛肉麵", category: .food).mapStickerLabel(language: .traditionalChinese), "牛肉麵")
        XCTAssertEqual(makeNamedPlace("Izakaya Ramen Bar", category: .food).mapStickerLabel(language: .english), "Ramen")
        XCTAssertEqual(makeNamedPlace("台北ramen館", category: .food).mapStickerLabel(language: .traditionalChinese), "拉麵")
        XCTAssertEqual(makeNamedPlace("Hot Pot House", category: .food).mapStickerLabel(language: .english), "Hotpot")
        XCTAssertEqual(makeNamedPlace("Hot  Pot House", category: .food).mapStickerLabel(language: .english), "Food")
        XCTAssertEqual(makeNamedPlace("Taipei 1914 Park", category: .attraction).mapStickerLabel(language: .traditionalChinese), "展覽")
        // Category-scoped regression checks on real user venues (zero cross-category mislabels).
        XCTAssertEqual(makeNamedPlace("人和館 靜安寺店", category: .food).mapStickerLabel(language: .traditionalChinese), "美食")
        XCTAssertEqual(makeNamedPlace("雅痞書店", category: .food).mapStickerLabel(language: .traditionalChinese), "美食")
        XCTAssertEqual(makeNamedPlace("COFFEE XOVER 咖啡手搖概念店", category: .cafe).mapStickerLabel(language: .traditionalChinese), "咖啡")
        XCTAssertEqual(makeNamedPlace("Simple Kaffa 興波咖啡", category: .cafe, dishes: ["焦糖布丁"]).mapStickerLabel(language: .traditionalChinese), "咖啡")
        XCTAssertEqual(makeNamedPlace("自在天 昆布水つけ麺", category: .food).mapStickerLabel(language: .traditionalChinese), "拉麵")
        XCTAssertEqual(makeNamedPlace("螺螄福 正宗柳州螺螄粉", category: .food).mapStickerLabel(language: .traditionalChinese), "麵食")
        XCTAssertEqual(makeNamedPlace("漁品軒海鮮木桶魚餐廳", category: .food).mapStickerLabel(language: .traditionalChinese), "海鮮")
        XCTAssertEqual(makeNamedPlace("Power Beef 日式烤牛肉飯小酒館", category: .food).mapStickerLabel(language: .traditionalChinese), "餐酒館")
        XCTAssertEqual(makeNamedPlace("花園大飯店", category: .stay).mapStickerLabel(language: .traditionalChinese), "飯店")

        // 7b. Apple Look Around street-view thumbnails must remain disabled by default on live map pins.
        XCTAssertFalse(LiveMapPinImageStore.usesLookAroundByDefault)

        // 7c. Close-pin Spiderfy radial fan-out invariants (2..6 pins fan out cleanly without overlap, safe on NaN/antimeridian).
        let spiderfySpan = MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.008)
        let spiderPins: [LiveMapPlace] = try (0..<4).map { idx in
            var p = makeNamedPlace("鄰近小店 \(idx)", category: .food)
            p.latitude = 25.0330 + Double(idx) * 0.00004
            p.longitude = 121.5430 + Double(idx) * 0.00004
            return try XCTUnwrap(LiveMapPlace.saved(p))
        }
        let spiderGroups = LiveExplorePinGroup.group(spiderPins, span: spiderfySpan)
        let closeCluster = try XCTUnwrap(spiderGroups.first(where: { $0.pins.count == 4 }))
        XCTAssertTrue(LiveMapSpiderfyLayout.canSpiderfy(group: closeCluster, visibleSpan: spiderfySpan, canZoomCloser: true))
        XCTAssertFalse(LiveMapSpiderfyLayout.canSpiderfy(group: closeCluster, visibleSpan: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.06), canZoomCloser: true))
        XCTAssertTrue(LiveMapSpiderfyLayout.canSpiderfy(group: closeCluster, visibleSpan: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.06), canZoomCloser: false))
        let fanned = LiveMapSpiderfyLayout.fanOut(group: closeCluster, visibleSpan: spiderfySpan)
        XCTAssertEqual(fanned.count, 4)
        for i in 0..<fanned.count {
            for j in (i + 1)..<fanned.count {
                let dLat = fanned[i].displayCoordinate.latitude - fanned[j].displayCoordinate.latitude
                let dLon = fanned[i].displayCoordinate.longitude - fanned[j].displayCoordinate.longitude
                XCTAssertGreaterThan(hypot(dLat, dLon), 0.0005, "Spiderfied siblings must stay cleanly separated")
            }
        }
        XCTAssertTrue(LiveMapSpiderfyLayout.fanOut(group: closeCluster, visibleSpan: MKCoordinateSpan(latitudeDelta: .nan, longitudeDelta: 0)).isEmpty)
        let nanCenterGroup = LiveExplorePinGroup(
            pins: closeCluster.pins,
            center: CLLocationCoordinate2D(latitude: .nan, longitude: 121.5430)
        )
        XCTAssertTrue(LiveMapSpiderfyLayout.fanOut(group: nanCenterGroup, visibleSpan: spiderfySpan).isEmpty)

        // 7d. Canonical non-Google cover_image wiring: populates saved pins (Wikimedia + Savvy-owned),
        // strictly blocks Google cover URLs (G6), and keeps default Look Around disabled.
        let canonicalAPIBase = "https://api.savvy.example"
        let canonicalWikiURL = try XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/a/ad/Taipei_Shop.jpg"))
        let canonicalSavvyURL = try XCTUnwrap(URL(string: "\(canonicalAPIBase)/assets/venues/taipei-shop.jpg"))
        func makeCanonicalRecordWithCover(
            id: String, name: String, lat: Double, lng: Double,
            googleID: String? = nil, coverURL: String, coverSource: String
        ) throws -> CanonicalPlaceRecord {
            let gidField = googleID.map { "\"google_place_id\": \"\($0)\"" } ?? ""
            let raw = """
            {
              "savvy_place_id": "\(id)",
              "canonical_name": "\(name)",
              "category": "restaurant",
              "city": "taipei",
              "region_jurisdiction": "TW",
              "canonical_wgs84": { "lat": \(lat), "lng": \(lng) },
              "coord_precision": "exact",
              "external_refs": { \(gidField) },
              "unbiased_consensus": {
                "summary": "好評",
                "highlights": ["必吃"],
                "caveats": [],
                "anti_ad_badge": { "zero_paid_ads": true, "label_zh": "無業配", "label_en": "Ad-free", "quarantined_count": 0, "verified_source_count": 3 },
                "source_count": 3,
                "creator_count": 2,
                "platform_breakdown": { "threads": 3 },
                "freshness_updated_at": "2026-12-18T00:00:00Z"
              },
              "cover_image": {
                "url": "\(coverURL)",
                "source": "\(coverSource)",
                "license": "CC BY-SA 4.0",
                "attribution": "Savvy Verified"
              },
              "pack_version": "test-cover",
              "updated_at": "2026-12-18T00:00:00Z"
            }
            """
            return try JSONDecoder().decode(CanonicalPlaceRecord.self, from: Data(raw.utf8))
        }
        let canonicalCoverStore = CanonicalSocialConsensusStore(
            bundle: Bundle(for: LivePlanningSurfaceTests.self),
            apiBaseURL: nil,
            loadBundledSynchronously: true
        )
        canonicalCoverStore.ingest(
            places: [
                try makeCanonicalRecordWithCover(
                    id: "svp_taipei_wiki", name: "永康老麵店", lat: 25.0332, lng: 121.5298,
                    googleID: "ChIJ_canonical_wiki_1",
                    coverURL: canonicalWikiURL.absoluteString, coverSource: "wikimedia_commons"
                ),
                try makeCanonicalRecordWithCover(
                    id: "svp_taipei_savvy", name: "大稻埕古早味", lat: 25.0558, lng: 121.5101,
                    coverURL: "/assets/venues/taipei-shop.jpg", coverSource: "savvy_owned"
                ),
                try makeCanonicalRecordWithCover(
                    id: "svp_taipei_evil_google", name: "違規谷歌圖店", lat: 25.0411, lng: 121.5432,
                    googleID: "ChIJ_canonical_evil_google",
                    coverURL: "https://lh3.googleusercontent.com/p/AF1QipForbiddenMapLeak",
                    coverSource: "wikimedia_commons"
                )
            ],
            links: [],
            version: "test-cover",
            overwrite: true
        )
        var savedWikiPlace = makeNamedPlace("永康老麵店", category: .food)
        savedWikiPlace.latitude = 25.0332; savedWikiPlace.longitude = 121.5298
        savedWikiPlace.googlePlaceId = "ChIJ_canonical_wiki_1"
        savedWikiPlace.businessPhotoUrls = ["https://maps.googleapis.com/maps/api/place/photo?photoreference=blocked123"]
        let savedWikiPin = try XCTUnwrap(LiveMapPlace.saved(savedWikiPlace))

        var savedSavvyPlace = makeNamedPlace("大稻埕古早味", category: .food)
        savedSavvyPlace.latitude = 25.0559; savedSavvyPlace.longitude = 121.5102
        savedSavvyPlace.businessPhotoUrls = ["https://maps.googleapis.com/maps/api/place/photo?photoreference=blocked456"]
        let savedSavvyPin = try XCTUnwrap(LiveMapPlace.saved(savedSavvyPlace))

        var savedBlockedGooglePlace = makeNamedPlace("違規谷歌圖店", category: .food)
        savedBlockedGooglePlace.latitude = 25.0411; savedBlockedGooglePlace.longitude = 121.5432
        savedBlockedGooglePlace.googlePlaceId = "ChIJ_canonical_evil_google"
        savedBlockedGooglePlace.businessPhotoUrls = ["https://maps.googleapis.com/maps/api/place/photo?photoreference=blocked789"]
        let savedBlockedGooglePin = try XCTUnwrap(LiveMapPlace.saved(savedBlockedGooglePlace))

        let canonicalCoverMap = LiveInteractiveMapSurface.buildPublicCoverURLByPlaceID(
            pins: [savedWikiPin, savedSavvyPin, savedBlockedGooglePin],
            publicVenues: [],
            consensusStore: canonicalCoverStore,
            apiBaseURL: canonicalAPIBase
        )
        XCTAssertEqual(canonicalCoverMap[savedWikiPin.place.id], canonicalWikiURL)
        XCTAssertEqual(canonicalCoverMap[savedSavvyPin.place.id], canonicalSavvyURL)
        XCTAssertNil(canonicalCoverMap[savedBlockedGooglePin.place.id], "Google cover_image URLs must remain strictly blocked on Apple MapKit")

        var canonicalFetchedURLs: [URL] = []
        let canonicalPinStore = LiveMapPinImageStore(
            apiBaseURL: canonicalAPIBase,
            remoteImageLoader: { url in
                await MainActor.run { canonicalFetchedURLs.append(url) }
                if url == canonicalWikiURL { return imgA }
                if url == canonicalSavvyURL { return imgB }
                return nil
            },
            mapSafeHydrator: { _ in [] }
        )
        await canonicalPinStore.prefetch(
            pins: [savedWikiPin, savedSavvyPin, savedBlockedGooglePin],
            publicCoverURLs: canonicalCoverMap
        )
        let loadedWiki = try XCTUnwrap(canonicalPinStore.visual(for: savedWikiPin))
        XCTAssertTrue(loadedWiki.image === imgA)
        XCTAssertFalse(loadedWiki.isPostPreview)
        let loadedSavvy = try XCTUnwrap(canonicalPinStore.visual(for: savedSavvyPin))
        XCTAssertTrue(loadedSavvy.image === imgB)
        XCTAssertFalse(loadedSavvy.isPostPreview)
        XCTAssertNil(
            canonicalPinStore.visual(for: savedBlockedGooglePin),
            "Pin with only Google URLs must stay nil with default Look Around disabled"
        )
        XCTAssertEqual(Set(canonicalFetchedURLs), Set([canonicalWikiURL, canonicalSavvyURL]))
        XCTAssertTrue(canonicalFetchedURLs.allSatisfy {
            LiveMapPinPhotoSource.isMapKitSafeRemoteURL($0, apiBaseURL: canonicalAPIBase)
        })

        // 8. Unsaved cross-platform trending spotlights: strict saved exclusion, 14-day time-decay ranking,
        // antimeridian spatial de-crowding, hostile inputs, and dot/pill sprite geometry.
        var consensusHotPlace = makeNamedPlace("興波咖啡", category: .cafe)
        consensusHotPlace.googlePlaceId = "g-simple-kaffa"
        let refNow = ISO8601DateFormatter().date(from: "2026-12-19T12:00:00Z")!
        func makeConsensusHit(
            id: String, name: String, lat: Double, lng: Double,
            sources: Int, creators: Int, platforms: [String: Int], updated: String,
            googleID: String? = nil
        ) throws -> ResolvedPlaceConsensus {
            let platJSON = try String(data: JSONSerialization.data(withJSONObject: platforms), encoding: .utf8)!
            let gidField = googleID.map { "\"google_place_id\": \"\($0)\"" } ?? ""
            let raw = """
            {
              "savvy_place_id": "\(id)",
              "canonical_name": "\(name)",
              "category": "restaurant",
              "city": "Taipei",
              "region_jurisdiction": "TW",
              "canonical_wgs84": { "lat": \(lat), "lng": \(lng) },
              "coord_precision": "exact",
              "external_refs": { \(gidField) },
              "unbiased_consensus": {
                "summary": "好評",
                "highlights": ["必吃"],
                "caveats": [],
                "anti_ad_badge": { "zero_paid_ads": true, "label_zh": "無業配", "label_en": "Ad-free", "quarantined_count": 0, "verified_source_count": \(sources) },
                "source_count": \(sources),
                "creator_count": \(creators),
                "platform_breakdown": \(platJSON),
                "freshness_updated_at": "\(updated)"
              },
              "pack_version": "test-weekly",
              "updated_at": "\(updated)"
            }
            """
            let rec = try JSONDecoder().decode(CanonicalPlaceRecord.self, from: Data(raw.utf8))
            return ResolvedPlaceConsensus(place: rec, verifiedSources: [])
        }

        let viralRecent = try makeConsensusHit(
            id: "svp_viral_recent", name: "新爆紅拉麵", lat: 25.0560, lng: 121.5450,
            sources: 8, creators: 7, platforms: ["threads": 4, "instagram": 2, "youtube": 2],
            updated: "2026-12-16T08:00:00Z" // 3 days old -> strong 14d boost
        )
        let staleEvergreen = try makeConsensusHit(
            id: "svp_stale_evergreen", name: "老牌經典名店", lat: 25.0220, lng: 121.5550,
            sources: 12, creators: 9, platforms: ["blog": 12],
            updated: "2026-08-01T08:00:00Z" // ~140 days old -> decayed
        )
        let alreadySavedHit = try makeConsensusHit(
            id: "svp_already_saved", name: "興波咖啡", lat: 25.0442, lng: 121.5295,
            sources: 30, creators: 25, platforms: ["threads": 15, "instagram": 15],
            updated: "2026-12-18T08:00:00Z", googleID: "g-simple-kaffa"
        )
        let lowSignalNoise = try makeConsensusHit(
            id: "svp_low_signal", name: "低討論小店", lat: 25.0700, lng: 121.5500,
            sources: 1, creators: 1, platforms: ["blog": 1],
            updated: "2026-12-18T08:00:00Z"
        )
        let spotlights = LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [staleEvergreen, alreadySavedHit, viralRecent, lowSignalNoise],
            savedPlaces: [consensusHotPlace],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.045, longitude: 121.540),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ),
            language: .traditionalChinese,
            referenceDate: refNow
        )
        XCTAssertEqual(spotlights.map(\.label), ["新爆紅拉麵", "老牌經典名店"],
                       "Recent cross-platform viral spot must outrank stale single-platform spot, while saved & low-signal spots are strictly excluded")
        XCTAssertTrue(spotlights[0].isRecentBuzz)
        XCTAssertFalse(spotlights[1].isRecentBuzz)

        // Distinct branches sharing a canonical name (>120m apart, distinct provider IDs) must both survive,
        // and the higher-buzz branch encountered second must still win top rank.
        let branchWeak = try makeConsensusHit(
            id: "svp_dtf_branch_a", name: "鼎泰豐", lat: 25.0330, lng: 121.5300,
            sources: 3, creators: 2, platforms: ["threads": 3], updated: "2026-12-10T08:00:00Z",
            googleID: "g-dtf-xinyi"
        )
        let branchViral = try makeConsensusHit(
            id: "svp_dtf_branch_b", name: "鼎泰豐", lat: 25.0550, lng: 121.5650,
            sources: 14, creators: 10, platforms: ["threads": 6, "instagram": 4, "youtube": 4], updated: "2026-12-18T08:00:00Z",
            googleID: "g-dtf-a4"
        )
        let branchSpotlights = LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [branchWeak, branchViral],
            savedPlaces: [],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.044, longitude: 121.547),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ),
            language: .traditionalChinese,
            referenceDate: refNow
        )
        XCTAssertEqual(branchSpotlights.count, 2, "Distinct branches kilometers apart with different provider IDs must not collapse by name alone")
        XCTAssertEqual(branchSpotlights.first?.pin.place.googlePlaceId, "g-dtf-a4", "Higher-buzz branch must rank first regardless of input order")

        // Source-filter compliance: .friends excludes public spotlights; platform filter retains only matching platform.
        XCTAssertTrue(LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [viralRecent, staleEvergreen],
            savedPlaces: [],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.045, longitude: 121.540),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ),
            sourceFilter: .friends,
            referenceDate: refNow
        ).isEmpty)
        let threadsOnlySpotlights = LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [viralRecent, staleEvergreen],
            savedPlaces: [],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 25.045, longitude: 121.540),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ),
            sourceFilter: .threads,
            referenceDate: refNow
        )
        XCTAssertEqual(threadsOnlySpotlights.map(\.label), ["新爆紅拉麵"], "Platform source filter must exclude spotlights without matching platform")

        // Discovery-mode deduplication: ordinary .publicPost discovery pins matching an active spotlight are removed,
        // while saved pins AND .search (including pending review:) pins are always preserved.
        let savedPinSample = try XCTUnwrap(LiveMapPlace.saved(consensusHotPlace))
        let dupDiscoveryPin = spotlights[0].pin
        let searchMapItem = MKMapItem(placemark: MKPlacemark(coordinate: dupDiscoveryPin.coordinate))
        searchMapItem.name = dupDiscoveryPin.place.name
        let reviewOrSearchPin = try XCTUnwrap(LiveMapPlace.search(searchMapItem))
        let dedupedPins = LiveInteractiveMapSurface.excludingSpotlightDuplicates(
            from: [savedPinSample, dupDiscoveryPin, reviewOrSearchPin],
            spotlights: spotlights
        )
        XCTAssertEqual(
            dedupedPins.map(\.id),
            [savedPinSample.id, reviewOrSearchPin.id],
            "Spotlight deduplication must remove only overlapping .publicPost pins while preserving saved and .search/review pins"
        )

        // Antimeridian de-crowding counterexample (179.99° vs -179.99° = 0.02° apart, must suppress overlapping duplicate).
        let antiWest = try makeConsensusHit(
            id: "svp_anti_west", name: "Fiji West Spot", lat: -16.8, lng: 179.995,
            sources: 10, creators: 8, platforms: ["threads": 5, "youtube": 5], updated: "2026-12-18T08:00:00Z"
        )
        let antiEast = try makeConsensusHit(
            id: "svp_anti_east", name: "Fiji East Spot", lat: -16.8, lng: -179.995,
            sources: 9, creators: 7, platforms: ["threads": 5, "youtube": 4], updated: "2026-12-18T08:00:00Z"
        )
        let antiSpotlights = LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [antiWest, antiEast],
            savedPlaces: [],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: -16.8, longitude: 179.99),
                span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
            ),
            language: .english,
            referenceDate: refNow
        )
        XCTAssertEqual(antiSpotlights.count, 1, "Antimeridian-straddling spotlights 0.01° apart must de-crowd cleanly")

        // Hostile NaN region & hostile dot/pill sprites must never crash.
        XCTAssertTrue(LiveMapTrendingSpotlightEngine.compute(
            consensusHits: [viralRecent],
            savedPlaces: [],
            visibleRegion: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: .nan, longitude: 121.5),
                span: MKCoordinateSpan(latitudeDelta: .infinity, longitudeDelta: 0)
            )
        ).isEmpty)

        for hostileScale: CGFloat in [.nan, .infinity, -2, 0, 3] {
            let dotSprite = LiveLoupePinRenderer.shared.trendingSpotlightDotImage(isActive: false, scale: hostileScale)
            XCTAssertEqual(dotSprite.size, CGSize(width: 28, height: 28))
            for hostileLabel in ["", "寧夏夜市", "🔥 Very Long Multilingual Cafe Restaurant Bar Name 12345"] {
                let pillSprite = LiveLoupePinRenderer.shared.trendingSpotlightPillImage(
                    label: hostileLabel, discussionCount: hostileScale.isFinite ? 150 : -5, isActive: false, scale: hostileScale
                )
                XCTAssertEqual(pillSprite.size.height, 36)
                XCTAssertLessThanOrEqual(pillSprite.size.width, 184)
            }
        }

        var fallbackDesc = descA
        fallbackDesc.primaryVisual = nil
        fallbackDesc.primaryVisualPinID = nil
        fallbackDesc.secondaryVisual = nil
        fallbackDesc.secondaryVisualPinID = nil
        let fallbackSprite = LiveLoupePinRenderer.shared.groupClusterSprite(for: fallbackDesc, scale: 3)
        XCTAssertEqual(fallbackSprite.image.size.height, 32)
    }

    func testMapOverviewPhotoStackClustersMutedBasemapScreenshot() async throws {
        // Mirrors Taipei city-overview density (Daan cluster + Zhongzheng cluster + south pair + lone pins)
        // with default heatZones = [] and muted basemap so visual craft is verified on Simulator.
        func makeEditorialFoodPhoto(bg: UIColor, accent: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { ctx in
                bg.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
                accent.setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 20, y: 20, width: 80, height: 80))
                UIColor.white.withAlphaComponent(0.35).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 38, y: 36, width: 44, height: 44))
            }
        }
        let urls = (0..<6).map { URL(string: "https://images.unsplash.com/photo-taipei-cluster-\($0).jpg")! }
        let palette: [(UIColor, UIColor)] = [
            (UIColor(red: 0.88, green: 0.52, blue: 0.28, alpha: 1), UIColor(red: 0.62, green: 0.24, blue: 0.12, alpha: 1)),
            (UIColor(red: 0.24, green: 0.36, blue: 0.28, alpha: 1), UIColor(red: 0.86, green: 0.78, blue: 0.56, alpha: 1)),
            (UIColor(red: 0.72, green: 0.26, blue: 0.22, alpha: 1), UIColor(red: 0.96, green: 0.85, blue: 0.62, alpha: 1)),
            (UIColor(red: 0.30, green: 0.22, blue: 0.18, alpha: 1), UIColor(red: 0.84, green: 0.66, blue: 0.44, alpha: 1)),
            (UIColor(red: 0.82, green: 0.68, blue: 0.36, alpha: 1), UIColor(red: 0.46, green: 0.26, blue: 0.16, alpha: 1)),
            (UIColor(red: 0.22, green: 0.34, blue: 0.44, alpha: 1), UIColor(red: 0.92, green: 0.76, blue: 0.54, alpha: 1))
        ]
        let imagesByURL: [URL: UIImage] = Dictionary(
            uniqueKeysWithValues: zip(urls, palette).map { url, colors in
                (url, makeEditorialFoodPhoto(bg: colors.0, accent: colors.1))
            }
        )

        let coords: [(String, Double, Double, Int, PlaceCategory)] = [
            // Daan East pocket (3 overlapping spots -> photo-stack cluster + 3 spread nearby)
            ("東區拉麵 1", 25.0415, 121.5510, 0, .food),
            ("東區燒肉 2", 25.0417, 121.5513, 1, .food),
            ("東區咖啡 3", 25.0412, 121.5508, 2, .cafe),
            ("東區選物店", 25.0445, 121.5565, 3, .shopping),
            ("大安微醺酒吧", 25.0365, 121.5475, 4, .bar),
            ("仁愛手沖咖啡", 25.0378, 121.5390, 5, .cafe),
            // Yongkang / Daan West pocket
            ("永康牛肉麵", 25.0330, 121.5295, 2, .food),
            ("永康豆花", 25.0332, 121.5298, 0, .food),
            ("青田茶館", 25.0285, 121.5335, 1, .cafe),
            // Zhongzheng / Huashan center focal spots (bloom into die-cut arched-category stickers!)
            ("阜杭豆漿", 25.0442, 121.5248, 3, .food),
            ("興波咖啡", 25.0446, 121.5310, 5, .cafe),
            ("松江小酒吧", 25.0505, 121.5332, 4, .bar),
            // Zhongshan pocket
            ("中山赤峰拉麵", 25.0548, 121.5205, 1, .food),
            ("中山選物咖啡", 25.0551, 121.5209, 4, .cafe),
            ("中山設計選品", 25.0598, 121.5255, 0, .shopping),
            // Outer edge pins (stay clean circular photo coins!)
            ("大稻埕茶行", 25.0568, 121.5105, 2, .attraction),
            ("民生社區烘焙", 25.0595, 121.5605, 5, .cafe),
            ("三重滷肉飯", 25.0630, 121.4880, 0, .food),
            ("士林夜市胡椒餅", 25.0840, 121.5242, 3, .food)
        ]
        let savedPlaces: [Place] = coords.enumerated().map { idx, item in
            var place = Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8320-0000000000%02d", idx))!,
                name: item.0, address: "台北市大安區", latitude: item.1, longitude: item.2,
                googlePlaceId: nil, category: item.4, status: .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .threads,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            place.businessPhotoUrls = [urls[item.3].absoluteString]
            return place
        }
        let pins = savedPlaces.compactMap(LiveMapPlace.saved)
        let store = LiveMapPinImageStore(
            apiBaseURL: nil,
            bundledImageLoader: { _ in nil },
            remoteImageLoader: { url in imagesByURL[url] },
            mapSafeHydrator: { _ in [] },
            lookAroundLoader: { _ in nil }
        )
        await store.prefetch(pins: pins, publicCoverURLs: [:])
        XCTAssertEqual(pins.compactMap { store.visual(for: $0) }.count, pins.count, "All overview fixture pins must decode map-safe photos")

        let taipeiOverview = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.0520, longitude: 121.5260),
            span: MKCoordinateSpan(latitudeDelta: 0.088, longitudeDelta: 0.072)
        )
        // Realistic unsaved cross-platform Taipei trending spotlights (e.g. 寧夏夜市 / 晶華軒 / 饒河夜市 / 南機場夜市 / 大碗公當歸羊肉)
        // rendered as minimal white Rose-Coral flame dots -> `🔥 店名 · N` pills in center loupe, strictly distinct from saved photo stickers.
        let unsavedSpotlightSpecs: [(String, Double, Double, Int, Int)] = [
            ("寧夏夜市", 25.0565, 121.5153, 37, 4),
            ("平安喜樂", 25.0525, 121.5355, 17, 2),
            ("大碗公當歸羊肉", 25.0392, 121.5162, 14, 4),
            ("南機場夜市", 25.0289, 121.5060, 13, 4),
            ("晶華軒", 25.0680, 121.5360, 13, 2),
            ("饒河夜市", 25.0509, 121.5565, 17, 5)
        ]
        let unsavedSpotlights: [LiveMapTrendingSpotlight] = unsavedSpotlightSpecs.enumerated().compactMap { idx, spec in
            let p = Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8321-0000000000%02d", idx))!,
                name: spec.0, address: "台北市", latitude: spec.1, longitude: spec.2,
                googlePlaceId: nil, category: .food, status: .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .threads,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            guard let pin = LiveMapPlace.saved(p) else { return nil }
            return LiveMapTrendingSpotlight(
                id: "trending:fixture:\(idx)",
                pin: pin,
                label: spec.0,
                discussionCount: spec.3,
                platformCount: spec.4,
                buzzScore: Double(spec.3 * spec.4),
                isRecentBuzz: true
            )
        }
        try await recordComponent("map-overview-photo-stack-muted", fullBleed: true) {
            LiveInteractiveMapSurface(
                position: .constant(.region(taipeiOverview)),
                pins: pins,
                routes: [],
                activePinID: nil,
                friends: [],
                publicVenues: [],
                heatZones: [],
                trendingSpotlights: unsavedSpotlights,
                ownerSubject: "component-fixture",
                sessionGeneration: 0,
                pinImageStore: store,
                onSelect: { _ in XCTFail("Rendering must not tap any pin") },
                onCameraSettled: { _, _ in }
            )
            .ignoresSafeArea()
        }
    }

    func testOverlordMapClusterPhotoStackGriefAndMultiCityBudget() throws {
        // 0. Default heat-zone single source of truth must be disabled.
        XCTAssertFalse(LiveMapHeatZoneEngine.defaultEnabled)

        // 1. Hostile scale, count, and empty UIImage grief matrix (must never crash or produce non-finite sizes).
        let validImage = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { ctx in
            UIColor.systemBrown.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        let emptyImage = UIImage()
        let basePlace = Place(
            id: UUID(uuidString: "00000000-0000-4000-8390-000000000001")!,
            name: "Grief Spot", address: "台北市大安區", latitude: 25.033, longitude: 121.530,
            googlePlaceId: nil, category: .food, status: .wantToGo,
            rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
            coordinateSystem: .wgs84, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let basePin = try XCTUnwrap(LiveMapPlace.saved(basePlace))
        let baseGroup = LiveExplorePinGroup(pins: [basePin, basePin], center: basePin.coordinate)

        let hostileScales: [CGFloat] = [.nan, .infinity, -.infinity, -5, 0, 0.5, 2, 3, 12]
        let hostileCounts: [Int] = [-99, 0, 1, 2, 99, 100, 999_999]
        for scale in hostileScales {
            let clamped = LiveLoupePinRenderer.clampedScale(scale)
            XCTAssertTrue(clamped.isFinite && clamped >= 2.0 && clamped <= 4.0)
            for count in hostileCounts {
                let desc = LiveLoupeGroupDescriptor(
                    id: "grief:\(count)",
                    group: baseGroup,
                    coordinate: baseGroup.center,
                    symbolName: "bookmark.fill",
                    count: count,
                    prominent: true,
                    hasRecentTopic: count % 2 == 0,
                    primaryVisual: .init(image: count < 0 ? emptyImage : validImage, isPostPreview: false, version: 1),
                    primaryVisualPinID: basePin.id,
                    secondaryVisual: .init(image: emptyImage, isPostPreview: false, version: 0),
                    secondaryVisualPinID: "secondary:\(count)",
                    accessibilityID: "grief",
                    accessibilityLabel: "grief",
                    accessibilityValue: "",
                    accessibilityHint: ""
                )
                let key = desc.renderCacheKey(scale: scale)
                XCTAssertFalse(key.isEmpty)
                let sprite = LiveLoupePinRenderer.shared.groupClusterSprite(for: desc, scale: scale)
                XCTAssertEqual(sprite.image.size, CGSize(width: 58, height: 58))
                let pill = LiveLoupePinRenderer.shared.groupPillImage(symbolName: "bookmark.fill", count: count, prominent: true, scale: scale)
                XCTAssertEqual(pill.size.height, 32)
            }
            let heat = LiveLoupePinRenderer.shared.heatZonePillImage(label: "大安區", discussionCount: 16, scale: scale)
            XCTAssertEqual(heat.size.height, 30)
        }

        // 2. Multi-city 200-pin vault seed: 35 off-screen Tokyo clusters MUST NOT starve 3 Taipei viewport clusters' secondary photos.
        var multiCityGroups: [LiveExplorePinGroup] = []
        var nextID = 1
        func makePin(lat: Double, lon: Double, hasPhoto: Bool) -> LiveMapPlace {
            defer { nextID += 1 }
            var place = Place(
                id: UUID(uuidString: String(format: "00000000-0000-4000-8391-%012d", nextID))!,
                name: "Venue \(nextID)", address: "Addr \(nextID)", latitude: lat, longitude: lon,
                googlePlaceId: nil, category: .food, status: .wantToGo,
                rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                coordinateSystem: .wgs84, sourceImageUrl: nil,
                extractedDishes: nil, priceRange: nil, recommender: nil,
                googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            if hasPhoto {
                place.businessPhotoUrls = ["https://images.unsplash.com/photo-\(nextID).jpg"]
            }
            return LiveMapPlace.saved(place)!
        }
        for i in 0..<35 {
            let lat = 35.65 + Double(i) * 0.002
            let lon = 139.70 + Double(i % 5) * 0.002
            let p1 = makePin(lat: lat, lon: lon, hasPhoto: true)
            let p2 = makePin(lat: lat + 0.0001, lon: lon + 0.0001, hasPhoto: true)
            multiCityGroups.append(LiveExplorePinGroup(pins: [p1, p2], center: p1.coordinate))
        }
        var taipeiExpectedIDs = Set<String>()
        for i in 0..<3 {
            let lat = 25.035 + Double(i) * 0.008
            let lon = 121.530 + Double(i) * 0.006
            let p1 = makePin(lat: lat, lon: lon, hasPhoto: true)
            let p2 = makePin(lat: lat + 0.0002, lon: lon + 0.0002, hasPhoto: true)
            taipeiExpectedIDs.insert(p1.id)
            taipeiExpectedIDs.insert(p2.id)
            multiCityGroups.append(LiveExplorePinGroup(pins: [p1, p2], center: p1.coordinate))
        }
        let taipeiViewport = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.042, longitude: 121.536),
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        )
        let scopedCandidates = LiveInteractiveMapSurface.selectPhotoPrefetchCandidates(
            from: multiCityGroups,
            visibleRegion: taipeiViewport,
            visualFor: { _ in nil },
            maxBudget: 24
        )
        XCTAssertEqual(Set(scopedCandidates.map(\.id)), taipeiExpectedIDs,
                       "Off-screen Tokyo clusters must never starve active Taipei cluster secondary photos")

        // 3. 200-trial seeded LCG fuzzer: verify O(k) fast-path clusterPhotoSelection matches full reference sort & permutation invariance.
        var rng: UInt64 = 0x5A77_1001
        func nextRand() -> UInt64 {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return rng >> 32
        }
        let visualMarker = LiveMapPinImageStore.LoadedPinVisual(image: validImage, isPostPreview: false, version: 1)
        func referenceSelection(_ pins: [LiveMapPlace], loaded: Set<String>) -> (String?, String?) {
            func refRank(_ pin: LiveMapPlace) -> (Int, Int, Int, String) {
                let hasLoaded = loaded.contains(pin.id) ? 0 : 1
                let sourceRank: Int = {
                    switch LiveMapPinPhotoSource.resolve(pin.place) {
                    case .bundled: return 0
                    case .verifiedBusiness: return 1
                    case .savedSourceImage: return 2
                    case .lookAroundEligible: return pin.publicSourceURL != nil ? 2 : 3
                    case .categoryIcon: return pin.publicSourceURL != nil ? 2 : 4
                    }
                }()
                return (hasLoaded, sourceRank, pin.origin == .saved ? 0 : 1, pin.id)
            }
            let sorted = pins.sorted { refRank($0) < refRank($1) }
            return (sorted.first?.id, sorted.count > 1 ? sorted[1].id : nil)
        }

        for trial in 0..<200 {
            let count = Int(nextRand() % 20) + 1
            var pins: [LiveMapPlace] = []
            var loaded = Set<String>()
            for j in 0..<count {
                let kind = Int(nextRand() % 4)
                var place = Place(
                    id: UUID(uuidString: String(format: "00000000-0000-4000-8392-%06d%06d", trial, j))!,
                    name: "Fuzz \(trial)-\(j)", address: "Taipei", latitude: 25.04, longitude: 121.54,
                    googlePlaceId: nil, category: .food, status: .wantToGo,
                    rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
                    coordinateSystem: .wgs84,
                    sourceImageUrl: kind == 2 ? "https://images.unsplash.com/src-\(trial)-\(j).jpg" : nil,
                    extractedDishes: nil, priceRange: nil, recommender: nil,
                    googleRating: nil, googlePriceLevel: nil, openingHours: nil,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
                if kind == 1 {
                    place.businessPhotoUrls = ["https://images.unsplash.com/biz-\(trial)-\(j).jpg"]
                }
                let pin = LiveMapPlace.saved(place)!
                if nextRand() % 3 == 0 {
                    loaded.insert(pin.id)
                }
                pins.append(pin)
            }
            let group = LiveExplorePinGroup(pins: pins, center: pins[0].coordinate)
            let fast = LiveInteractiveMapSurface.clusterPhotoSelection(for: group) { loaded.contains($0.id) ? visualMarker : nil }
            let expected = referenceSelection(pins, loaded: loaded)
            XCTAssertEqual(fast.primary?.id, expected.0, "Seed trial \(trial) primary mismatch")
            XCTAssertEqual(fast.secondary?.id, expected.1, "Seed trial \(trial) secondary mismatch")

            let revGroup = LiveExplorePinGroup(pins: Array(pins.reversed()), center: pins[0].coordinate)
            let fastRev = LiveInteractiveMapSurface.clusterPhotoSelection(for: revGroup) { loaded.contains($0.id) ? visualMarker : nil }
            XCTAssertEqual(fastRev.primary?.id, fast.primary?.id, "Seed trial \(trial) permutation mismatch (primary)")
            XCTAssertEqual(fastRev.secondary?.id, fast.secondary?.id, "Seed trial \(trial) permutation mismatch (secondary)")
        }

        // 4. Stress benchmark (500 pins across 25 dense clusters × 4 frames): O(k) fast-path vs old O(k log k) x3.
        var denseGroups: [LiveExplorePinGroup] = []
        var denseLoaded = Set<String>()
        for c in 0..<25 {
            var clusterPins: [LiveMapPlace] = []
            for m in 0..<20 {
                let pin = makePin(lat: 25.03 + Double(c) * 0.002, lon: 121.52 + Double(m) * 0.0001, hasPhoto: true)
                if m < 3 { denseLoaded.insert(pin.id) }
                clusterPins.append(pin)
            }
            denseGroups.append(LiveExplorePinGroup(pins: clusterPins, center: clusterPins[0].coordinate))
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<4 {
            for g in denseGroups {
                _ = referenceSelection(g.pins, loaded: denseLoaded)
                _ = referenceSelection(g.pins, loaded: denseLoaded)
                _ = referenceSelection(g.pins, loaded: denseLoaded)
            }
        }
        let baselineMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        let t1 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<4 {
            for g in denseGroups {
                _ = LiveInteractiveMapSurface.clusterPhotoSelection(for: g) { denseLoaded.contains($0.id) ? visualMarker : nil }
            }
        }
        let optimizedMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000.0
        print(String(format: "OVERLORD_BENCHMARK_500PINS baseline_ms=%.2f optimized_ms=%.2f speedup=%.1fx", baselineMs, optimizedMs, baselineMs / max(optimizedMs, 0.001)))
        XCTAssertLessThan(optimizedMs * 10.0, baselineMs, "Single-pass O(k) cluster selection must beat 3x O(k log k) baseline by >10x")
    }

    func testOverlordLiveMKMapViewInPlacePhotoStackUpgradeAndMutedConfig() async throws {
#if targetEnvironment(simulator)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        let img1 = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let img2 = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let p1 = try XCTUnwrap(LiveMapPlace.saved(Place(
            id: UUID(uuidString: "00000000-0000-4000-8395-000000000001")!,
            name: "Live Pin 1", address: "台北市大安區", latitude: 25.0330, longitude: 121.5295,
            googlePlaceId: nil, category: .food, status: .wantToGo,
            rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
            coordinateSystem: .wgs84, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )))
        let p2 = try XCTUnwrap(LiveMapPlace.saved(Place(
            id: UUID(uuidString: "00000000-0000-4000-8395-000000000002")!,
            name: "Live Pin 2", address: "台北市大安區", latitude: 25.0334, longitude: 121.5298,
            googlePlaceId: nil, category: .food, status: .wantToGo,
            rating: nil, note: nil, sourceUrl: nil, sourcePlatform: .other,
            coordinateSystem: .wgs84, sourceImageUrl: nil,
            extractedDishes: nil, priceRange: nil, recommender: nil,
            googleRating: nil, googlePriceLevel: nil, openingHours: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )))
        let group = LiveExplorePinGroup(pins: [p1, p2], center: p1.coordinate)
        let region = MKCoordinateRegion(
            center: p1.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )

        final class LiveUpgradeDriver: ObservableObject {
            @Published var primaryVisual: LiveMapPinImageStore.LoadedPinVisual? = nil
            @Published var secondaryVisual: LiveMapPinImageStore.LoadedPinVisual? = nil
        }
        struct LiveUpgradeHost: View {
            let group: LiveExplorePinGroup
            let p1: LiveMapPlace
            let p2: LiveMapPlace
            let region: MKCoordinateRegion
            @ObservedObject var driver: LiveUpgradeDriver
            var body: some View {
                let desc = LiveLoupeGroupDescriptor(
                    id: "group:\(group.id)",
                    group: group,
                    coordinate: group.center,
                    symbolName: "bookmark.fill",
                    count: group.pins.count,
                    prominent: true,
                    hasRecentTopic: false,
                    primaryVisual: driver.primaryVisual,
                    primaryVisualPinID: driver.primaryVisual != nil ? p1.id : nil,
                    secondaryVisual: driver.secondaryVisual,
                    secondaryVisualPinID: driver.secondaryVisual != nil ? p2.id : nil,
                    accessibilityID: "live.map.pin.group.\(group.id)",
                    accessibilityLabel: "2 saved places",
                    accessibilityValue: "",
                    accessibilityHint: "Zooms in"
                )
                LiveLoupeMapRepresentable(
                    position: .constant(.region(region)),
                    singlePins: [],
                    groupedPins: [desc],
                    heatZonePills: [],
                    heatZoneCircles: [],
                    routes: [],
                    activePinID: nil,
                    isInteractive: true,
                    reduceMotion: true,
                    featureDeselectSerial: 0,
                    onSelectPin: { _ in },
                    onSelectGroup: { _ in },
                    onSelectHeatZone: { _ in },
                    onSelectFeatureAnnotation: { _ in },
                    onDeselectFeatureAnnotation: {},
                    onCameraSettled: { _, _ in }
                )
            }
        }

        let driver = LiveUpgradeDriver()
        let host = UIHostingController(rootView: LiveUpgradeHost(group: group, p1: p1, p2: p2, region: region, driver: driver))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 450_000_000)

        func findMapView(in view: UIView) -> MKMapView? {
            if let mv = view as? MKMapView { return mv }
            for sub in view.subviews {
                if let found = findMapView(in: sub) { return found }
            }
            return nil
        }

        let mapView = try XCTUnwrap(findMapView(in: host.view), "Live MKMapView must mount inside UIHostingController")
        let stdConfig = try XCTUnwrap(mapView.preferredConfiguration as? MKStandardMapConfiguration)
        XCTAssertEqual(stdConfig.emphasisStyle, .muted, "Live MKMapView must enforce editorial .muted basemap")

        let initialGroupAnn = try XCTUnwrap(mapView.annotations.compactMap { $0 as? LiveLoupeGroupAnnotation }.first)
        XCTAssertNil(initialGroupAnn.descriptor.primaryVisual)
        let initialView = try XCTUnwrap(mapView.view(for: initialGroupAnn))
        XCTAssertEqual(initialView.bounds.height, 44, accuracy: 0.5, "Fallback monochrome pill must preserve >= 44pt hit target")

        // Inject decoded photos -> must upgrade in-place with ZERO annotation tear-down.
        driver.primaryVisual = .init(image: img1, isPostPreview: false, version: 1)
        driver.secondaryVisual = .init(image: img2, isPostPreview: false, version: 2)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 250_000_000)

        let upgradedGroupAnn = try XCTUnwrap(mapView.annotations.compactMap { $0 as? LiveLoupeGroupAnnotation }.first)
        XCTAssertTrue(upgradedGroupAnn === initialGroupAnn, "Photo upgrade must mutate annotation in-place with zero tear-down")
        XCTAssertNotNil(upgradedGroupAnn.descriptor.primaryVisual)
        let upgradedView = try XCTUnwrap(mapView.view(for: upgradedGroupAnn))
        XCTAssertEqual(upgradedView.bounds.width, 64, accuracy: 0.5, "Upgraded photo-stack cluster view must expand cleanly to 58+6pt hit frame")
        XCTAssertEqual(upgradedView.bounds.height, 64, accuracy: 0.5, "Upgraded photo-stack cluster view must expand cleanly to 58+6pt hit frame")
#else
        throw XCTSkip("Live MKMapView verification runs in simulator host")
#endif
    }
}

@MainActor
private final class NotFoundPlaceInformationReader: LivePlaceInformationReading {
    func appleItem(identifier: String) async throws -> MKMapItem? { nil }
    func search(name: String, address: String, coordinate: CLLocationCoordinate2D) async throws -> [MKMapItem] { [] }
    func cancel() {}
}

@MainActor
private final class GuideComponentDirections: LiveWalkingDirections {
    func route() async throws -> MKRoute { MKRoute() }
    func cancel() {}
}

@MainActor
private struct DiscoveryComponentBackend: LivePublicDiscoveryBackend {
    let page: LivePublicDiscoveryPage
    func fetchPublicDiscovery(viewport: LivePublicDiscoveryViewport, cursor: String?) async throws -> LivePublicDiscoveryPage { page }
}

@MainActor
private struct PublicGuideComponentBackend: LiveOutingBackend {
    let isConfigured = true
    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow] {
        [SaveCollaborativeListServerRow(id: "11111111-1111-4111-8111-111111111111", title: "週六午後・兩個人的半天約會",
            owner_id: "fixture-owner", viewer_role: "editor", items: []),
         SaveCollaborativeListServerRow(id: "22222222-2222-4222-8222-222222222222", title: "朋友的觀察清單",
            owner_id: "fixture-other-owner", viewer_role: "viewer", items: [])]
    }
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow] { throw unexpected() }
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage { throw unexpected() }
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws { throw unexpected() }
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow { throw unexpected() }
    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL) { throw unexpected() }
    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws { throw unexpected() }
    private func unexpected() -> Error {
        XCTFail("Read-only chooser rendering must not access feeds, members or mutations")
        return CocoaError(.userCancelled)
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
#endif
