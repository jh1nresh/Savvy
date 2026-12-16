import CoreLocation
import SwiftUI
import UIKit
import UserNotifications
import XCTest
@testable import SAVE

final class SaveCollaborativeListTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // Deterministic physical-territory fixture; no locale or live geocoder.
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: "TW")
    }

    override func tearDown() {
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: nil)
        super.tearDown()
    }

    @MainActor
    func testSharedListLinkRoundTripsViewerRole() throws {
        var list = SaveCollaborativeList(title: "Tokyo cafes", note: "For Saturday")
        list.add(.from(place: place(name: "Onibus Coffee", category: .cafe)))

        let url = try XCTUnwrap(list.shareURL(role: .viewer))
        let payload = try XCTUnwrap(SaveSharedListPayload.from(url: url))

        XCTAssertEqual(payload.role, .viewer)
        XCTAssertEqual(payload.list.viewerRole, .viewer)
        XCTAssertEqual(payload.list.title, "Tokyo cafes")
        XCTAssertEqual(payload.list.items.first?.title, "Onibus Coffee")
    }

    @MainActor
    func testListAcceptsSavedPlaceAndUnsavedMapCandidateSnapshots() {
        var list = SaveCollaborativeList(title: "OC weekend")
        let saved = place(name: "Maru Coffee", category: .cafe)
        let candidate = SaveMapCandidate(
            title: "Bright Coffee Bar",
            subtitle: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            category: .cafe,
            rating: 4.6,
            reviewCount: 120,
            sourceURL: "https://maps.apple.com/?q=Bright%20Coffee",
            photoURL: "https://example.com/bright.jpg",
            businessPhotoURLs: ["https://example.com/bright-2.jpg"],
            evidence: ["Apple Maps result"]
        )

        list.add(.from(place: saved))
        list.add(.from(candidate: candidate))

        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(list.items.map(\.source), [.savedPlace, .mapCandidate])
        XCTAssertEqual(list.items.last?.photoURLs, ["https://example.com/bright.jpg", "https://example.com/bright-2.jpg"])
    }

    @MainActor
    func testViewerJoinedListCannotAddItems() {
        var list = SaveCollaborativeList(title: "Viewer list", viewerRole: .viewer)
        list.add(.from(place: place(name: "Viewer Coffee", category: .cafe)))

        XCTAssertTrue(list.items.isEmpty)
        XCTAssertFalse(list.canEdit)
    }

    @MainActor
    func testEditorJoinedListCanAddItems() {
        var list = SaveCollaborativeList(title: "Editor list", viewerRole: .editor)
        list.add(.from(place: place(name: "Editor Coffee", category: .cafe)))

        XCTAssertEqual(list.items.count, 1)
        XCTAssertTrue(list.canEdit)
    }

    @MainActor
    func testFriendCanSaveListItemIntoOwnSave() {
        let candidate = SaveMapCandidate(
            title: "List Ramen",
            subtitle: "Los Angeles, CA",
            latitude: 34.0522,
            longitude: -118.2437,
            category: .food,
            rating: 4.7,
            sourceURL: "https://maps.apple.com/?q=List%20Ramen",
            evidence: ["Apple Maps result"]
        )
        let item = SaveListItem.from(candidate: candidate, addedByDisplayName: "Ezven")
        let saved = item.asPlace()

        XCTAssertEqual(saved.name, "List Ramen")
        XCTAssertEqual(saved.category, .food)
        XCTAssertEqual(saved.googleRating, 4.7)
        XCTAssertEqual(saved.recommender, "Ezven")
        XCTAssertEqual(saved.sourceUrl, "https://maps.apple.com/?q=List%20Ramen")
        let recipient = item.asPlace(includeSenderMemory: false)
        XCTAssertNil(recipient.note)
        XCTAssertNil(recipient.googleRating)
        XCTAssertNil(recipient.rating)
    }

    @MainActor
    func testListItemKeepsNonWGS84Coordinates() {
        var amap = place(name: "Onibus Coffee", category: .cafe)
        amap.latitude = 35.644
        amap.longitude = 139.699
        amap.coordinateSystem = .gcj02
        amap.locationProvider = .amap
        amap.providerPlaceId = "amap-onibus"
        amap.providerMapUrl = "https://uri.amap.com/marker?position=139.699,35.644"
        let item = SaveListItem.from(place: amap)
        XCTAssertEqual(item.coordinateSystem, .gcj02)
        XCTAssertEqual(item.locationProvider, .amap)
        XCTAssertEqual(item.providerMapUrl, "https://uri.amap.com/marker?position=139.699,35.644")
        let stamp = item.asPlace(includeSenderMemory: false)
        XCTAssertEqual(stamp.coordinateSystem, .gcj02)
        XCTAssertEqual(stamp.locationProvider, .amap)
        XCTAssertEqual(stamp.providerMapUrl, "https://uri.amap.com/marker?position=139.699,35.644")
        XCTAssertTrue(stamp.isMapKitMappable)
        XCTAssertFalse(stamp.hasWGS84Coordinate)
        let body = ClipListHandoff.placeBody(from: item)
        XCTAssertEqual(body["coordinate_system"] as? String, "GCJ-02")
        XCTAssertEqual(body["location_provider"] as? String, "amap")
        XCTAssertEqual(body["provider_map_url"] as? String, "https://uri.amap.com/marker?position=139.699,35.644")
    }

    @MainActor
    func testListItineraryKeepsUnsavedItemsSeparateFromPlaceIds() {
        var list = SaveCollaborativeList(title: "Mixed plan")
        let saved = place(name: "Saved Cafe", category: .cafe)
        let unsaved = SaveMapCandidate(
            title: "Unsaved Sushi",
            subtitle: "Costa Mesa, CA",
            latitude: 33.6638,
            longitude: -117.9047,
            category: .food
        )

        list.add(.from(place: saved))
        list.add(.from(candidate: unsaved))
        let response = list.itineraryResponse()

        XCTAssertEqual(response.componentType, .tripItinerary)
        XCTAssertEqual(response.placeIds, [saved.id.uuidString])
        XCTAssertEqual(response.itineraryDays.first?.stops.count, 2)
        XCTAssertTrue(response.itineraryDays.first?.stops.last?.note?.contains("Map result") == true)
    }

    @MainActor
    func testRemoteBusinessPhotoColumnIsNeverImported() {
        XCTAssertNil(PlaceBusinessPhotoPersistence.importedRemoteURLs([
            "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=legacy-ref",
            "https://example.com/own.jpg",
        ]))
        XCTAssertNil(PlaceBusinessPhotoPersistence.importedRemoteURLs(nil))
    }

    @MainActor
    func testHomeThumbnailMarksGooglePhotosWithGoogleMapsText() throws {
        let google = try XCTUnwrap(URL(
            string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=legacy-ref"
        ))
        let placesMedia = try XCTUnwrap(URL(
            string: "https://places.googleapis.com/v1/places/ChIJ123/photos/ABC/media"
        ))
        let own = try XCTUnwrap(URL(string: "https://example.com/own.jpg"))
        let friend = try XCTUnwrap(URL(string: "https://cdn.instagram.com/private-post.jpg"))

        // Was homeLines == ["Google", "Maps"] (stacked). Now one untranslated string.
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.text, "Google Maps")
        // Was homeMinPointSize == 10 / homePointSize(.large) == 10. Now 12–16sp.
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.minPointSize, 12)
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.maxPointSize, 16)
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.pointSize(for: .large), 12)
        let xxxl = GooglePlacesPhotoSourceMarkMetrics.pointSize(for: .xxxLarge)
        XCTAssertGreaterThanOrEqual(xxxl, 12)
        XCTAssertLessThanOrEqual(xxxl, 16)
        // Was homeGapAbove == 2. Now 6pt.
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.gapAbove, 6)
        // Was homeReservedHeight / homeMarkHeight >= 24. Single-line row stays 24.
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.rowHeight, 24)
        XCTAssertTrue(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(google))
        XCTAssertTrue(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(placesMedia))
        XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(own))
        XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(friend))
        XCTAssertFalse(GooglePlacesPhotoSourceMarkMetrics.isGooglePhotoURL(nil))
        XCTAssertEqual(
            GooglePlacesPhotoSourceMarkMetrics.voiceOverLabel(language: .english),
            "Photo: Google Maps"
        )
        XCTAssertEqual(
            GooglePlacesPhotoSourceMarkMetrics.voiceOverLabel(language: .traditionalChinese),
            "照片來源：Google Maps"
        )
        // Contrast uses each surface's actual token, not a generic stand-in.
        for surface in [
            GooglePlacesPhotoSourceMarkMetrics.SurfaceBackground.paper,
            .recentCanvas,
            .drawerCanvas,
            .postcardPaper,
            .atlasMaterial,
        ] {
            XCTAssertGreaterThanOrEqual(
                GooglePlacesPhotoSourceMarkMetrics.contrastRatio(on: surface, dark: false),
                4.5,
                "Light mark on \(surface) must be ≥ 4.5:1"
            )
            XCTAssertGreaterThanOrEqual(
                GooglePlacesPhotoSourceMarkMetrics.contrastRatio(on: surface, dark: true),
                4.5,
                "Dark mark on \(surface) must be ≥ 4.5:1"
            )
        }
        XCTAssertGreaterThanOrEqual(GooglePlacesPhotoSourceMarkMetrics.lightContrastRatio(), 4.5)
        XCTAssertGreaterThanOrEqual(GooglePlacesPhotoSourceMarkMetrics.darkContrastRatio(), 4.5)

        let mark = try source(at: "SAV-E/Views/Components/GooglePlacesPhotoSourceMark.swift")
        // Was case homeStacked / semibold / 10pt / 2pt gap.
        XCTAssertFalse(mark.contains("homeStacked"))
        XCTAssertFalse(mark.contains("homeLines"))
        XCTAssertFalse(mark.contains("homeMinPointSize"))
        XCTAssertFalse(mark.contains("homeGapAbove"))
        XCTAssertFalse(mark.contains("displaysStackedGooglePhoto"))
        XCTAssertTrue(mark.contains("case footer"))
        XCTAssertTrue(mark.contains("weight: .regular"))
        XCTAssertFalse(mark.contains("weight: .semibold"))
        XCTAssertTrue(mark.contains("minPointSize: CGFloat = 12"))
        XCTAssertTrue(mark.contains("maxPointSize: CGFloat = 16"))
        XCTAssertTrue(mark.contains("gapAbove: CGFloat = 6"))
        XCTAssertTrue(mark.contains("lineLimit(1)"))
        XCTAssertTrue(mark.contains("minimumScaleFactor(1.0)"))
        XCTAssertFalse(mark.contains("minimumScaleFactor(0."))
        XCTAssertTrue(mark.contains("Color(hex: \"1F1F1F\")"))
        XCTAssertTrue(mark.contains("Color.white"))
        XCTAssertFalse(mark.contains("5E5E5E"))
        XCTAssertFalse(mark.contains("accessibilityHidden(true)"))
        XCTAssertFalse(mark.contains(".font(.system(size: 6, weight: .semibold))"))
        XCTAssertFalse(mark.contains("ForEach("))
    }

    @MainActor
    func testGooglePhotoSourceMarkLayoutRulesAndFallback() throws {
        let google = try XCTUnwrap(URL(
            string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=legacy-ref"
        ))
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.text, "Google Maps")
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.minPointSize, 12)
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.maxPointSize, 16)
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.pointSize(for: .large), 12)
        XCTAssertLessThanOrEqual(GooglePlacesPhotoSourceMarkMetrics.pointSize(for: .xxxLarge), 16)

        // Live single-line width. DESIGN 65–76pt is an estimate, not a constant.
        let singleLineWidth = GooglePlacesPhotoSourceMarkMetrics.markWidth(for: .large)
        XCTAssertGreaterThan(singleLineWidth, 0)
        XCTAssertGreaterThan(
            singleLineWidth,
            40,
            "Replaces stackedWidth <= 40 / canShow(40) == true. Single-line 12sp does not fit a thumb."
        )
        // Was canShow(40) / displaysGooglePhoto(40) == true (stacked). Now false.
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: 40, dynamicType: .large)
        )
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(google, availableWidth: 40, dynamicType: .large)
        )
        let tooNarrow = max(singleLineWidth - 1, 1)
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: tooNarrow, dynamicType: .large),
            "Was stackedWidth-1. A single-line mark that cannot fit must drop the Google photo."
        )
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(google, availableWidth: tooNarrow, dynamicType: .large)
        )
        XCTAssertTrue(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: singleLineWidth, dynamicType: .large)
        )
        XCTAssertTrue(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(
                google,
                availableWidth: singleLineWidth,
                dynamicType: .large
            )
        )
        // Was canShowStacked(44/52/56/70) == true. Thumb widths fall back when
        // the live single-line width does not fit. 65–76pt is DESIGN estimate.
        for thumbWidth: CGFloat in [44, 52, 56] {
            XCTAssertGreaterThan(
                singleLineWidth,
                thumbWidth,
                "Live 12sp 'Google Maps' must be wider than the \(Int(thumbWidth))pt thumb"
            )
            XCTAssertFalse(
                GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: thumbWidth, dynamicType: .large),
                "Thumb \(Int(thumbWidth))pt cannot fit the single-line mark"
            )
            XCTAssertFalse(
                GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(
                    google,
                    availableWidth: thumbWidth,
                    dynamicType: .large
                )
            )
        }
        if singleLineWidth > 70 {
            XCTAssertFalse(
                GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: 70, dynamicType: .large),
                "70pt Trip thumb cannot fit the live single-line mark"
            )
        }
        // Was canShowStacked(20) == false / displaysStacked(20) == false.
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: 20, dynamicType: .large)
        )
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(google, availableWidth: 20, dynamicType: .large)
        )
        XCTAssertNil(GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(google))
        XCTAssertNotNil(GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(
            URL(string: "https://example.com/own.jpg")
        ))

        let drawer = try source(at: "SAV-E/Views/Drawer/Components/SaveSearchResultsComponent.swift")
        XCTAssertTrue(drawer.contains("GooglePlacesPhotoSourceMark(style: .footer)"))
        XCTAssertTrue(drawer.contains("displaysGooglePhoto("))
        XCTAssertTrue(drawer.contains("availableWidth: rowWidth"))
        XCTAssertFalse(drawer.contains("availableWidth: 52"))
        XCTAssertFalse(drawer.contains("homeStacked"))

        let supabasePersist = try source(at: "SAV-E/Services/SupabaseService.swift")
        XCTAssertTrue(supabasePersist.contains("private struct TripStopPersistRow: Codable"))
        XCTAssertFalse(
            supabasePersist.contains("private struct TripStopRow:"),
            "Persist DTO must not reuse the TripStopRow view name"
        )

        let liveDetail = try source(at: "Prototypes/DatePlanDemo/Main/LivePlaceDetail.swift")
        XCTAssertTrue(liveDetail.contains("GooglePlacesPhotoSourceMark(style: .footer)"))
        XCTAssertTrue(liveDetail.contains("canShowGooglePhoto("))

        let carousel = try source(at: "SAV-E/Views/Detail/PlaceDetailComponents.swift")
        XCTAssertTrue(
            carousel.contains("GooglePlacesPhotoAttributionBar"),
            "Detail (off the map) still marks Google photos"
        )
        XCTAssertTrue(carousel.contains("place.photo.attribution.row"))
    }

    @MainActor
    func testProductionSurfacesWalkSingleLineGooglePhotoGate() throws {
        let google = try XCTUnwrap(URL(
            string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=home-footer"
        ))
        let own = try XCTUnwrap(URL(string: "https://example.com/own-view-test.jpg"))
        seedThumbFixture(google)
        seedThumbFixture(own)

        // Was displaysStacked(44/52) == true. Production views must not pass thumb width.
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(google, availableWidth: 44, dynamicType: .large)
        )
        XCTAssertFalse(
            GooglePlacesPhotoSourceMarkMetrics.displaysGooglePhoto(google, availableWidth: 52, dynamicType: .large)
        )

        let drawer = hostedTexts(
            of: SaveSearchResultsComponent(response: drawerResponse(photoURL: google, title: "Harbor Oven"))
                .frame(width: 320)
        )
        XCTAssertTrue(
            drawer.contains(where: { $0.contains("Photo: Google Maps") }),
            "Drawer production row must call displaysGooglePhoto with row width. saw=\(drawer)"
        )

        XCTAssertNil(GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(google))
        XCTAssertEqual(GooglePlacesPhotoSourceMarkMetrics.mapSafePhotoURL(own), own)
        XCTAssertTrue(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: 104, dynamicType: .large)
        )
        XCTAssertTrue(
            GooglePlacesPhotoSourceMarkMetrics.canShowGooglePhoto(in: 104, dynamicType: .xxxLarge),
            "16sp clamp still fits the 104pt container at .xxxLarge"
        )

        // The carousel correctly rejects Google photos without author metadata.
        // Exercise both the protected fallback and a real attributed session photo.
        GooglePlacePhotoSessionStore.resetForTests()
        defer { GooglePlacePhotoSessionStore.resetForTests() }
        XCTAssertTrue(PlacePhotoPage.pages(
            imageURLs: [google.absoluteString], googlePlaceId: "ChIJ-test", googleMapsURI: nil
        ).isEmpty)
        GooglePlacePhotoSessionStore.remember([
            GooglePlacePhotoRecord(
                url: google,
                authors: [GooglePlacePhotoAuthor(displayName: "Fixture photographer", uri: nil)],
                googleMapsURI: URL(string: "https://maps.google.com/?cid=1")
            )
        ])
        let detailCarousel = hostedTexts(
            of: PlaceBusinessPhotoCarousel(
                imageURLs: [google.absoluteString],
                googlePlaceId: "ChIJ-test"
            )
            .frame(width: 320, height: 220)
        )
        XCTAssertTrue(
            detailCarousel.contains(where: {
                $0.contains("place.photo.attribution.row") || $0.contains("Google Maps")
            }),
            "Off-map detail carousel still marks a Google photo (G1/G2/G4/G8). saw=\(detailCarousel)"
        )
        XCTAssertTrue(
            detailCarousel.contains(where: { $0.contains("Photo by Fixture photographer") }),
            "Off-map detail carousel still marks a Google photo with the G1 author. saw=\(detailCarousel)"
        )
        XCTAssertTrue(
            detailCarousel.contains(where: { $0.contains("Business photo") }),
            "Attributed Google session photo must render, not the empty coral fallback. saw=\(detailCarousel)"
        )
        XCTAssertFalse(
            detailCarousel.contains(where: { $0.contains("No business photo available") }),
            "Seeded author metadata must keep the Google photo. saw=\(detailCarousel)"
        )
    }

    @MainActor
    func testPersistableStringDropsPhotoNamesAndPlacesMediaURLs() throws {
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "places/ChIJ123/photos/ABC"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://places.googleapis.com/v1/places/ChIJ123/photos/ABC/media"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/places/ANXAkqG-places-path"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/place-photos/AF1Qip-place-photos"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/p/AF1Qip-generic"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/gps-cs-s/photo-token"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh5.googleusercontent.com/gps-proxy/proxy-token"
        ))
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/%70/AF1Qip-encoded"
        ))
        XCTAssertEqual(
            GooglePlacesPhotoURL.persistableString("https://lh3.googleusercontent.com/a/ACg8oc-avatar"),
            "https://lh3.googleusercontent.com/a/ACg8oc-avatar"
        )
        XCTAssertEqual(
            GooglePlacesPhotoURL.persistableString("https://lh3.googleusercontent.com/a-/AOh14Gh-avatar"),
            "https://lh3.googleusercontent.com/a-/AOh14Gh-avatar"
        )
        XCTAssertEqual(
            GooglePlacesPhotoURL.persistableString("https://example.com/own.jpg"),
            "https://example.com/own.jpg"
        )
        XCTAssertTrue(
            GooglePlacesPhotoURL.isGooglePlacesPhotoURL(
                URL(string: "https://lh3.googleusercontent.com/p/AF1Qip-generic")!
            )
        )
        XCTAssertFalse(
            GooglePlacesPhotoURL.isGooglePlacesPhotoURL(
                URL(string: "https://lh3.googleusercontent.com/a-/AOh14Gh-avatar")!
            )
        )
        XCTAssertTrue(
            GooglePlacesPhotoURL.isGooglePlacesPhotoURL(
                URL(string: "https://lh3.googleusercontent.com/%70/AF1Qip-encoded")!
            )
        )

        let supabase = try source(at: "SAV-E/Services/SupabaseService.swift")
        XCTAssertTrue(
            supabase.contains("GooglePlacesPhotoURL.persistableString(place.sourceImageUrl)"),
            "create row payload and PATCH assignChangedOptional share persistableString"
        )
        XCTAssertTrue(
            supabase.contains("GooglePlacesPhotoURL.persistableString(previous?.sourceImageUrl)"),
            "PATCH compares the persistable previous source_image_url"
        )
        XCTAssertTrue(
            supabase.contains("GooglePlacesPhotoURL.persistableString(finalPlace.sourceImageUrl)"),
            "workflow create also uses persistableString"
        )
    }

    @MainActor
    func testGooglePhotoKeyIsAddedOnlyForTheTransientRequest() throws {
        let service = GooglePlacesService(
            apiKey: "TEST_ONLY_NON_SECRET_VALUE",
            bundleIdentifier: "com.wanderly.app"
        )
        let persistedURL = try XCTUnwrap(service.photoURL(reference: "photo/reference+value", maxWidth: 900))
        let persistedItems = try XCTUnwrap(URLComponents(url: persistedURL, resolvingAgainstBaseURL: false)?.queryItems)

        XCTAssertNil(persistedItems.first(where: { $0.name == "key" }))
        XCTAssertEqual(persistedItems.first(where: { $0.name == "photo_reference" })?.value, "photo/reference+value")
        XCTAssertTrue(persistedURL.absoluteString.contains("%2B"))
        XCTAssertFalse(persistedURL.absoluteString.contains("photo_reference=photo/reference+value"))

        let requestURL = try XCTUnwrap(service.authorizedPhotoURL(for: persistedURL))
        let requestItems = try XCTUnwrap(URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(requestItems.first(where: { $0.name == "key" })?.value, "TEST_ONLY_NON_SECRET_VALUE")
        XCTAssertEqual(GooglePlacesPhotoURL.persistableURL(requestURL), persistedURL)

        let request = try XCTUnwrap(service.authorizedPhotoRequest(for: persistedURL))
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), "com.wanderly.app")
    }

    @MainActor
    func testPhotoCredentialsOnlyReachExactHTTPSPhotoAPIEndpoints() throws {
        let key = "TEST_ONLY_NON_SECRET_VALUE"
        let service = GooglePlacesService(apiKey: key, bundleIdentifier: "test.bundle")
        let rejected = [
            "https://attackergoogleusercontent.com/p/photo.jpg",
            "https://googleusercontent.com.attacker.example/p/photo.jpg",
            "https://lh3.googleusercontent.com/p/photo.jpg",
            "https://maps.googleapis.com/maps/api/place/photo-extra?photo_reference=x",
            "http://maps.googleapis.com/maps/api/place/photo?photo_reference=x",
            "https://maps.googleapis.com:444/maps/api/place/photo?photo_reference=x",
            "https://user@maps.googleapis.com/maps/api/place/photo?photo_reference=x",
            "https://places.googleapis.com/v1/other/media",
            "https://sub.maps.googleapis.com/maps/api/place/photo?photo_reference=x"
        ]
        for value in rejected {
            let url = try XCTUnwrap(URL(string: value))
            let request = try XCTUnwrap(service.authorizedPhotoRequest(for: url))
            XCTAssertFalse(request.url?.absoluteString.contains(key) ?? true, value)
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), value)
            let authorized = try XCTUnwrap(GooglePlacesPhotoURL.authorizedURL(url, apiKey: key))
            XCTAssertFalse(authorized.absoluteString.contains(key), value)
        }
        for value in [
            "https://maps.googleapis.com/maps/api/place/photo?photo_reference=x",
            "https://places.googleapis.com/v1/places/a/photos/b/media"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            let request = try XCTUnwrap(service.authorizedPhotoRequest(for: url))
            XCTAssertTrue(request.url?.absoluteString.contains(key) ?? false, value)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), "test.bundle", value)
        }
        let cdn = try XCTUnwrap(URL(string: "https://lh3.googleusercontent.com/p/photo.jpg?key=old-key"))
        let cdnRequest = try XCTUnwrap(service.authorizedPhotoRequest(for: cdn))
        XCTAssertFalse(cdnRequest.url?.absoluteString.contains("key=") ?? true)
        let lookalike = "https://attackergoogleusercontent.com/p/photo.jpg?signature=a%2Fb"
        let url = try XCTUnwrap(URL(string: lookalike))
        XCTAssertFalse(GooglePlacesPhotoURL.isGooglePlacesPhotoURL(url))
        XCTAssertEqual(GooglePlacesPhotoURL.persistableString(lookalike), lookalike)
    }

    @MainActor
    func testBusinessPhotoEnrichmentFallsBackWhenSavedGooglePlaceIDIsStale() async throws {
        var saved = place(name: "amamotobros", category: .food)
        saved.address = "No. 377, Section 4, Ren'ai Road, Taipei"
        saved.latitude = 25.0386
        saved.longitude = 121.5557
        saved.googlePlaceId = "stale-place-id"
        let service = StaleGooglePlaceIDService()

        let result = await PlaceBusinessEnricher.enrich(saved, service: service)
        let enriched = try XCTUnwrap(result)

        XCTAssertEqual(service.requestedDetailIDs, ["stale-place-id", "fresh-place-id"])
        XCTAssertEqual(enriched.businessPhotoURLStrings, ["https://example.com/amamotobros.jpg"])
        XCTAssertEqual(enriched.googlePlaceId, "fresh-place-id")
        XCTAssertEqual(enriched.googleRating, 4.8)
    }

    @MainActor
    func testStaleGooglePlaceIDReplacesWrongCoverPhoto() async throws {
        var saved = place(name: "amamotobros", category: .food)
        saved.address = "No. 377, Section 4, Ren'ai Road, Taipei"
        saved.latitude = 25.0386
        saved.longitude = 121.5557
        saved.googlePlaceId = "stale-place-id"
        saved.businessPhotoUrls = ["https://example.com/wrong-ceiling.jpg"]
        let service = StaleGooglePlaceIDService()

        let result = await PlaceBusinessEnricher.enrich(saved, service: service)
        let enriched = try XCTUnwrap(result)

        XCTAssertEqual(enriched.businessPhotoURLStrings.first, "https://example.com/amamotobros.jpg")
        XCTAssertEqual(enriched.googlePlaceId, "fresh-place-id")
        XCTAssertFalse(try XCTUnwrap(enriched.businessPhotoURLStrings.first).contains("wrong-ceiling"))
    }

    @MainActor
    func testBusinessPhotoLookupRejectsDistantSameNameBranch() async {
        var saved = place(name: "竣師父牛肉麵-大安店", category: .food)
        saved.latitude = 25.0410
        saved.longitude = 121.5434

        let enriched = await PlaceBusinessEnricher.enrich(
            saved,
            service: DistantSameNameGooglePlacesService()
        )

        XCTAssertNil(enriched)
    }

    @MainActor
    func testBusinessPhotosStayAheadOfSourceImageAndKeepTheirOrder() async throws {
        var saved = place(name: "Memory Cafe", category: .cafe)
        saved.sourceImageUrl = "https://example.com/social-post.jpg"
        saved.businessPhotoUrls = ["https://example.com/stable-cover.jpg"]

        let result = await PlaceBusinessEnricher.enrich(
            saved,
            service: ReorderedPhotoGooglePlacesService()
        )
        let enriched = try XCTUnwrap(result)

        // Zero-cost photos already exist -> do not fetch/append paid Google photos,
        // keep existing business cover ahead of sourceImageUrl, and stamp enrichedAt.
        XCTAssertEqual(enriched.businessPhotoURLStrings, [
            "https://example.com/stable-cover.jpg",
            "https://example.com/social-post.jpg",
        ])
        XCTAssertEqual(enriched.googleRating, 4.6)
        XCTAssertNotNil(enriched.enrichedAt)

        // When no zero-cost photo exists (only a legacy Google photo), newly enriched
        // photos append behind the existing business photo without reordering it.
        var googleOnly = place(name: "Memory Cafe", category: .cafe)
        let legacyGoogle = "https://places.googleapis.com/v1/places/ChIJmem/photos/existing/media?maxWidthPx=900"
        googleOnly.businessPhotoUrls = [legacyGoogle]
        let googleOnlyResult = await PlaceBusinessEnricher.enrich(
            googleOnly,
            service: ReorderedPhotoGooglePlacesService(),
            mapsPlatformAllowed: true
        )
        let googleOnlyEnriched = try XCTUnwrap(googleOnlyResult)
        XCTAssertEqual(googleOnlyEnriched.businessPhotoURLStrings, [
            legacyGoogle,
            "https://example.com/new-first.jpg",
        ])
    }

    @MainActor
    func testExhaustedGalleryRefreshPutsRecoveredPhotoFirst() async throws {
        var saved = place(name: "Memory Cafe", category: .cafe)
        saved.businessPhotoUrls = (0..<5).map { "https://example.com/expired-\($0).jpg" }
        saved.googleRating = 4
        saved.priceRange = "$$"
        saved.openingHours = "9-5"
        XCTAssertFalse(PlaceBusinessEnricher.needsEnrichment(saved))
        let result = await PlaceBusinessEnricher.enrich(
            saved, service: ReorderedPhotoGooglePlacesService(), refreshPhotos: true
        )
        let refreshed = try XCTUnwrap(result)
        XCTAssertEqual(refreshed.businessPhotoURLStrings.first, "https://example.com/new-first.jpg")
    }

    @MainActor
    func testBusinessPhotoLookupRejectsNearbyWrongBusiness() async {
        var saved = place(name: "Memory Cafe", category: .cafe)
        saved.latitude = 25.0330
        saved.longitude = 121.5654

        let enriched = await PlaceBusinessEnricher.enrich(
            saved,
            service: NearbyWrongBusinessGooglePlacesService()
        )

        XCTAssertNil(enriched)
    }

    @MainActor
    func testVisibleHomePhotoBeyondFirstSixRefreshesOncePerSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = HomePhotoGooglePlacesService()
        let map = MapViewModel(
            googlePlacesService: service,
            saveLocalVaultService: SaveLocalVaultService(
                overrideVaultURL: directory.appendingPathComponent("save-memory-records.json")
            ),
            usesRemotePersistence: false
        )
        let missing = place(name: "Memory Cafe", category: .cafe)
        var existing = place(name: "Existing Photo", category: .cafe)
        existing.sourceImageUrl = "https://example.com/existing.jpg"
        map.places = (0..<6).map { place(name: "Earlier \($0)", category: .cafe) } + [missing, existing]

        await map.refreshHomePlacePhoto(id: missing.id)
        await map.refreshHomePlacePhoto(id: missing.id)

        XCTAssertEqual(
            map.places.first(where: { $0.id == missing.id })?.businessPhotoURLStrings,
            ["https://example.com/memory-cafe.jpg"]
        )
        XCTAssertEqual(
            map.places.first(where: { $0.id == existing.id })?.businessPhotoURLStrings,
            ["https://example.com/existing.jpg"]
        )
        XCTAssertEqual(service.searchCallCount, 1)
    }

    @MainActor
    func testListRetainsExplicitGoogleProvenanceWithoutPrefixInference() {
        var saved = place(name: "Known Google venue", category: .cafe)
        saved.googlePlaceId = "opaque-google-venue"
        let savedItem = SaveListItem.from(place: saved)
        XCTAssertEqual(savedItem.googlePlaceId, saved.googlePlaceId)
        XCTAssertEqual(savedItem.asPlace().googlePlaceId, saved.googlePlaceId)
        let candidate = SaveMapCandidate(id: "another-opaque-id", title: "Google result", subtitle: "Tokyo",
                                         latitude: 35.6, longitude: 139.7, sourcePlatform: .googleMaps)
        XCTAssertEqual(SaveListItem.from(candidate: candidate).googlePlaceId, candidate.id)
    }

    @MainActor
    func testSelectedPlaceEnrichmentKeepsCheckInMadeWhileInFlight() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = GatedPhotoGooglePlacesService()
        let map = MapViewModel(
            googlePlacesService: service,
            saveLocalVaultService: SaveLocalVaultService(
                overrideVaultURL: directory.appendingPathComponent("save-memory-records.json")
            ),
            usesRemotePersistence: false
        )
        let saved = place(name: "Memory Cafe", category: .cafe)
        map.places = [saved]
        map.selectPlace(saved)

        await service.waitUntilStarted()
        var visited = saved
        visited.status = .visited
        try await map.updatePlace(visited)
        XCTAssertEqual(map.places.first?.status, .visited)
        XCTAssertEqual(map.selectedPlace?.status, .visited)

        service.release()
        await service.waitUntilDetailsReturned()
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if map.places.first?.businessPhotoURLStrings.isEmpty == false { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(map.places.first?.status, .visited)
        XCTAssertEqual(map.selectedPlace?.status, .visited)
        XCTAssertEqual(
            map.places.first?.businessPhotoURLStrings,
            ["https://example.com/memory-cafe.jpg"]
        )
        XCTAssertEqual(
            map.selectedPlace?.businessPhotoURLStrings,
            ["https://example.com/memory-cafe.jpg"]
        )
        XCTAssertEqual(map.places.first?.googlePlaceId, "memory-cafe")
    }

    @MainActor
    func testNonGooglePhotoURLsPreserveEncodedPathAndQueryOnPersistence() {
        for url in [
            "https://cdn.example/photo.jpg?token=a%26b&sig=c%2Bd%3D",
            "https://cdn.example/folder%2Fphoto%20one.jpg?key=x%252Fy",
            "https://lh3.googleusercontent.com/a/avatar?token=a%26b",
        ] {
            XCTAssertEqual(GooglePlacesPhotoURL.persistableString(url), url)
            XCTAssertEqual(GooglePlacesPhotoURL.persistableStrings([url]), [url])
            XCTAssertEqual(GooglePlacesPhotoURL.persistableString("  \(url)\n"), url)
        }
        XCTAssertNil(GooglePlacesPhotoURL.persistableString(
            "https://lh3.googleusercontent.com/%2570/photo-token"
        ))
    }

    @MainActor
    func testPersistedMemoryAndSharedListsDropGooglePhotoURLs() throws {
        let legacyURL = "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=legacy-ref&key=TEST_ONLY_NON_SECRET_VALUE"
        let ownPhoto = "https://example.com/own-photo.jpg"
        let record = SaveMemoryRecord(
            state: .confirmedPlace,
            title: "Legacy Cafe",
            sourceImageUrl: legacyURL,
            businessPhotoUrls: [legacyURL, ownPhoto]
        )
        XCTAssertNil(record.sourceImageUrl)
        XCTAssertEqual(record.businessPhotoUrls, [ownPhoto])

        var legacyPlace = place(name: "Legacy Cafe", category: .cafe)
        legacyPlace.sourceImageUrl = legacyURL
        legacyPlace.businessPhotoUrls = [legacyURL]
        var list = SaveCollaborativeList(title: "Safe list")
        list.add(.from(place: legacyPlace))
        var ownPlace = place(name: "Own Cafe", category: .cafe)
        ownPlace.businessPhotoUrls = [ownPhoto]
        list.add(.from(place: ownPlace))

        let suiteName = "clip-private-photos-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SaveCollaborativeListStore(defaults: defaults)
        store.save([list])
        let restored = try XCTUnwrap(store.load().first)
        XCTAssertTrue(restored.items.first?.photoURLs.isEmpty == true)
        XCTAssertEqual(restored.items.last?.photoURLs, [ownPhoto])

        let shareURL = try XCTUnwrap(restored.shareURL())
        let payload = try XCTUnwrap(SaveSharedListPayload.from(url: shareURL))
        XCTAssertTrue(payload.list.items.first?.photoURLs.isEmpty == true)
        XCTAssertEqual(payload.list.items.last?.photoURLs, [ownPhoto])
    }

    @MainActor
    func testHTMLAttributionsExposeAuthorNameAndLink() {
        let authors = GooglePlacesHTMLAttribution.authors(from: [
            #"<a href="https://maps.google.com/maps/contrib/123">Jane Doe</a>"#,
            "Photo by the shop",
        ])
        XCTAssertEqual(authors.count, 2)
        XCTAssertEqual(authors[0].displayName, "Jane Doe")
        XCTAssertEqual(authors[0].uri?.absoluteString, "https://maps.google.com/maps/contrib/123")
        XCTAssertEqual(authors[1].displayName, "Photo by the shop")
        XCTAssertNil(authors[1].uri)
    }

    @MainActor
    func testAttributionLogoHeightStaysInsideGoogleSpec() {
        XCTAssertGreaterThanOrEqual(GoogleMapsAttributionMetrics.logoHeight, GoogleMapsAttributionMetrics.logoMinHeight)
        XCTAssertLessThanOrEqual(GoogleMapsAttributionMetrics.logoHeight, GoogleMapsAttributionMetrics.logoMaxHeight)
        XCTAssertEqual(GoogleMapsAttributionMetrics.clearSpaceLeading, 10)
        XCTAssertEqual(GoogleMapsAttributionMetrics.clearSpaceTrailing, 10)
        XCTAssertEqual(GoogleMapsAttributionMetrics.clearSpaceTop, 10)
        XCTAssertEqual(GoogleMapsAttributionMetrics.clearSpaceBottom, 5)
        XCTAssertEqual(GoogleMapsAttributionMetrics.minimumTapTarget, 44)
        XCTAssertGreaterThanOrEqual(GoogleMapsAttributionMetrics.gradientTopOpacity, 0.25)
        XCTAssertEqual(GoogleMapsAttributionMetrics.carouselHeight, 156)
        XCTAssertGreaterThanOrEqual(GoogleMapsAttributionMetrics.authorShadowOpacity, 0.5)
    }

    @MainActor
    func testAttributionWhiteTextMeetsContrastOnLightPhoto() {
        let ratio = GoogleMapsAttributionContrast.whiteTextRatio(
            photo: GoogleMapsAttributionMetrics.lightPhotoCream,
            overlayOpacity: GoogleMapsAttributionMetrics.gradientTopOpacity
        )
        XCTAssertGreaterThanOrEqual(
            ratio,
            4.5,
            "White attribution type over the cream fixture must stay at WCAG 4.5:1"
        )
    }

    func testCompactAttributionRowIsAHittableButton() throws {
        let sheet = try source(at: "SAV-E/Views/Detail/PlaceDetailComponents.swift")
        let uiTest = try source(at: "Tests/SAVEUITests/SAVEGooglePhotoAttributionTests.swift")
        let evidence = try source(at: "SAV-E/Testing/GooglePlacesPhotoAttributionEvidenceView.swift")

        guard let compactStart = sheet.range(of: "private var compactRow: some View"),
              let compactEnd = sheet.range(of: "private var expandedStack: some View") else {
            return XCTFail("Missing compactRow")
        }
        let compact = String(sheet[compactStart.lowerBound..<compactEnd.lowerBound])
        XCTAssertTrue(compact.contains("Button {"), "Compact row must be a SwiftUI Button so app.buttons can see it")
        XCTAssertTrue(compact.contains("compactVisualRow"), "Visual row must be the Button label so the tap hits content")
        XCTAssertTrue(compact.contains("place.photo.attribution.row"))
        XCTAssertFalse(compact.contains("foregroundStyle(.clear)"), "Clear overlay buttons swallow taps")
        XCTAssertFalse(compact.contains("accessibilityHidden"), "Hidden children swallow the Button identifier")
        XCTAssertFalse(compact.contains("place.photo.attribution.logo"), "Nested logo identifier splits the Button")
        XCTAssertFalse(compact.contains("accessibilityElement(children:"), "AX containers are not hittable in XCTest")
        XCTAssertFalse(compact.contains("UIViewRepresentable"), "UIKit hosts often land in otherElements, not buttons")
        XCTAssertFalse(compact.contains("allowsHitTesting(false)"), "The Button label must receive the tap")
        XCTAssertTrue(uiTest.contains("app.buttons[\"place.photo.attribution.row\"]"))
        XCTAssertTrue(evidence.contains("sceneIdentifier: \"evidence.googleCarousel\""))
        XCTAssertFalse(
            evidence.contains("accessibilityElement(children: .contain)"),
            "Contain-container identifiers are invisible to descendants(matching: .any)"
        )
        guard let bodyStart = evidence.range(of: "var body: some View"),
              let pickerStart = evidence.range(of: "private var scenePicker: some View") else {
            return XCTFail("Missing evidence body")
        }
        let body = String(evidence[bodyStart.lowerBound..<pickerStart.lowerBound])
        XCTAssertTrue(
            body.contains("Text(\"Evidence\")"),
            "Root identifier must live on a leaf, not the stack that wraps the carousel"
        )
        XCTAssertTrue(body.contains(".accessibilityIdentifier(\"evidence.googlePhoto.root\")"))
        XCTAssertFalse(
            body.contains(".navigationBarTitleDisplayMode(.inline)\n            .accessibilityIdentifier(\"evidence.googlePhoto.root\")"),
            "Parent root identifier overwrites Harbor Oven, the compact Button, and evidence.googleCarousel"
        )
        XCTAssertTrue(evidence.contains("GoogleMapsAttributionLogo()"))
        XCTAssertTrue(
            evidence.contains("LazyVGrid"),
            "Scene chips must wrap. A horizontal ScrollView leaves Logo close-up off-screen"
        )
        XCTAssertFalse(
            evidence.contains("ScrollView(.horizontal"),
            "Horizontal scene picker makes logoCloseup exist but not hittable"
        )
        guard let sceneBodyStart = evidence.range(of: "private var sceneBody: some View"),
              let carouselPageStart = evidence.range(of: "private var googleCarouselPage: some View") else {
            return XCTFail("Missing evidence sceneBody")
        }
        let sceneBody = String(evidence[sceneBodyStart.lowerBound..<carouselPageStart.lowerBound])
        guard let logoStart = sceneBody.range(of: "case .logoCloseup:"),
              let noAuthorStart = sceneBody.range(of: "case .noAuthor:") else {
            return XCTFail("Missing logoCloseup scene")
        }
        let logoScene = String(sceneBody[logoStart.lowerBound..<noAuthorStart.lowerBound])
        XCTAssertTrue(logoScene.contains("GoogleMapsAttributionLogo()"))
        XCTAssertTrue(
            logoScene.contains(".accessibilityIdentifier(\"evidence.logoCloseup\")")
        )
        XCTAssertFalse(
            logoScene.contains("}\n            .accessibilityIdentifier(\"evidence.logoCloseup\")"),
            "Parent evidence.logoCloseup overwrites place.photo.attribution.logo"
        )
        XCTAssertTrue(
            sheet.contains("enum GooglePlacesPhotoCardLayout"),
            "Carousel must size the photo before overlaying the logo row"
        )
        XCTAssertTrue(sheet.contains("GooglePlacesPhotoCardLayout.overlayCard"))
        XCTAssertTrue(evidence.contains("GooglePlacesPhotoCardLayout.overlayCard"))
        XCTAssertFalse(
            evidence.contains("url.host?.contains(\"contrib\")"),
            "Author URLs put contrib in the path. Host maps.google.com never matches."
        )
        XCTAssertTrue(evidence.contains("isAuthorDestination"))
        XCTAssertTrue(evidence.contains("Color(hex: \"3A2415\")"))
        XCTAssertTrue(evidence.contains("evidence.openedPage.author"))
        XCTAssertTrue(evidence.contains("evidence.openedPage.maps"))
        XCTAssertTrue(evidence.contains("evidence.mixedCard"))
        XCTAssertTrue(evidence.contains("evidence.mapPins"))
        XCTAssertTrue(evidence.contains("evidence.cityPage"))
        XCTAssertTrue(evidence.contains("evidence.reportEntry"))
        XCTAssertTrue(evidence.contains("case homeThumbs"))
        XCTAssertTrue(evidence.contains("private var homeThumbsScene: some View"))
        XCTAssertTrue(evidence.contains("makeHomeThumbsScene("))
        XCTAssertFalse(
            evidence.contains("case .homeThumbs:\n            homeThumbsScene("),
            "A default-argument function used as a View is a function value"
        )
        XCTAssertFalse(evidence.contains("SaveTileTownPeekCard("))
        XCTAssertTrue(evidence.contains("this is not a Home screenshot"))
        XCTAssertTrue(evidence.contains("evidence.homeThumbs"))
        XCTAssertTrue(evidence.contains("case atlasThumbs"))
        XCTAssertTrue(evidence.contains("case layoutXSmall"))
        XCTAssertTrue(evidence.contains("evidence.atlasThumbs"))
        XCTAssertTrue(evidence.contains("dynamicTypeSize(.xSmall)"))
        XCTAssertTrue(uiTest.contains("map.place.thumb.fallback"))
        XCTAssertTrue(uiTest.contains("map.place.thumb.own"))
        XCTAssertTrue(uiTest.contains("evidence.openedPage.author"))
        XCTAssertTrue(uiTest.contains("appearance)-mixed-card"))
        XCTAssertTrue(uiTest.contains("appearance)-map-pins"))
        XCTAssertTrue(uiTest.contains("appearance)-city-page"))
        XCTAssertTrue(uiTest.contains("appearance)-report-entry"))
        XCTAssertTrue(uiTest.contains("appearance)-home-thumbs"))
        XCTAssertTrue(uiTest.contains("appearance)-atlas-thumbs"))
        XCTAssertTrue(uiTest.contains("xsmall-all-surfaces"))
    }

    @MainActor
    func testDestinationPageInkMeetsContrastOnWhite() {
        let ratio = GoogleMapsAttributionContrast.ratio(
            foreground: (r: 0x3A / 255.0, g: 0x24 / 255.0, b: 0x15 / 255.0),
            background: (r: 1, g: 1, b: 1)
        )
        XCTAssertGreaterThanOrEqual(
            ratio,
            4.5,
            "Maps/author page title on white must stay WCAG 4.5:1 in Dark Mode"
        )
    }

    @MainActor
    func testGooglePhotosWithoutAuthorsAreDroppedForG1() {
        GooglePlacePhotoSessionStore.resetForTests()
        let googleURL = "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=no-author"
        let ownURL = "https://example.com/own.jpg"
        let pages = PlacePhotoPage.pages(
            imageURLs: [googleURL, ownURL],
            googlePlaceId: "ChIJ123",
            googleMapsURI: URL(string: "https://maps.google.com/?cid=1")
        )
        XCTAssertEqual(pages.count, 1)
        XCTAssertFalse(pages[0].isGooglePlacesPhoto)
        XCTAssertEqual(pages[0].url.absoluteString, ownURL)
    }

    @MainActor
    func testGooglePhotoRecordWithEmptyAuthorsIsDroppedForG1() {
        GooglePlacePhotoSessionStore.resetForTests()
        let googleURL = URL(string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=empty-authors")!
        GooglePlacePhotoSessionStore.remember([
            GooglePlacePhotoRecord(url: googleURL, authors: [], googleMapsURI: nil)
        ])
        XCTAssertNotNil(GooglePlacePhotoSessionStore.record(for: googleURL))
        XCTAssertTrue(GooglePlacePhotoSessionStore.record(for: googleURL)?.authors.isEmpty == true)

        let pages = PlacePhotoPage.pages(
            imageURLs: [googleURL.absoluteString],
            googlePlaceId: "ChIJEmpty",
            googleMapsURI: nil
        )
        XCTAssertTrue(pages.isEmpty, "A stored Google photo with no authors must not render")
    }

    @MainActor
    func testMainlandChinaUsersSkipGooglePhotoEnrichment() async {
        var saved = place(name: "Memory Cafe", category: .cafe)
        saved.latitude = 31.2304
        saved.longitude = 121.4737
        let service = HomePhotoGooglePlacesService()

        let result = await PlaceBusinessEnricher.enrich(
            saved,
            service: service,
            mapsPlatformAllowed: false
        )

        XCTAssertNil(result)
        XCTAssertEqual(service.searchCallCount, 0)
        XCTAssertEqual(service.detailCallCount, 0)
    }

    @MainActor
    func testGooglePhotoPagesKeepAuthorAttributionAndSkipUserPhotos() {
        GooglePlacePhotoSessionStore.resetForTests()
        let googleURL = URL(string: "https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=ref-1")!
        let userURL = "https://example.com/own.jpg"
        GooglePlacePhotoSessionStore.remember([
            GooglePlacePhotoRecord(
                url: googleURL,
                authors: [
                    GooglePlacePhotoAuthor(displayName: "Jane Doe", uri: URL(string: "https://maps.google.com/maps/contrib/123")),
                    GooglePlacePhotoAuthor(displayName: "Alex Chen", uri: URL(string: "https://maps.google.com/maps/contrib/987")),
                ],
                googleMapsURI: URL(string: "https://maps.google.com/?cid=1")
            )
        ])

        let pages = PlacePhotoPage.pages(
            imageURLs: [googleURL.absoluteString, userURL],
            googlePlaceId: "ChIJ123",
            googleMapsURI: nil
        )

        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(pages[0].isGooglePlacesPhoto)
        XCTAssertEqual(pages[0].authors.map(\.displayName), ["Jane Doe", "Alex Chen"])
        XCTAssertEqual(pages[0].mapsURI?.absoluteString, "https://maps.google.com/?cid=1")
        XCTAssertFalse(pages[1].isGooglePlacesPhoto)
        XCTAssertTrue(pages[1].authors.isEmpty)
        XCTAssertNil(pages[1].mapsURI)
    }

    @MainActor
    func testUnknownTerritoryBlocksCachedGooglePhotosAndProviderRequests() async throws {
        let google = try XCTUnwrap(URL(string: "https://maps.googleapis.com/maps/api/place/photo?photo_reference=territory"))
        let own = try XCTUnwrap(URL(string: "https://example.com/territory-own.jpg"))
        seedThumbFixture(google)
        seedThumbFixture(own)
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: nil)
        XCTAssertNil(CachedImageStore.shared.image(for: google))
        XCTAssertNotNil(CachedImageStore.shared.image(for: own))
        do {
            _ = try await CachedImageStore.shared.loadImage(for: google)
            XCTFail("Unknown territory must reject even cached Google photos")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
        let service = GooglePlacesService(apiKey: "SYNTHETIC_TERRITORY_TEST_KEY")
        do {
            _ = try await service.getPlaceDetails(placeId: "fixture")
            XCTFail("Unknown territory must not request details")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
        do {
            _ = try await service.searchPlace(query: "fixture", near: nil)
            XCTFail("Unknown territory must not request search")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
    }

    @MainActor
    func testMapsPlatformIsBlockedOnlyForMainlandChinaRegion() {
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed(regionCode: "CN"))
        XCTAssertTrue(GoogleMapsPlatformAvailability.isAllowed(regionCode: "TW"))
        XCTAssertTrue(GoogleMapsPlatformAvailability.isAllowed(regionCode: "US"))
        XCTAssertTrue(GoogleMapsPlatformAvailability.isAllowed(regionCode: "HK"))
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed(regionCode: nil))
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed(regionCode: ""))
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed(regionCode: "ZZ"))
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed(regionCode: "TW", observedAt: now.addingTimeInterval(-301), at: now))
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: nil)
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed())
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: "CN")
        XCTAssertFalse(GoogleMapsPlatformAvailability.isAllowed())
        GoogleMapsPlatformAvailability.updateTerritory(regionCode: "TW")
        XCTAssertTrue(GoogleMapsPlatformAvailability.isAllowed())
    }

    @MainActor
    func testSharedListPayloadDropsGooglePhotoURLsAndKeepsOwnedPhotos() throws {
        var owned = place(name: "Owned Cafe", category: .cafe)
        owned.businessPhotoUrls = ["https://example.com/own.jpg"]
        var google = place(name: "Google Cafe", category: .cafe)
        google.businessPhotoUrls = [
            "https://maps.googleapis.com/maps/api/place/photo?maxwidth=800&photo_reference=abc"
        ]
        var list = SaveCollaborativeList(title: "Mixed photos")
        list.add(.from(place: owned))
        list.add(.from(place: google))

        let payload = try XCTUnwrap(SaveSharedListPayload.from(url: try XCTUnwrap(list.shareURL())))
        XCTAssertEqual(payload.list.items.first?.photoURLs, ["https://example.com/own.jpg"])
        XCTAssertEqual(payload.list.items.last?.photoURLs, [])
    }

    // MARK: - Server short-code links (`?c=`)

    @MainActor
    func testShareCodeParsesServerListLinks() throws {
        let primaryHTTPS = try XCTUnwrap(URL(string: "https://savvy.jeezlabs.io/list?c=Ab3_x-9Q"))
        XCTAssertEqual(SaveSharedListPayload.shareCode(from: primaryHTTPS), "Ab3_x-9Q")
        XCTAssertTrue(SaveSharedListPayload.isListLink(primaryHTTPS))

        let https = try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/list?c=Ab3_x-9Q"))
        XCTAssertEqual(SaveSharedListPayload.shareCode(from: https), "Ab3_x-9Q")
        XCTAssertTrue(SaveSharedListPayload.isListLink(https))

        let referralProfile = SaveReferralProfile.preview(handle: "mina", code: "ref99")
        XCTAssertEqual(referralProfile.referralURL?.absoluteString, "https://savvy.jeezlabs.io/u/mina?ref=ref99")
        XCTAssertTrue(SaveReferralLink.isReferralLink(try XCTUnwrap(URL(string: "https://savvy.jeezlabs.io/u/mina?ref=ref99"))))
        XCTAssertTrue(SaveReferralLink.isReferralLink(try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/u/mina?ref=ref99"))))

        let currentScheme = try XCTUnwrap(URL(string: "savvy://list?c=abcdef"))
        XCTAssertEqual(SaveSharedListPayload.shareCode(from: currentScheme), "abcdef")

        let legacyScheme = try XCTUnwrap(URL(string: "wanderly://list?c=abcdef"))
        XCTAssertEqual(SaveSharedListPayload.shareCode(from: legacyScheme), "abcdef")
    }

    @MainActor
    func testShareCodeRejectsMalformedOrLegacyLinks() throws {
        // Legacy embedded-snapshot link has no code.
        let legacy = try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/list?d=eyJ9&r=viewer"))
        XCTAssertNil(SaveSharedListPayload.shareCode(from: legacy))

        // Too short, bad characters, wrong host/path.
        XCTAssertNil(SaveSharedListPayload.shareCode(from: try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/list?c=abc"))))
        XCTAssertNil(SaveSharedListPayload.shareCode(from: try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/list?c=abc%20def1"))))
        XCTAssertNil(SaveSharedListPayload.shareCode(from: try XCTUnwrap(URL(string: "https://evil.example.com/list?c=abcdef"))))
        XCTAssertNil(SaveSharedListPayload.shareCode(from: try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/trip?c=abcdef"))))
    }

    @MainActor
    func testEmbeddedAndShortCodeListLinksStayOnThePublicListRoute() throws {
        var list = SaveCollaborativeList(title: "Tokyo cafes", note: "Saturday")
        list.add(.from(place: place(name: "Onibus Coffee", category: .cafe)))
        let embedded = try XCTUnwrap(list.shareURL(role: .viewer))
        XCTAssertEqual(embedded.path, "/list")
        XCTAssertTrue(SaveSharedListPayload.isListLink(embedded))
        XCTAssertNotNil(SaveSharedListPayload.from(url: embedded))

        let short = try XCTUnwrap(URL(string: "https://sav-e-app.vercel.app/list?c=AbC123_x"))
        XCTAssertTrue(SaveSharedListPayload.isListLink(short))
        XCTAssertEqual(SaveSharedListPayload.shareCode(from: short), "AbC123_x")
        XCTAssertNil(SaveSharedListPayload.from(url: short))
    }

    // MARK: - Server row mapping

    @MainActor
    func testServerRowMapsToCollaborativeListAndRoundTripsItemPayload() throws {
        let item = SaveListItem.from(place: place(name: "Onibus Coffee", category: .cafe), addedByDisplayName: "Ezven")
        let listID = UUID()
        let row = SaveCollaborativeListServerRow(
            id: listID.uuidString.lowercased(),
            title: "Tokyo cafes",
            note: "Saturday",
            owner_id: "did:privy:owner",
            viewer_role: "editor",
            items: [SaveCollaborativeListServerItemRow(id: UUID().uuidString, payload: item, added_by: "did:privy:owner")],
            created_at: "2026-08-12T10:00:00Z",
            updated_at: "2026-08-12T11:30:00.123Z"
        )

        // Round trip the row itself the way the API layer does (plain coders).
        let data = try JSONEncoder.supabase.encode(row)
        let decodedRow = try JSONDecoder.supabase.decode(SaveCollaborativeListServerRow.self, from: data)
        let list = try XCTUnwrap(SaveCollaborativeList(serverRow: decodedRow))

        XCTAssertEqual(list.id, listID)
        XCTAssertEqual(list.title, "Tokyo cafes")
        XCTAssertEqual(list.note, "Saturday")
        XCTAssertEqual(list.viewerRole, .editor)
        XCTAssertTrue(list.serverBacked)
        XCTAssertEqual(list.items.count, 1)
        XCTAssertEqual(list.items.first?.title, "Onibus Coffee")
        XCTAssertEqual(list.items.first?.addedByDisplayName, "Ezven")
        XCTAssertEqual(list.createdAt, SaveCollaborativeList.serverDate("2026-08-12T10:00:00Z"))
        XCTAssertEqual(list.updatedAt, SaveCollaborativeList.serverDate("2026-08-12T11:30:00.123Z"))
    }

    @MainActor
    func testServerRowDropsUndecodableItemPayloadsInsteadOfFailing() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Lenient list",
          "viewer_role": "viewer",
          "items": [
            {"id": "x", "payload": {"unexpected": true}, "added_by": null, "created_at": null}
          ]
        }
        """
        let row = try JSONDecoder.supabase.decode(SaveCollaborativeListServerRow.self, from: Data(json.utf8))
        let list = try XCTUnwrap(SaveCollaborativeList(serverRow: row))

        XCTAssertTrue(list.items.isEmpty)
        XCTAssertEqual(list.viewerRole, .viewer)
        XCTAssertFalse(list.canEdit)
    }

    @MainActor
    func testServerRowWithNonUUIDIdIsRejected() {
        let row = SaveCollaborativeListServerRow(id: "not-a-uuid", title: "Bad", viewer_role: "owner")
        XCTAssertNil(SaveCollaborativeList(serverRow: row))
    }

    // MARK: - Merge + cache compatibility

    @MainActor
    func testMergeServerWinsByIdAndKeepsLocalOnlyLists() {
        let sharedID = UUID()
        let serverList = SaveCollaborativeList(
            id: sharedID,
            title: "Server title",
            viewerRole: .editor,
            updatedAt: Date(timeIntervalSinceNow: -10),
            serverBacked: true
        )
        let staleLocal = SaveCollaborativeList(id: sharedID, title: "Stale local title", updatedAt: Date())
        let localOnly = SaveCollaborativeList(title: "Offline list", updatedAt: Date(timeIntervalSinceNow: -100))

        let merged = MapViewModel.mergeCollaborativeLists(server: [serverList], local: [staleLocal, localOnly])

        XCTAssertEqual(merged.count, 2)
        let winner = merged.first(where: { $0.id == sharedID })
        XCTAssertEqual(winner?.title, "Server title")
        XCTAssertEqual(winner?.viewerRole, .editor)
        XCTAssertTrue(merged.contains(where: { $0.id == localOnly.id }))
        // Sorted by updatedAt descending.
        XCTAssertEqual(merged.map(\.id), [sharedID, localOnly.id])
    }

    @MainActor
    func testLegacyPersistedListsDecodeWithServerBackedDefaultingFalse() throws {
        // Snapshot of the pre-serverBacked persisted shape (plain JSONEncoder:
        // dates are seconds since the reference date).
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy list",
          "ownerDisplayName": "You",
          "viewerRole": "owner",
          "items": [],
          "createdAt": 745000000,
          "updatedAt": 745000000
        }
        """
        let list = try JSONDecoder().decode(SaveCollaborativeList.self, from: Data(json.utf8))
        XCTAssertFalse(list.serverBacked)
        XCTAssertEqual(list.title, "Legacy list")

        // And the new field survives its own round trip.
        var backed = list
        backed.serverBacked = true
        let reencoded = try JSONEncoder().encode(backed)
        XCTAssertTrue(try JSONDecoder().decode(SaveCollaborativeList.self, from: reencoded).serverBacked)
    }

    // MARK: - Member + share-code row mapping

    @MainActor
    func testListMemberRowMapsRoleDateAndDisplayNameFallback() throws {
        let named = try JSONDecoder().decode(SaveListMemberRow.self, from: Data("""
        {"user_id": "did:privy:abc", "role": "owner", "display_name": "  Ezven  ", "created_at": "2026-08-01T10:20:30.123Z"}
        """.utf8))
        let info = SaveListMemberInfo(row: named)
        XCTAssertEqual(info.id, "did:privy:abc")
        XCTAssertEqual(info.role, .owner)
        XCTAssertEqual(info.displayName, "Ezven")
        XCTAssertNotNil(info.joinedAt)

        // Missing role/name/date degrade instead of dropping the row.
        let bare = SaveListMemberInfo(row: SaveListMemberRow(user_id: "did:privy:xyz"))
        XCTAssertEqual(bare.role, .viewer)
        XCTAssertEqual(bare.displayName, "Traveler")
        XCTAssertNil(bare.joinedAt)
    }

    @MainActor
    func testListShareCodeRowMapsAndNeverGrantsOwnerBadge() {
        let editor = SaveListShareCodeInfo(row: SaveListShareCodeInfoRow(
            code: "abc123",
            role: "editor",
            url: "https://sav-e-app.vercel.app/list?c=abc123",
            expires_at: "2026-09-01T00:00:00Z",
            created_at: "2026-08-01T00:00:00Z"
        ))
        XCTAssertEqual(editor.id, "abc123")
        XCTAssertEqual(editor.role, .editor)
        XCTAssertEqual(editor.url?.absoluteString, "https://sav-e-app.vercel.app/list?c=abc123")
        XCTAssertNotNil(editor.expiresAt)
        XCTAssertNotNil(editor.createdAt)

        // Share codes only ever grant viewer/editor; an "owner" (or unknown)
        // role from the server renders as the safer viewer badge.
        let owner = SaveListShareCodeInfo(row: SaveListShareCodeInfoRow(code: "own", role: "owner"))
        XCTAssertEqual(owner.role, .viewer)
        let unknown = SaveListShareCodeInfo(row: SaveListShareCodeInfoRow(code: "wat", role: "banana"))
        XCTAssertEqual(unknown.role, .viewer)
        XCTAssertNil(unknown.url)
        XCTAssertNil(unknown.expiresAt)
    }

    @MainActor
    private func place(name: String, category: PlaceCategory) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            googlePlaceId: nil,
            category: category,
            status: .wantToGo,
            rating: nil,
            note: "House pick",
            sourceUrl: "https://example.com/\(name)",
            sourcePlatform: .other,
            sourceImageUrl: nil,
            businessPhotoUrls: nil,
            extractedDishes: nil,
            priceRange: nil,
            recommender: nil,
            googleRating: nil,
            googlePriceLevel: nil,
            openingHours: nil,
            createdAt: Date()
        )
    }

    @MainActor
    private func seedThumbFixture(_ url: URL) {
        let fixture = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        CachedImageStore.shared.store(fixture, for: url)
    }

    @MainActor
    private func photoPlace(name: String, photoURL: URL) -> Place {
        Place(
            id: UUID(),
            name: name,
            address: "Da'an District, Taipei",
            latitude: 25.04,
            longitude: 121.54,
            category: .cafe,
            status: .wantToGo,
            note: "Neighborhood bakery",
            sourcePlatform: .other,
            businessPhotoUrls: [photoURL.absoluteString],
            createdAt: Date()
        )
    }

    @MainActor
    private func drawerResponse(photoURL: URL, title: String) -> SaveSearchResponse {
        let result = SaveSearchResult(
            id: "test-drawer-\(title)",
            objectType: .mapVisibleUnsavedPlace,
            userState: .unsaved,
            title: title,
            subtitle: "Da'an, Taipei",
            statusLabel: "Not saved yet",
            sourceURL: nil,
            sourcePlatform: .googleMaps,
            category: .cafe,
            cityOrArea: "Taipei",
            latitude: 25.04,
            longitude: 121.54,
            rating: 4.6,
            reviewCount: 128,
            confidence: 0.82,
            missingInfo: [],
            evidence: [],
            recoveryQueries: [],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            canRunRecovery: false,
            isRecommendationShell: false,
            primaryAction: .savePlace,
            photoURL: photoURL.absoluteString
        )
        return SaveSearchResponse(
            query: title,
            fromYourSave: SaveSearchSection(
                id: "from-your-save",
                title: "From your Savvy",
                subtitle: "Memory first",
                results: []
            ),
            newRecommendations: SaveSearchSection(
                id: "public-discovery",
                label: "PUBLIC DISCOVERY",
                title: "Nearby",
                subtitle: "Not saved yet",
                results: [result]
            )
        )
    }

    @MainActor
    private func hostedTexts<Content: View>(of view: Content, language: AppLanguage = .english) -> [String] {
        let suite = "save.gate.\(language.rawValue).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(language.rawValue, forKey: "save.appLanguage")
        let settings = AppLanguageSettings(userDefaults: defaults)
        let root = view
            .environment(\.appLanguageSettings, settings)
            .environment(\.dynamicTypeSize, .large)
            .frame(width: 372, height: 420)
        let host = UIHostingController(rootView: root)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 372, height: 420)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 372, height: 420))
        }
        window.rootViewController = host
        window.isHidden = false
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.beginAppearanceTransition(true, animated: false)
        host.endAppearanceTransition()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let deadline = Date().addingTimeInterval(1)
        var texts: [String] = []
        while Date() < deadline {
            texts = collectAccessibilityStrings(from: host.view, seen: NSHashTable<NSObject>.weakObjects())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }
        window.isHidden = true
        defaults.removePersistentDomain(forName: suite)
        return texts
    }

    @MainActor
    func testAccessibilityWalkerReadsIdentifierGetterWithoutProtocolConformance() {
        let proxy: NSObject = AccessibilityIdentifierGetterProxy(identifier: "fixture.proxy.identifier")
        XCTAssertFalse(proxy is UIAccessibilityIdentification,
                       "The regression fixture must expose the getter without declaring the UIKit protocol")
        XCTAssertTrue(collectAccessibilityStrings(from: proxy, seen: NSHashTable<NSObject>.weakObjects())
            .contains("fixture.proxy.identifier"))
        XCTAssertTrue(collectAccessibilityStrings(from: NSObject(), seen: NSHashTable<NSObject>.weakObjects()).isEmpty,
                      "Objects without the getter must not receive an undefined-key KVC lookup")
        XCTAssertTrue(collectAccessibilityStrings(
            from: AccessibilityIdentifierGetterProxy(identifier: ""),
            seen: NSHashTable<NSObject>.weakObjects()
        ).isEmpty, "Empty identifiers must not enter the collected strings")
    }

    @MainActor
    private func collectAccessibilityStrings(from element: Any?, seen: NSHashTable<NSObject>) -> [String] {
        guard let node = element as? NSObject else { return [] }
        if seen.contains(node) { return [] }
        seen.add(node)
        var texts: [String] = []
        if let text = node.accessibilityLabel, !text.isEmpty { texts.append(text) }
        if let value = node.accessibilityValue as? String, !value.isEmpty { texts.append(value) }
        if let identified = node as? UIAccessibilityIdentification,
           let identifier = identified.accessibilityIdentifier, !identifier.isEmpty {
            texts.append(identifier)
        } else if node.responds(to: NSSelectorFromString("accessibilityIdentifier")),
                  let identifier = node.value(forKey: "accessibilityIdentifier") as? String,
                  !identifier.isEmpty {
            // SwiftUI accessibility proxies can expose the public getter without
            // declaring UIAccessibilityIdentification protocol conformance.
            texts.append(identifier)
        }
        if let view = node as? UIView {
            for subview in view.subviews {
                texts.append(contentsOf: collectAccessibilityStrings(from: subview, seen: seen))
            }
        }
        if let elements = node.accessibilityElements {
            for child in elements {
                texts.append(contentsOf: collectAccessibilityStrings(from: child, seen: seen))
            }
        }
        if node.responds(to: #selector(NSObject.accessibilityElementCount)) {
            let count = node.accessibilityElementCount()
            if count != NSNotFound {
                for index in 0..<count {
                    texts.append(contentsOf: collectAccessibilityStrings(
                        from: node.accessibilityElement(at: index),
                        seen: seen
                    ))
                }
            }
        }
        return texts
    }

    // MARK: - P2/P3 Collaborative Overlap, Heart Voting, Deletion, Clone & Async Share Job Tests

    @MainActor
    func testSaveListItemDecodesLegacyAndEnrichedServerRows() throws {
        // Legacy item JSON without overlap/vote fields must decode with safe defaults.
        let legacyJSON = """
        {
          "id": "11111111-1111-4111-8111-111111111111",
          "source": "savedPlace",
          "sourceID": "place-1",
          "title": "Onibus Coffee",
          "subtitle": "Nakameguro, Tokyo",
          "latitude": 35.644,
          "longitude": 139.699,
          "photoURLs": [],
          "addedByDisplayName": "Mina",
          "addedAt": 0
        }
        """
        let legacyItem = try JSONDecoder().decode(SaveListItem.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacyItem.normalizedPlaceKey)
        XCTAssertEqual(legacyItem.overlapCount, 1)
        XCTAssertEqual(legacyItem.coSaverUserIds, [])
        XCTAssertFalse(legacyItem.isOverlapping)
        XCTAssertEqual(legacyItem.voteCount, 0)
        XCTAssertFalse(legacyItem.viewerVoted)
        XCTAssertNil(legacyItem.addedByUserId)

        // Enriched server row from GET /v0/lists merges overlap + vote metadata & server item ID.
        let serverListJSON = """
        {
          "id": "22222222-2222-4222-8222-222222222222",
          "title": "Tokyo Together",
          "note": "Autumn trip",
          "owner_id": "user-a",
          "viewer_role": "editor",
          "created_at": "2026-08-20T00:00:00Z",
          "updated_at": "2026-08-20T00:01:00Z",
          "items": [
            {
              "id": "33333333-3333-4333-8333-333333333333",
              "added_by": "user-b",
              "created_at": "2026-08-20T00:00:30Z",
              "normalizedPlaceKey": "gpid:ChIJ-onibus",
              "overlapCount": 2,
              "coSaverUserIds": ["user-a", "user-b"],
              "isOverlapping": true,
              "voteCount": 4,
              "viewerVoted": true,
              "payload": \(legacyJSON)
            }
          ]
        }
        """
        let serverRow = try JSONDecoder().decode(SaveCollaborativeListServerRow.self, from: Data(serverListJSON.utf8))
        let list = try XCTUnwrap(SaveCollaborativeList(serverRow: serverRow))
        XCTAssertEqual(list.items.count, 1)
        let enriched = try XCTUnwrap(list.items.first)
        XCTAssertEqual(enriched.id, UUID(uuidString: "33333333-3333-4333-8333-333333333333"))
        XCTAssertEqual(enriched.addedByUserId, "user-b")
        XCTAssertEqual(enriched.normalizedPlaceKey, "gpid:ChIJ-onibus")
        XCTAssertEqual(enriched.overlapCount, 2)
        XCTAssertEqual(enriched.coSaverUserIds, ["user-a", "user-b"])
        XCTAssertTrue(enriched.isOverlapping)
        XCTAssertEqual(enriched.voteCount, 4)
        XCTAssertTrue(enriched.viewerVoted)

        // Public share links must never leak member PII (coSaverUserIds / addedByUserId / viewerVoted).
        let shareURL = try XCTUnwrap(list.shareURL(role: .viewer))
        let decodedPublic = try XCTUnwrap(SaveSharedListPayload.from(url: shareURL))
        let publicItem = try XCTUnwrap(decodedPublic.list.items.first)
        XCTAssertEqual(publicItem.coSaverUserIds, [])
        XCTAssertNil(publicItem.addedByUserId)
        XCTAssertFalse(publicItem.viewerVoted)
        XCTAssertEqual(publicItem.overlapCount, 2)
        XCTAssertTrue(publicItem.isOverlapping)
        XCTAssertEqual(publicItem.voteCount, 4)
    }

    @MainActor
    func testOptimisticVoteToggleInvariantsAndRollbackOnError() async throws {
        // Property check across counts 0...30 and both initial vote states.
        for initialCount in 0...30 {
            for initialVoted in [false, true] {
                let item = SaveListItem(
                    id: UUID(),
                    source: .savedPlace,
                    sourceID: "p-\(initialCount)-\(initialVoted)",
                    title: "Test Cafe",
                    subtitle: "Taipei",
                    latitude: 25.04,
                    longitude: 121.54,
                    voteCount: initialCount,
                    viewerVoted: initialVoted
                )
                let toggled = MapViewModel.optimisticallyToggledVote(item)
                XCTAssertEqual(toggled.viewerVoted, !initialVoted)
                XCTAssertGreaterThanOrEqual(toggled.voteCount, 0)
                if initialVoted {
                    XCTAssertEqual(toggled.voteCount, max(0, initialCount - 1))
                } else {
                    XCTAssertEqual(toggled.voteCount, initialCount + 1)
                }
                if !initialVoted || initialCount > 0 {
                    let roundTripped = MapViewModel.optimisticallyToggledVote(toggled)
                    XCTAssertEqual(roundTripped.viewerVoted, initialVoted)
                    XCTAssertEqual(roundTripped.voteCount, initialCount)
                }
            }
        }

        // Verify remote success & failure rollback against mocked SupabaseService HTTP responses.
        let listID = UUID()
        let itemID = UUID()
        let suiteName = "vote-rollback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [P2MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        let supabase = SupabaseService(
            apiBaseURL: "https://api.savvy.test",
            session: mockSession,
            accessTokenProvider: { "test-bearer-token" }
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = MapViewModel(
            supabaseService: supabase,
            saveLocalVaultService: SaveLocalVaultService(
                overrideVaultURL: directory.appendingPathComponent("vault.json")
            ),
            collaborativeListStore: SaveCollaborativeListStore(defaults: defaults),
            usesRemotePersistence: true
        )
        let initialItem = SaveListItem(
            id: itemID,
            source: .savedPlace,
            sourceID: "place-vote",
            title: "Rufous Coffee",
            subtitle: "Taipei",
            latitude: 25.03,
            longitude: 121.54,
            voteCount: 2,
            viewerVoted: false
        )
        vm.collaborativeLists = [
            SaveCollaborativeList(id: listID, title: "Taipei Weekend", items: [initialItem], serverBacked: true)
        ]

        // 1) Failure -> rollback to voteCount=2, viewerVoted=false
        let votePath = "/v0/lists/\(listID.uuidString.lowercased())/items/\(itemID.uuidString.lowercased())/vote"
        let itemPath = "/v0/lists/\(listID.uuidString.lowercased())/items/\(itemID.uuidString.lowercased())"
        var sawVoteFailRequest = false
        P2MockURLProtocol.handler = { request in
            if request.httpMethod == "GET", request.url?.path == "/v0/lists" {
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data("[]".utf8))
            }
            if request.url?.path == votePath {
                XCTAssertEqual(request.httpMethod, "POST")
                sawVoteFailRequest = true
                let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"error":"boom"}"#.utf8))
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        do {
            _ = try await vm.toggleVote(listID: listID, itemID: itemID)
            XCTFail("Expected server 500 to throw")
        } catch {
            // Expected
        }
        XCTAssertTrue(sawVoteFailRequest)
        XCTAssertEqual(vm.collaborativeLists.first?.items.first?.voteCount, 2)
        XCTAssertEqual(vm.collaborativeLists.first?.items.first?.viewerVoted, false)

        // 2) Success -> applies authoritative server response
        var sawVoteSuccessRequest = false
        P2MockURLProtocol.handler = { request in
            if request.url?.path == votePath {
                XCTAssertEqual(request.httpMethod, "POST")
                sawVoteSuccessRequest = true
                let body = """
                {"listId":"\(listID.uuidString.lowercased())","itemId":"\(itemID.uuidString.lowercased())","voteCount":5,"viewerVoted":true}
                """
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(body.utf8))
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        let voteRes = try await vm.toggleVote(listID: listID, itemID: itemID)
        XCTAssertTrue(sawVoteSuccessRequest)
        XCTAssertEqual(voteRes.voteCount, 5)
        XCTAssertTrue(voteRes.viewerVoted)
        XCTAssertEqual(vm.collaborativeLists.first?.items.first?.voteCount, 5)
        XCTAssertEqual(vm.collaborativeLists.first?.items.first?.viewerVoted, true)

        // 3) Delete failure (403) -> rolls back deleted item; Delete 204 -> removes item
        var sawDeleteForbidden = false
        P2MockURLProtocol.handler = { request in
            if request.url?.path == itemPath {
                XCTAssertEqual(request.httpMethod, "DELETE")
                sawDeleteForbidden = true
                let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"error":"forbidden"}"#.utf8))
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        do {
            try await vm.deleteListItem(listID: listID, itemID: itemID)
            XCTFail("Expected 403 to throw")
        } catch {
            // Expected
        }
        XCTAssertTrue(sawDeleteForbidden)
        XCTAssertEqual(vm.collaborativeLists.first?.items.count, 1)

        var sawDeleteSuccess = false
        P2MockURLProtocol.handler = { request in
            if request.url?.path == itemPath {
                XCTAssertEqual(request.httpMethod, "DELETE")
                sawDeleteSuccess = true
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        try await vm.deleteListItem(listID: listID, itemID: itemID)
        XCTAssertTrue(sawDeleteSuccess)
        XCTAssertTrue(vm.collaborativeLists.first?.items.isEmpty == true)
    }

    @MainActor
    func testOverlapSortingPrioritizesOverlappingThenVotesDeterministically() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let items = [
            SaveListItem(id: UUID(), source: .savedPlace, sourceID: "a", title: "Single High Votes", subtitle: "Taipei", latitude: 25.01, longitude: 121.51, addedAt: baseDate, overlapCount: 1, isOverlapping: false, voteCount: 9),
            SaveListItem(id: UUID(), source: .savedPlace, sourceID: "b", title: "Overlap 2 Low Votes", subtitle: "Taipei", latitude: 25.02, longitude: 121.52, addedAt: baseDate.addingTimeInterval(10), overlapCount: 2, isOverlapping: true, voteCount: 1),
            SaveListItem(id: UUID(), source: .savedPlace, sourceID: "c", title: "Overlap 3 Mid Votes", subtitle: "Taipei", latitude: 25.03, longitude: 121.53, addedAt: baseDate.addingTimeInterval(5), overlapCount: 3, isOverlapping: true, voteCount: 2),
            SaveListItem(id: UUID(), source: .savedPlace, sourceID: "d", title: "Overlap 2 High Votes", subtitle: "Taipei", latitude: 25.04, longitude: 121.54, addedAt: baseDate.addingTimeInterval(2), overlapCount: 2, isOverlapping: true, voteCount: 5),
            SaveListItem(id: UUID(), source: .savedPlace, sourceID: "e", title: "Single Low Votes", subtitle: "Taipei", latitude: 25.05, longitude: 121.55, addedAt: baseDate.addingTimeInterval(20), overlapCount: 1, isOverlapping: false, voteCount: 0),
        ]

        let sorted = SaveCollaborativeList.sortedByOverlapAndVotes(items)
        XCTAssertEqual(sorted.map(\.title), [
            "Overlap 3 Mid Votes",
            "Overlap 2 High Votes",
            "Overlap 2 Low Votes",
            "Single High Votes",
            "Single Low Votes",
        ])
        // Determinism property: sorting any permutation produces the exact same order.
        XCTAssertEqual(
            SaveCollaborativeList.sortedByOverlapAndVotes(items.reversed()).map(\.id),
            sorted.map(\.id)
        )
    }

    @MainActor
    func testCloneToMyMapCapAccountingAndServerDecode() throws {
        let listID = UUID()
        // 13 existing places, free cap = 15, cloning 5 items (1 already saved + 4 new) -> 2 saved, 1 already, 2 over cap, 0 remaining.
        let existing: [Place] = (0..<13).map { index in
            var p = place(name: "Saved Spot \(index)", category: .food)
            p.latitude = 25.01 + Double(index) * 0.01
            p.longitude = 121.50 + Double(index) * 0.01
            p.googlePlaceId = "gpid-existing-\(index)"
            return p
        }
        let duplicateItem = SaveListItem.from(place: existing[0])
        let newItems: [SaveListItem] = (0..<4).map { index in
            SaveListItem(
                id: UUID(),
                source: .mapCandidate,
                sourceID: "new-\(index)",
                title: "New Spot \(index)",
                subtitle: "District \(index)",
                latitude: 24.50 + Double(index) * 0.05,
                longitude: 120.50 + Double(index) * 0.05,
                googlePlaceId: "gpid-new-\(index)"
            )
        }
        let allItems = [duplicateItem] + newItems

        let freePlan = MapViewModel.planLocalCloneToMyMap(
            listID: listID,
            items: allItems,
            existingPlaces: existing,
            isPro: false,
            freeLimit: 15
        )
        XCTAssertEqual(freePlan.response.newlySaved, 2)
        XCTAssertEqual(freePlan.response.alreadySaved, 1)
        XCTAssertEqual(freePlan.response.overCap, 2)
        XCTAssertEqual(freePlan.response.remaining, 0)
        XCTAssertEqual(freePlan.response.limit, 15)
        XCTAssertEqual(freePlan.toSave.count, 2)
        XCTAssertEqual(
            freePlan.response.newlySaved + freePlan.response.alreadySaved + freePlan.response.overCap,
            allItems.count
        )

        let proPlan = MapViewModel.planLocalCloneToMyMap(
            listID: listID,
            items: allItems,
            existingPlaces: existing,
            isPro: true,
            freeLimit: 15
        )
        XCTAssertEqual(proPlan.response.newlySaved, 4)
        XCTAssertEqual(proPlan.response.alreadySaved, 1)
        XCTAssertEqual(proPlan.response.overCap, 0)
        XCTAssertNil(proPlan.response.remaining)
        XCTAssertNil(proPlan.response.limit)

        // Verify server response snake_case decode matches backend contract (free + Pro unlimited).
        let serverJSON = """
        {"listId":"\(listID.uuidString.lowercased())","newly_saved":2,"already_saved":1,"over_cap":1,"remaining":0,"limit":15}
        """
        let decoded = try JSONDecoder().decode(SaveListCloneToMyMapResponse.self, from: Data(serverJSON.utf8))
        XCTAssertEqual(decoded.newlySaved, 2)
        XCTAssertEqual(decoded.alreadySaved, 1)
        XCTAssertEqual(decoded.overCap, 1)
        XCTAssertEqual(decoded.remaining, 0)
        XCTAssertEqual(decoded.limit, 15)

        let proServerJSON = """
        {"listId":"\(listID.uuidString.lowercased())","newly_saved":4,"already_saved":1,"over_cap":0,"remaining":null,"limit":null}
        """
        let decodedPro = try JSONDecoder().decode(SaveListCloneToMyMapResponse.self, from: Data(proServerJSON.utf8))
        XCTAssertEqual(decodedPro.newlySaved, 4)
        XCTAssertEqual(decodedPro.alreadySaved, 1)
        XCTAssertEqual(decodedPro.overCap, 0)
        XCTAssertNil(decodedPro.remaining)
        XCTAssertNil(decodedPro.limit)
    }

    private final class AsyncJobEnqueueCapture: @unchecked Sendable {
        var idempotencyHeader: String?
        var foregroundAnalysisID: String?
    }

    nonisolated private static func makeAsyncJobEnqueueHandler(
        capture: AsyncJobEnqueueCapture
    ) -> (URLRequest) throws -> (HTTPURLResponse, Data) {
        { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/v0/share-extension/async-jobs")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-save-share-token"), "scoped-share-token")
            capture.idempotencyHeader = request.value(forHTTPHeaderField: "Idempotency-Key")
            let bodyData: Data? = request.httpBody ?? request.httpBodyStream.map { stream in
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    data.append(buffer, count: read)
                }
                return data
            }
            if let bodyData, !bodyData.isEmpty,
               let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                capture.foregroundAnalysisID = json["foreground_analysis_id"] as? String
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 202, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"jobId":"a1b2c3d4-e5f6-4789-abcd-0123456789ab","status":"queued"}"#.utf8))
        }
    }

    nonisolated private static func makeAsyncJobFetchHandler(
        validUUID: String
    ) -> (URLRequest) throws -> (HTTPURLResponse, Data) {
        { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/v0/share-extension/async-jobs/\(validUUID.lowercased())")
            let body = """
            {
              "jobId": "\(validUUID.lowercased())",
              "status": "ready_for_review",
              "sourceUrl": "https://www.instagram.com/reel/abc123/",
              "caption": "Must try ramen",
              "placeCount": 1,
              "candidates": [
                {
                  "name": "Menya Itto",
                  "address": "Taipei, Taiwan",
                  "latitude": 25.052,
                  "longitude": 121.525,
                  "placeId": "ChIJ-menya",
                  "types": ["restaurant"],
                  "evidence": ["Matched from IG reel"],
                  "confidence": 0.91,
                  "missingInfo": [],
                  "dishes": ["Tsukemen"]
                }
              ],
              "resultPayload": {
                "owner_subject": "user-owner"
              },
              "deepLink": "savvy://review-job/\(validUUID.lowercased())"
            }
            """
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
    }

    @MainActor
    func testShareAsyncJobEnqueueFetchAndDeepLinkParser() async throws {
        // 1) Deep-link parser: valid + malformed inputs
        let validUUID = "A1B2C3D4-E5F6-4789-ABCD-0123456789AB"
        let parsed = ShareAsyncJobDeepLink.jobID(from: try XCTUnwrap(URL(string: "savvy://review-job/\(validUUID)")))
        XCTAssertEqual(parsed, validUUID.lowercased())

        let invalidURLs = [
            "savvy://review-job",
            "savvy://review-job/",
            "savvy://review-job/not-a-uuid",
            "savvy://review-job/\(validUUID)/extra",
            "savvy://list/\(validUUID)",
            "savvy:///\(validUUID)",
            "https://savvy.jeezlabs.io/review-job/\(validUUID)",
            "savvy://user@review-job/\(validUUID)",
            "savvy://review-job:443/\(validUUID)",
        ]
        for raw in invalidURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertNil(ShareAsyncJobDeepLink.jobID(from: url), "Expected rejection for \(raw)")
        }

        // 2) ShareAnalysisClient enqueueAsyncJob (202 Accepted) + fetchAsyncJob decoding
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [P2MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        let client = ShareAnalysisClient(session: mockSession, aiConsentCheck: { true })
        let credential = ShareAnalysisCredential(
            token: "scoped-share-token",
            ownerSubject: "user-owner",
            expiresAt: Date().addingTimeInterval(3600),
            apiBaseURL: "https://api.savvy.test"
        )

        let foregroundAnalysisUUID = UUID(uuidString: "B2C3D4E5-F6A7-489A-BCDE-1234567890AB")!
        let capture = AsyncJobEnqueueCapture()
        P2MockURLProtocol.handler = Self.makeAsyncJobEnqueueHandler(capture: capture)
        let enqueued = try await client.enqueueAsyncJob(
            sourceURL: "https://www.instagram.com/reel/abc123/",
            caption: "Best ramen in Taipei",
            ocrText: "麺屋一燈",
            idempotencyKey: "idem-key-1",
            foregroundAnalysisID: foregroundAnalysisUUID,
            credential: credential
        )
        XCTAssertEqual(enqueued.jobId, validUUID.lowercased())
        XCTAssertEqual(enqueued.status, "queued")
        XCTAssertEqual(capture.idempotencyHeader, "idem-key-1")
        XCTAssertEqual(capture.foregroundAnalysisID, foregroundAnalysisUUID.uuidString.lowercased())

        // Fetch completed job and verify mapper produces PendingReviewCandidates (never auto-confirmed Places)
        P2MockURLProtocol.handler = Self.makeAsyncJobFetchHandler(validUUID: validUUID)
        let fetched = try await client.fetchAsyncJob(jobId: validUUID, credential: credential)
        XCTAssertEqual(fetched.parsedStatus, .readyForReview)
        XCTAssertEqual(fetched.resolvedCandidates.count, 1)

        let reviewCandidates = SaveAsyncJobReviewMapper.reviewCandidates(from: fetched, ownerSubject: "user-owner")
        XCTAssertEqual(reviewCandidates.count, 1)
        XCTAssertEqual(reviewCandidates.first?.candidateName, "Menya Itto")
        XCTAssertEqual(reviewCandidates.first?.reviewState, "unresolved_place_candidate")
        XCTAssertEqual(reviewCandidates.first?.ownerSubject, "user-owner")
        XCTAssertTrue(reviewCandidates.first?.evidence.contains("Must-order dishes: Tsukemen") == true)

        // Verify APNs token hex formatting
        let tokenData = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x0A])
        XCTAssertEqual(SavePushTokenCoordinator.hexToken(from: tokenData), "deadbeef010a")
    }

    @MainActor
    func testOverlordReplaySeedAppDelegateColdLaunchAndNotificationActionGuard() {
        let jobUUID = "11111111-2222-4333-8444-555555555555"
        let placeUUID = UUID(uuidString: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")!
        let asyncPayload: [AnyHashable: Any] = [
            "type": "share_async_job_ready",
            "jobId": jobUUID,
            "deepLink": "savvy://review-job/\(jobUUID)",
        ]
        let jobIDOnlyPayload: [AnyHashable: Any] = [
            "type": "share_async_job_ready",
            "jobId": jobUUID,
        ]
        let wakeupPayload = SaveNearbyWakeupPayload(placeID: placeUUID).userInfo
        var combinedPayload: [AnyHashable: Any] = wakeupPayload
        for (k, v) in asyncPayload { combinedPayload[k] = v }

        // 1. Both notification kinds present banners cleanly in foreground; unrelated returns nil.
        XCTAssertEqual(SaveAppDelegate.presentationOptions(for: asyncPayload), [.banner, .list, .sound])
        XCTAssertEqual(SaveAppDelegate.presentationOptions(for: wakeupPayload), [.banner, .list, .sound])
        XCTAssertEqual(SaveAppDelegate.presentationOptions(for: combinedPayload), [.banner, .list, .sound])
        XCTAssertNil(SaveAppDelegate.presentationOptions(for: ["other": "value"]))

        // 2. Dismiss action must NEVER route to the review job or nearby wakeup.
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: asyncPayload,
                actionIdentifier: UNNotificationDismissActionIdentifier
            ),
            .unhandled
        )
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: wakeupPayload,
                actionIdentifier: UNNotificationDismissActionIdentifier
            ),
            .unhandled
        )

        // 3. Default tap resolves async review job, nearby wakeup, and dual-payload deterministically.
        let expectedURL = URL(string: "savvy://review-job/\(jobUUID)")!
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: asyncPayload,
                actionIdentifier: UNNotificationDefaultActionIdentifier
            ),
            .asyncReviewJob(expectedURL)
        )
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: jobIDOnlyPayload,
                actionIdentifier: UNNotificationDefaultActionIdentifier
            ),
            .asyncReviewJob(expectedURL)
        )
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: wakeupPayload,
                actionIdentifier: UNNotificationDefaultActionIdentifier
            ),
            .nearbyWakeup(placeUUID)
        )
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: combinedPayload,
                actionIdentifier: UNNotificationDefaultActionIdentifier
            ),
            .asyncReviewJob(expectedURL)
        )
        XCTAssertEqual(
            SaveAppDelegate.resolveNotificationTapRoute(
                userInfo: ["jobId": "not-a-uuid", "deepLink": "https://evil.com/review-job/\(jobUUID)"],
                actionIdentifier: UNNotificationDefaultActionIdentifier
            ),
            .unhandled
        )

        // 4. Cold-launch deep-link buffer preserves URL until consumed once.
        _ = SaveAppDelegate.consumePendingReviewJobDeepLinkURL()
        SaveAppDelegate.bufferReviewJobDeepLink(expectedURL)
        XCTAssertEqual(SaveAppDelegate.pendingReviewJobDeepLinkURL, expectedURL)
        XCTAssertEqual(SaveAppDelegate.consumePendingReviewJobDeepLinkURL(), expectedURL)
        XCTAssertNil(SaveAppDelegate.consumePendingReviewJobDeepLinkURL())
    }

    @MainActor
    func testOverlordReplaySeedCollaborativeListMapDiscoveryIsolation() throws {
        var state = LiveExploreSourceState()
        state.select(.all)
        XCTAssertTrue(state.wantsDiscovery(hasSelectedList: false))

        state.openTripList()
        XCTAssertTrue(state.isActiveListIsolated(hasSelectedList: true))
        XCTAssertFalse(state.wantsDiscovery(hasSelectedList: true))

        let rootSource = try source(at: "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift")
        XCTAssertFalse(
            rootSource.contains("exploreState.wantsDiscovery(hasSelectedList: false)"),
            "LivePlanningMapRoot must pass hasActiveCollaborativeList so public discovery never bleeds over an active collaborative list"
        )
        XCTAssertTrue(
            rootSource.contains("exploreState.wantsDiscovery(hasSelectedList: hasActiveCollaborativeList)"),
            "LivePlanningMapRoot must gate heat zones and public venues on hasActiveCollaborativeList"
        )
        XCTAssertTrue(
            rootSource.contains("outing.hasSelectedOrPendingListIntent"),
            "LivePlanningMapRoot.shouldRefreshOuting must include suspended list intent so foregrounding resumes the active collaborative list"
        )

        let mapVMSource = try source(at: "SAV-E/ViewModels/MapViewModel.swift")
        XCTAssertTrue(
            mapVMSource.contains("await loadPlaces(force: true)"),
            "cloneCollaborativeListToMyMap must force-refresh places after saving cloned spots"
        )
        XCTAssertTrue(
            mapVMSource.contains("else if response.overCap > 0 {\n                await refreshReviewCandidatesLoggingFailures()"),
            "cloneCollaborativeListToMyMap must refresh review candidates when over-cap spots are parked with zero newlySaved places"
        )
    }

    @MainActor
    func testPushTokenRegistrationActionMatrixAndWiring() throws {
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .notDetermined,
                isAuthenticated: true,
                isReviewerDemo: false,
                isUITest: false
            ),
            .requestAuthorizationThenRegister
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .authorized,
                isAuthenticated: true,
                isReviewerDemo: false,
                isUITest: false
            ),
            .registerImmediately
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .provisional,
                isAuthenticated: true,
                isReviewerDemo: false,
                isUITest: false
            ),
            .registerImmediately
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .denied,
                isAuthenticated: true,
                isReviewerDemo: false,
                isUITest: false
            ),
            .skip
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .notDetermined,
                isAuthenticated: false,
                isReviewerDemo: false,
                isUITest: false
            ),
            .skip
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .authorized,
                isAuthenticated: true,
                isReviewerDemo: true,
                isUITest: false
            ),
            .skip
        )
        XCTAssertEqual(
            SavePushTokenCoordinator.registrationAction(
                for: .authorized,
                isAuthenticated: true,
                isReviewerDemo: false,
                isUITest: true
            ),
            .skip
        )

        let appSource = try source(at: "SAV-E/App/SaveApp.swift")
        XCTAssertTrue(appSource.contains("requestAuthorizationAndRegisterIfNeeded()"))
        XCTAssertTrue(appSource.contains("registerForRemoteNotifications()"))
        let entitlements = try source(at: "SAV-E/SAV-E.entitlements")
        XCTAssertTrue(entitlements.contains("<key>aps-environment</key>"))
    }

    @MainActor
    func testPushTokenUnregistersBeforeSignOutDiscardsAuthentication() async {
        final class RecordingPushTransport: SavePushTokenTransport {
            var registered: [(token: String, platform: String, env: String)] = []
            var unregistered: [String] = []

            func registerDevicePushToken(_ deviceToken: String, platform: String, environment: String) async throws {
                registered.append((deviceToken, platform, environment))
            }

            func unregisterDevicePushToken(_ deviceToken: String) async throws {
                unregistered.append(deviceToken)
            }
        }

        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        let previousSuspension = auth.signOutSuspension
        let previousSDKProvider = auth.signOutSDKUserIDProvider
        let previousPreSignOut = auth.beforeSignOutPushTokenUnregister
        let coordinator = SavePushTokenCoordinator()
        let transport = RecordingPushTransport()
        defer {
            auth.authState = previousAuth
            auth.signOutSuspension = previousSuspension
            auth.signOutSDKUserIDProvider = previousSDKProvider
            auth.beforeSignOutPushTokenUnregister = previousPreSignOut
            SharePartnerHandoffCache.clear()
        }

        let owner = "did:privy:push-signout-user-a"
        auth.authState = .authenticated(userId: owner)
        coordinator.didReceiveDeviceToken(Data([0xAA, 0xBB, 0xCC, 0x01]), triggerSync: false)
        await coordinator.syncIfAuthenticated(
            userId: owner,
            isAuthenticated: true,
            isReviewerDemo: false,
            service: transport
        )
        XCTAssertEqual(transport.registered.map(\.token), ["aabbcc01"])
        XCTAssertEqual(coordinator.lastRegisteredPair?.userId, owner)

        var events: [String] = []
        var authStateDuringUnregister: AuthState?
        auth.signOutSDKUserIDProvider = { owner }
        auth.beforeSignOutPushTokenUnregister = { expectedOwner in
            events.append("unregister")
            authStateDuringUnregister = auth.authState
            await coordinator.unregisterCurrentTokenIfNeeded(expectedUserId: expectedOwner, service: transport)
        }
        auth.signOutSuspension = {
            events.append("sdk_logout")
        }

        await auth.signOut()

        XCTAssertEqual(events, ["unregister", "sdk_logout"])
        XCTAssertEqual(authStateDuringUnregister, .authenticated(userId: owner))
        XCTAssertEqual(transport.unregistered, ["aabbcc01"])
        XCTAssertNil(coordinator.lastRegisteredPair)
        XCTAssertEqual(auth.authState, .unauthenticated)
    }

    @MainActor
    func testPushTokenUnregisterDrainsInFlightRegistrationBeforeSignOut() async {
        @MainActor
        final class GatedPushTransport: SavePushTokenTransport {
            let entered = XCTestExpectation(description: "registerDevicePushToken entered")
            private var releaseContinuation: CheckedContinuation<Void, Never>?
            private var isReleased = false
            var events: [String] = []
            var unregistered: [String] = []

            func registerDevicePushToken(_ deviceToken: String, platform: String, environment: String) async throws {
                events.append("register_start")
                entered.fulfill()
                if !isReleased {
                    await withCheckedContinuation { continuation in
                        releaseContinuation = continuation
                    }
                }
                events.append("register_complete")
            }

            func release() {
                isReleased = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }

            func unregisterDevicePushToken(_ deviceToken: String) async throws {
                events.append("unregister")
                unregistered.append(deviceToken)
            }
        }

        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        let previousSuspension = auth.signOutSuspension
        let previousSDKProvider = auth.signOutSDKUserIDProvider
        let previousPreSignOut = auth.beforeSignOutPushTokenUnregister
        let coordinator = SavePushTokenCoordinator()
        let transport = GatedPushTransport()
        defer {
            auth.authState = previousAuth
            auth.signOutSuspension = previousSuspension
            auth.signOutSDKUserIDProvider = previousSDKProvider
            auth.beforeSignOutPushTokenUnregister = previousPreSignOut
            SharePartnerHandoffCache.clear()
        }

        let owner = "did:privy:push-inflight-user-a"
        auth.authState = .authenticated(userId: owner)
        coordinator.didReceiveDeviceToken(Data([0xAA, 0xBB, 0xCC, 0x02]), triggerSync: false)

        let syncTask = Task { @MainActor in
            await coordinator.syncIfAuthenticated(
                userId: owner,
                isAuthenticated: true,
                isReviewerDemo: false,
                service: transport
            )
        }
        await fulfillment(of: [transport.entered], timeout: 3)
        XCTAssertNil(coordinator.lastRegisteredPair, "Registration POST is still in-flight")

        var authStateDuringUnregister: AuthState?
        auth.signOutSDKUserIDProvider = { owner }
        auth.beforeSignOutPushTokenUnregister = { expectedOwner in
            await coordinator.unregisterCurrentTokenIfNeeded(expectedUserId: expectedOwner, service: transport)
            authStateDuringUnregister = auth.authState
        }
        auth.signOutSuspension = {
            transport.events.append("sdk_logout")
        }

        let signOutTask = Task { @MainActor in
            await auth.signOut()
        }
        // Yield once so signOut enters unregisterCurrentTokenIfNeeded and awaits the in-flight POST.
        await Task.yield()
        transport.release()

        await syncTask.value
        await signOutTask.value

        XCTAssertEqual(transport.events, ["register_start", "register_complete", "unregister", "sdk_logout"])
        XCTAssertEqual(authStateDuringUnregister, .authenticated(userId: owner))
        XCTAssertEqual(transport.unregistered, ["aabbcc02"])
        XCTAssertNil(coordinator.lastRegisteredPair)
        XCTAssertEqual(auth.authState, .unauthenticated)
    }

    @MainActor
    func testSharePartnerHandoffCacheScopesToOwnerAndClearsOnSignOut() throws {
        let suite = "partner-handoff-owner-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let summaryA = SharePartnerListSummary(
            ownerSubject: "did:privy:owner-a",
            listTitle: "Taipei Weekend",
            shareURL: "https://sav-e.app/l?c=abc123"
        )
        SharePartnerHandoffCache.save(summaryA, in: defaults)

        XCTAssertEqual(SharePartnerHandoffCache.load(forOwner: "did:privy:owner-a", in: defaults), summaryA)
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: "did:privy:owner-b", in: defaults))
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: nil, in: defaults))
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: "   ", in: defaults))

        // Legacy unowned payload without ownerSubject must fail closed.
        let legacyPayload = Data(#"{"listTitle":"Legacy List","shareURL":"https://sav-e.app/l?c=legacy"}"#.utf8)
        defaults.set(legacyPayload, forKey: SharePartnerHandoffCache.defaultsKey)
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: "did:privy:owner-a", in: defaults))

        // Saving with an empty ownerSubject removes any cached entry.
        SharePartnerHandoffCache.save(summaryA, in: defaults)
        SharePartnerHandoffCache.save(
            SharePartnerListSummary(ownerSubject: "   ", listTitle: "Bad", shareURL: "https://sav-e.app/l?c=bad"),
            in: defaults
        )
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: "did:privy:owner-a", in: defaults))

        // Explicit clear removes the entry.
        SharePartnerHandoffCache.save(summaryA, in: defaults)
        SharePartnerHandoffCache.clear(in: defaults)
        XCTAssertNil(SharePartnerHandoffCache.load(forOwner: "did:privy:owner-a", in: defaults))
    }

    private func source(at relativePath: String) throws -> String {
        try String(contentsOf: repositoryRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private final class AccessibilityIdentifierGetterProxy: NSObject {
    @objc var accessibilityIdentifier: String?

    init(identifier: String?) {
        accessibilityIdentifier = identifier
        super.init()
    }
}

@MainActor
private final class StaleGooglePlaceIDService: GooglePlacesServiceProtocol {
    private(set) var requestedDetailIDs: [String] = []

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        [
            GooglePlaceMatch(
                id: "fresh-place-id",
                name: "amamotobros",
                address: "No. 377, Section 4, Ren'ai Road, Taipei",
                latitude: 25.0386,
                longitude: 121.5557,
                rating: 4.8,
                photoReference: "amamotobros-photo"
            )
        ]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        requestedDetailIDs.append(placeId)
        guard placeId == "fresh-place-id" else {
            throw URLError(.badServerResponse)
        }
        return GooglePlaceDetails(
            placeId: placeId,
            name: "amamotobros",
            formattedAddress: "No. 377, Section 4, Ren'ai Road, Taipei",
            latitude: 25.0386,
            longitude: 121.5557,
            rating: 4.8,
            priceLevel: nil,
            openingHours: nil,
            phoneNumber: nil,
            websiteUrl: nil,
            photoReferences: ["amamotobros-photo"]
        )
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/amamotobros.jpg")
    }
}

@MainActor
private final class GatedPhotoGooglePlacesService: GooglePlacesServiceProtocol {
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var detailsContinuation: CheckedContinuation<Void, Never>?
    private var didStart = false
    private var didReturnDetails = false

    func waitUntilStarted() async {
        if didStart { return }
        await withCheckedContinuation { startedContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }

    func waitUntilDetailsReturned() async {
        if didReturnDetails { return }
        await withCheckedContinuation { detailsContinuation = $0 }
    }

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
            didStart = true
            startedContinuation?.resume()
            startedContinuation = nil
        }
        return [
            GooglePlaceMatch(
                id: "memory-cafe",
                name: "Memory Cafe",
                address: "Irvine, CA",
                latitude: 33.6849,
                longitude: -117.8262,
                rating: 4.6,
                photoReference: "memory-cafe-photo"
            )
        ]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        let details = GooglePlaceDetails(
            placeId: placeId,
            name: "Memory Cafe",
            formattedAddress: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            rating: 4.6,
            priceLevel: nil,
            openingHours: nil,
            phoneNumber: nil,
            websiteUrl: nil,
            photoReferences: ["memory-cafe-photo"]
        )
        didReturnDetails = true
        detailsContinuation?.resume()
        detailsContinuation = nil
        return details
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/memory-cafe.jpg")
    }
}

@MainActor
private final class HomePhotoGooglePlacesService: GooglePlacesServiceProtocol {
    private(set) var searchCallCount = 0
    private(set) var detailCallCount = 0

    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        searchCallCount += 1
        return [
            GooglePlaceMatch(
                id: "memory-cafe",
                name: "Memory Cafe",
                address: "Irvine, CA",
                latitude: 33.6849,
                longitude: -117.8262,
                rating: 4.6,
                photoReference: "memory-cafe-photo"
            )
        ]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        detailCallCount += 1
        return GooglePlaceDetails(
            placeId: placeId,
            name: "Memory Cafe",
            formattedAddress: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            rating: 4.6,
            priceLevel: nil,
            openingHours: nil,
            phoneNumber: nil,
            websiteUrl: nil,
            photoReferences: ["memory-cafe-photo"]
        )
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/memory-cafe.jpg")
    }
}

@MainActor
private final class ReorderedPhotoGooglePlacesService: GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        [GooglePlaceMatch(
            id: "memory-cafe",
            name: "Memory Cafe",
            address: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            photoReference: "new-first"
        )]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        GooglePlaceDetails(
            placeId: placeId,
            name: "Memory Cafe",
            formattedAddress: "Irvine, CA",
            latitude: 33.6849,
            longitude: -117.8262,
            rating: 4.6,
            priceLevel: 2,
            openingHours: ["Monday: 9:00 AM – 5:00 PM"],
            phoneNumber: nil,
            websiteUrl: nil,
            photoReferences: ["new-first"]
        )
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/new-first.jpg")
    }
}

@MainActor
private final class NearbyWrongBusinessGooglePlacesService: GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        [GooglePlaceMatch(
            id: "wrong-restaurant",
            name: "Different Restaurant",
            address: "Nearby",
            latitude: 25.0337,
            longitude: 121.5654,
            photoReference: "wrong-photo"
        )]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        XCTFail("An unrelated nearby business must not be enriched")
        throw URLError(.resourceUnavailable)
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/wrong.jpg")
    }
}

@MainActor
private final class DistantSameNameGooglePlacesService: GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] {
        [GooglePlaceMatch(
            id: "other-branch",
            name: "竣師父牛肉麵",
            address: "Zhongxiao",
            latitude: 25.0545,
            longitude: 121.5434,
            photoReference: "other-branch-photo"
        )]
    }

    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails {
        XCTFail("A same-name shop 1.5 km away must not bind Home cover art")
        throw URLError(.resourceUnavailable)
    }

    func photoURL(reference: String, maxWidth: Int) -> URL? {
        URL(string: "https://example.com/other-branch.jpg")
    }
}

private final class P2MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
