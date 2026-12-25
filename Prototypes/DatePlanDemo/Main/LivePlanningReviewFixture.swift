#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
import Foundation
import MapKit
import UserNotifications
import SwiftUI

/// Simulator-only, isolated synthetic data. This never establishes an authenticated account.
@MainActor
final class LivePlanningReviewFixture {
    nonisolated static func hasLaunchIntent(arguments: [String]) -> Bool {
        arguments.contains("--uitest-live-review-rail")
    }

    nonisolated static func requestedNamespace(arguments: [String], environment: [String: String]) -> UUID? {
        let allowedTestFlags: Set<String> = ["--uitest-live-review-rail", "--uitest-review-demo-offline",
            "--uitest-require-ai-consent", "--uitest-share-five", "--uitest-share-partial-failure", "--uitest-location-denied", "--uitest-force-dark", "--uitest-force-light", "--uitest-reviewed-venue-posts", "--uitest-native-creator-sources", "--uitest-map-search"]
        guard hasLaunchIntent(arguments: arguments), arguments.contains("--uitest-review-demo-offline"),
              !arguments.contains(where: { $0.hasPrefix("--uitest-") && !allowedTestFlags.contains($0) }),
              let raw = environment["SAVE_UI_TEST_STORAGE_ID"], raw.count == 36 else { return nil }
        return UUID(uuidString: raw)
    }

    nonisolated static var isRequested: Bool {
        requestedNamespace(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment) != nil
    }

    nonisolated static func canConstruct(currentUserID: String?, isAuthenticated: Bool) -> Bool {
        currentUserID == nil && !isAuthenticated
    }

    /// Offline test startup deliberately does not restore stored credentials.
    /// This checks active process state, not absence of an account on disk.
    static var hasNoActiveIdentity: Bool {
        let auth = PrivyAuthService.shared
        if case .authenticated = auth.authState { return false }
        return canConstruct(currentUserID: auth.currentUserId, isAuthenticated: false)
    }

    static var reviewedVenuePostsAreCurrent: Bool {
        isRequested && hasNoActiveIdentity
            && ProcessInfo.processInfo.arguments.contains("--uitest-reviewed-venue-posts")
    }

    static let shared: LivePlanningReviewFixture = {
        // The wrapper checks these before referencing shared. Keep the factory fail-closed as well.
        precondition(isRequested && hasNoActiveIdentity)
        if let initialViewMode = ProcessInfo.processInfo.environment["SAVE_UI_TEST_INITIAL_VIEW_MODE"],
           !initialViewMode.isEmpty {
            UserDefaults.standard.set(initialViewMode, forKey: LiveSavedViewMode.storageKey)
        }
        let namespace = requestedNamespace(arguments: ProcessInfo.processInfo.arguments,
                                           environment: ProcessInfo.processInfo.environment)!
        return LivePlanningReviewFixture(namespace: namespace, directoryURL: ReviewDemoStorage.directoryURL,
            defaults: ReviewDemoStorage.defaults, seedsReviewedVenue: reviewedVenuePostsAreCurrent, isCurrent: {
                hasNoActiveIdentity && requestedNamespace(arguments: ProcessInfo.processInfo.arguments,
                    environment: ProcessInfo.processInfo.environment) == namespace
            })
    }()

    nonisolated static let captureText = "1. Harbor Oven Pizza\nLos Angeles\n2. Fixture Tea House\nLos Angeles"
    let namespace: UUID
    let directoryURL: URL
    let defaults: UserDefaults
    let ownerSubject: String
    let sessionGeneration = 0
    let mapViewModel: MapViewModel
    let dependencies: LivePlanningDependencies
    private let discoveryBackend: LiveReviewDeniedBackend
    let initializationError: String?
    private let current: @MainActor () -> Bool
    var isCurrent: Bool { initializationError == nil && current() }

    /// Explicit dependencies let native tests use their own temporary namespace; no singleton is reset.
    init(namespace: UUID, directoryURL: URL, defaults: UserDefaults, seedsReviewedVenue: Bool = false,
         isCurrent: @escaping @MainActor () -> Bool) {
        self.namespace = namespace; self.directoryURL = directoryURL; self.defaults = defaults
        let owner = "ui-review:\(namespace.uuidString.lowercased())"
        self.ownerSubject = owner
        self.current = isCurrent
        let vault = SaveLocalVaultService(overrideVaultURL: directoryURL.appendingPathComponent("save-memory-records.json"))
        let pending = PendingPlaceImportService(overrideContainerURL: directoryURL)
        let correction = SavePlaceCorrectionEventStore(overrideURL: directoryURL.appendingPathComponent("save-place-correction-events.json"))
        let google = LiveReviewDeniedGoogle()
        let unavailableService = SupabaseService(apiBaseURL: nil)
        let analysis = SocialLinkReviewCandidateService(googlePlacesService: google,
            publicSourceSearchService: LiveReviewDeniedPublicSearch(), captionVenueExtractor: nil,
            socialSemanticAnalyzer: LiveReviewDeniedSemanticAnalysis())
        var seedFailure: String?
        do {
            if seedsReviewedVenue {
                var venue = Self.reviewedVenue
                if ProcessInfo.processInfo.environment["SAVE_UI_TEST_UNVISITED_GALLERY"] == "1" {
                    venue.status = .wantToGo
                }
                if try !vault.confirmedPlaces().contains(where: { $0.id == venue.id }) {
                    _ = try vault.saveConfirmedPlace(venue)
                }
                if ProcessInfo.processInfo.environment["SAVE_UI_TEST_MEMORY_WALK"] == "1" {
                    for index in 1...5 {
                        let memory = Place(id: UUID(uuidString: "C77AF9C1-064A-45D0-833D-E0C809C1F02\(index)")!,
                            name: "Walk Fixture \(index)", address: "\(index) Offline St",
                            latitude: 25 + Double(index) * 0.01, longitude: 121,
                            googlePlaceId: nil, category: .food, status: .visited, rating: nil,
                            note: nil, sourceUrl: nil, sourcePlatform: .other, sourceImageUrl: nil,
                            extractedDishes: nil, priceRange: nil, recommender: nil, googleRating: nil,
                            googlePriceLevel: nil, openingHours: nil, createdAt: Date(timeIntervalSince1970: Double(index + 1)))
                        _ = try vault.saveConfirmedPlace(memory)
                    }
                }
            }
            if ProcessInfo.processInfo.environment["SAVE_UI_TEST_GALLERY_COLLECTION"] == "1" {
                for (index, photo) in LiveBundledBusinessPhoto.catalog.enumerated() {
                    let place = Place(
                        id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!,
                        name: photo.name, address: photo.streetAddress,
                        latitude: photo.point[1], longitude: photo.point[0], googlePlaceId: nil,
                        category: photo.name == "富邦美術館" ? .attraction : .food, status: index.isMultiple(of: 2) ? .visited : .wantToGo,
                        rating: nil, note: ProcessInfo.processInfo.environment["SAVE_UI_TEST_GALLERY_NOTE"],
                        sourceUrl: nil, sourcePlatform: .other,
                        coordinateSystem: .wgs84, providerPlaceId: photo.id,
                        sourceImageUrl: nil, extractedDishes: nil, priceRange: nil,
                        recommender: nil, googleRating: nil, googlePriceLevel: nil,
                        openingHours: nil, createdAt: Date(timeIntervalSince1970: Double(100 - index)))
                    _ = try vault.saveConfirmedPlace(place)
                }
            }
            let existing = try vault.reviewCandidates()
            if !existing.contains(where: { $0.name == "Earlier fixture clue" }) {
                _ = try vault.saveReviewCandidate(PendingReviewCandidate(candidateName: "Earlier fixture clue", address: "",
                    category: "other", sourceURL: nil, sourceText: nil, evidence: ["Synthetic older clue"],
                    confidence: 0, missingInfo: ["Exact place", "User confirmation"],
                    savedAt: Date(timeIntervalSince1970: 1), isSourceOnly: true))
            }
        } catch { seedFailure = "The isolated review fixture could not be prepared." }
        self.initializationError = seedFailure
        self.mapViewModel = MapViewModel(supabaseService: unavailableService, mapCandidateUserIDProvider: { nil },
            pendingImportService: pending, mapCandidateDistanceLocationProvider: { nil }, googlePlacesService: google,
            socialLinkReviewCandidateService: analysis, saveLocalVaultService: vault, correctionEventStore: correction,
            correctionLearningEnabled: false, mapCandidateSearchService: LiveReviewMapResults(),
            collaborativeListStore: SaveCollaborativeListStore(defaults: defaults),
            referralHandoffStore: SaveReferralHandoffStore(defaults: defaults), relatedPlaceSourcesService: unavailableService,
            entitlementResolvedProvider: { false }, usesRemotePersistence: false)
        let denied = LiveReviewDeniedBackend(servesReviewedVenue: seedsReviewedVenue)
        self.discoveryBackend = denied
        var dependencies = LivePlanningDependencies(
            outing: LiveOutingModel(ownerSubject: owner, sessionGeneration: 0, backend: denied, sessionIsCurrent: isCurrent),
            plan: LiveRoutePlan(ownerSubject: owner, sessionGeneration: 0,
                makeDirections: { _ in LiveReviewDeniedDirections() }, sessionIsCurrent: isCurrent),
            discovery: LivePublicDiscoveryModel(backend: denied, sessionIsCurrent: isCurrent), sessionIsCurrent: isCurrent)
        if ProcessInfo.processInfo.arguments.contains("--uitest-map-search") {
            dependencies.mapSearch = LiveMapSearchModel { text, _ in
                if text == "Unavailable" { throw URLError(.notConnectedToInternet) }
                if text == "No matches" { return [] }
                let item = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 25.04, longitude: 121.54)))
                item.name = "Search Fixture Café"
                return LiveMapPlace.search(item).map { [$0] } ?? []
            }
        }
        if ProcessInfo.processInfo.environment["SAVE_UI_TEST_FRIENDS"] == "1" {
            dependencies.friendPosts = OfflineFriendPosts()
            dependencies.friendOverlayDefaults = defaults
            let stub = OfflineFriendAlerts()
            let alerts = SaveNearbyWakeupManager(userDefaults: defaults, stateStore: InMemorySaveNearbyWakeupStateStore(),
                monitor: stub, notificationScheduler: stub, friendOwner: { owner }, friendSource: { _ in [stub.point] },
                requestFriendLocation: {}, locationAuthorizationStatusProvider: { .authorizedAlways })
            dependencies.friendReminders = alerts
            if ProcessInfo.processInfo.environment["SAVE_UI_TEST_FRIEND_ALERT"] == "1" {
                Task {
                    await alerts.setFriendReminders(true, owner: owner)
                    if let id = stub.point.geoPoint(owner: owner)?.placeID {
                        _ = await alerts.processRegionEntry(regionIdentifier: SaveNearbyWakeupPolicy.friendPrefix + id.uuidString)
                        if let alert = stub.content { alerts.handleNotificationTap(userInfo: alert.payload.userInfo) }
                    }
                }
            }
        }
        self.dependencies = dependencies
    }

    func makeVenueDiscovery() -> LivePublicDiscoveryModel {
        LivePublicDiscoveryModel(backend: discoveryBackend, sessionIsCurrent: { [weak self] in
            self?.isCurrent == true && Self.reviewedVenuePostsAreCurrent
        })
    }

    static func googleMatch(for key: LivePublicDiscoveryVenueKey?,
                            place: LivePublicDiscoveryPlace) -> LivePublicDiscoveryGoogleMatch? {
        guard let key, key.provider == "google_places" else { return nil }
        return LivePublicDiscoveryGoogleMatch(googlePlaceID: key.id, provider: place.provider,
                                              providerPlaceID: place.providerPlaceID)
    }

    static let reviewedVenue: Place = {
        var place = Place(id: UUID(uuidString: "C77AF9C1-064A-45D0-833D-E0C809C1F013")!,
        name: "Café Fixture", address: "2 Fixture St", latitude: 25.0354, longitude: 121.5620,
        googlePlaceId: "ChIJFixtureCafe", category: .food, status: .visited, rating: nil,
        note: nil, sourceUrl: nil, sourcePlatform: .other, coordinateSystem: .wgs84, locationProvider: .googlePlaces,
        sourceImageUrl: ProcessInfo.processInfo.environment["SAVE_UI_TEST_SOURCE_COVER"] == "1"
            ? "https://images.example.invalid/redacted-post-screenshot.jpg" : nil, extractedDishes: nil, priceRange: nil, recommender: nil, googleRating: nil,
        googlePriceLevel: nil, openingHours: nil, createdAt: Date(timeIntervalSince1970: 1))
        // Real licensed branch photo, isolated synthetic account; no paid lookup.
        if ProcessInfo.processInfo.environment["SAVE_UI_TEST_BUSINESS_COVER"] == "1" {
            place.name = "福州世祖胡椒餅"
            place.address = "台北市松山區饒河街"
            place.latitude = 25.0509974
            place.longitude = 121.5774695
            place.googlePlaceId = nil
            place.locationProvider = nil
            place.providerPlaceId = "poi/node/7175344617"
        }
        if ProcessInfo.processInfo.environment["SAVE_UI_TEST_PUBLIC_PREVIEW"] == "1" {
            place.name = "鼎泰豐 101店"
            place.address = "台北市信義區市府路45號B1"
            place.latitude = 25.0333371; place.longitude = 121.5646596
            place.googlePlaceId = nil; place.locationProvider = .appleMaps
            place.providerPlaceId = "H2710I3F996BBB24D53"
        }
        return place
    }()
}

/// SaveApp selects this before its ordinary auth/handoff modifiers. No auth gate method is invoked.
@MainActor
struct LivePlanningReviewFixtureRoot: View {
    @ObservedObject private var auth = PrivyAuthService.shared

    var body: some View {
        Group {
            if LivePlanningReviewFixture.isRequested && LivePlanningReviewFixture.hasNoActiveIdentity {
                let fixture = LivePlanningReviewFixture.shared
                if fixture.isCurrent {
                    if ProcessInfo.processInfo.arguments.contains("--uitest-share-five") {
                        LiveShareFiveFixture()
                    } else if ProcessInfo.processInfo.arguments.contains("--uitest-native-creator-sources"),
                       ProcessInfo.processInfo.environment["SAVE_LIVE_APPLE_PLACE_PROBE"] == "1" {
                        LiveNativeCreatorSourceProbe(defaults: fixture.defaults)
                    } else { LivePlanningReviewFixtureContent(fixture: fixture) }
                }
                else { unavailable }
            } else { unavailable }
        }
    }

    private var unavailable: some View {
        Text("Synthetic review fixture unavailable. Use the exact isolated offline test flags.")
            .padding().accessibilityIdentifier("live.fixture.unavailable")
    }
}

/// Uses the production picker and commit state; only the writer is synthetic.
/// Never reads credentials, calls analysis, or writes a real account's queues.
@MainActor
private struct LiveShareFiveFixture: View {
    @State private var selection = SharePlaceSelection(candidates: (0..<5).map { index in
        ShareAnalysisCandidate(name: "Fixture 店家 \(index + 1)", address: "台北市測試路 \(index + 1) 號",
            latitude: index < 3 ? 25.03 : nil, longitude: index < 3 ? 121.56 : nil,
            placeId: index < 3 ? "fixture-\(index)" : nil,
            evidence: ["Map identity: \(index < 3 ? "matched" : "unverified")"],
            confidence: 0.8, missingInfo: index < 3 ? [] : ["Verified coordinates"])
    }, sourceURL: "https://www.threads.com/@fixture/post/FivePlaces")
    @State private var error: String?
    @State private var failedOnce = false
    @State private var written: Set<Int> = []
    var body: some View {
        SharePlaceSelectionView(selection: $selection, error: error) {
            var updated = selection
            do {
                try updated.addSelected { row, url in
                    precondition(url == "https://www.threads.com/@fixture/post/FivePlaces")
                    if ProcessInfo.processInfo.arguments.contains("--uitest-share-partial-failure"),
                       row.id == 2, !failedOnce {
                        failedOnce = true
                        throw CocoaError(.fileWriteUnknown)
                    }
                    precondition(written.insert(row.id).inserted, "Duplicate handoff")
                }
                error = nil
            } catch { self.error = "Synthetic write failed; retry remaining places." }
            selection = updated
        }
    }
}

/// Explicit simulator-only public lookup. Auth/backend remain isolated; saves and
/// navigation are disabled, and original links are intercepted for URL assertions.
@MainActor
private struct LiveNativeCreatorSourceProbe: View {
    let defaults: UserDefaults
    @State private var pin: LiveMapPlace?
    @State private var error: String?
    @State private var openedURL = ""
    var body: some View {
        Group {
            if let pin {
                LivePlaceDetail(pin: pin, isSaving: false, saveError: nil,
                    onSave: nil, onDirections: {}, onAddToOuting: nil,
                    canAddToOuting: false, onClose: {})
                    .environment(\.openURL, OpenURLAction { openedURL = $0.absoluteString; return .handled })
            } else if let error { Text(error).accessibilityIdentifier("probe.lookupError") }
            else { ProgressView("Reading public native place…") }
        }
        .environment(\.appLanguageSettings, AppLanguageSettings(userDefaults: defaults, preferredLanguages: { ["zh-Hant"] }))
        .preferredColorScheme(.light)
        .overlay(alignment: .bottom) {
            Text(openedURL).font(.caption2).lineLimit(1).accessibilityIdentifier("probe.openedURL")
        }
        .task {
            guard pin == nil else { return }
            guard #available(iOS 18.0, *) else { error = "Native identifier unavailable"; return }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = "十一香"
            request.region = MKCoordinateRegion(center: .init(latitude: 24.993245, longitude: 121.541764),
                                                 latitudinalMeters: 10000, longitudinalMeters: 10000)
            request.resultTypes = .pointOfInterest
            let search = MKLocalSearch(request: request)
            defer { search.cancel() }
            do {
                let result = try await search.start()
                guard let item = result.mapItems.first(where: { $0.identifier?.rawValue == "H2710I3F98C5753DCAB" }),
                      let projection = LiveMapPlace.search(item) else { error = "Live Jingmei result missing"; return }
                pin = projection
            } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor
private struct LivePlanningReviewFixtureContent: View {
    // Exercise the real views without requesting OS permissions or changing the user's settings.
    private enum Permission: String, Identifiable {
        case nearby, location
        var id: Self { self }
    }
    @State private var permission = ProcessInfo.processInfo.environment["SAVE_UI_TEST_PERMISSION"].flatMap(Permission.init(rawValue:))
    @State private var captureDraft = ""

    let fixture: LivePlanningReviewFixture
    private let language: AppLanguageSettings
    private let colorScheme: ColorScheme?

    init(fixture: LivePlanningReviewFixture) {
        self.fixture = fixture
        let language = AppLanguageSettings(userDefaults: fixture.defaults, preferredLanguages: { ["en"] })
        let rawTestLanguage = ProcessInfo.processInfo.environment["SAVE_UI_TEST_LANGUAGE"] ?? ""
        language.preference = AppLanguagePreference(rawValue: rawTestLanguage) ?? .english
        self.language = language
        let arguments = ProcessInfo.processInfo.arguments
        self.colorScheme = arguments.contains("--uitest-force-dark") ? .dark
            : arguments.contains("--uitest-force-light") ? .light : nil
    }

    var body: some View {
        ContentView(pendingOnboardingClue: $captureDraft, storageScope: .livePlanningReviewFixture)
            .environmentObject(PrivyAuthService.shared)
            .environment(\.appLanguageSettings, language).environment(\.locale, Locale(identifier: language.language.rawValue))
            .preferredColorScheme(colorScheme)
            .sheet(item: $permission) { kind in
                let close: () -> Void = { permission = nil }
                switch kind {
                case .nearby:
                    NearbyReminderPermissionSheet(language: language.language, enable: close, decline: close)
                case .location:
                    LiveMapLocationControl.permissionSheet(language: language, openSettings: close, cancel: close)
                }
            }
    }
}

private struct LiveReviewDeniedGoogle: GooglePlacesServiceProtocol {
    func searchPlace(query: String, near: CLLocationCoordinate2D?) async throws -> [GooglePlaceMatch] { throw URLError(.notConnectedToInternet) }
    func getPlaceDetails(placeId: String) async throws -> GooglePlaceDetails { throw URLError(.notConnectedToInternet) }
    func photoURL(reference: String, maxWidth: Int) -> URL? { nil }
}

private struct LiveReviewDeniedPublicSearch: PublicSourceSearchServiceProtocol {
    func search(query: String) async throws -> [PublicSourceSearchResult] { throw URLError(.notConnectedToInternet) }
}

private struct LiveReviewDeniedSemanticAnalysis: SocialSemanticAnalyzing {
    func analyze(caption: String, ocrText: String?) async -> SocialSemanticResult {
        SocialSemanticResult(status: "analysis_pending", venues: [], reason: "Synthetic fixture excludes remote analysis")
    }
}

private struct LiveReviewMapResults: MapCandidateSearchServiceProtocol {
    func searchCandidates(near coordinate: CLLocationCoordinate2D, span: MKCoordinateSpan,
                          excluding savedPlaces: [Place], categories: Set<PlaceCategory>) async -> [SaveMapCandidate] { [] }
    func searchCandidates(matching query: String, near coordinate: CLLocationCoordinate2D?,
                          span: MKCoordinateSpan?, excluding savedPlaces: [Place]) async -> [SaveMapCandidate] {
        guard query.contains("Harbor Oven Pizza") else { return [] }
        return [SaveMapCandidate(id: "review-map-result-fixture", title: "Harbor Oven Pizza — corrected branch",
            subtitle: "1 Fixture Road, Los Angeles", latitude: 33.741, longitude: -118.281,
            category: .food, evidence: ["Synthetic map-search result"])]
    }
}

@MainActor
private final class OfflineFriendAlerts: SaveGeofenceRegionMonitoring, SaveWakeupNotificationScheduling {
    let point = SaveFriendReminderPoint(latitude: 25.039, longitude: 121.54, google_place_id: "ChIJCoffee")
    var content: SaveNearbyWakeupNotificationContent?
    var monitoredRegions: Set<CLRegion> = []
    let isCircularRegionMonitoringAvailable = true
    let lastKnownLocation: CLLocation? = CLLocation(latitude: 25.039, longitude: 121.54)
    func startMonitoring(for region: CLRegion) { monitoredRegions.insert(region) }
    func stopMonitoring(for region: CLRegion) { monitoredRegions.remove(region) }
    func startMonitoringSignificantLocationChanges() {}
    func stopMonitoringSignificantLocationChanges() {}
    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization() async -> Bool { true }
    func schedule(_ content: SaveNearbyWakeupNotificationContent) async throws { self.content = content }
}

/// Synthetic follower posts exist only inside the isolated review fixture.
@MainActor
private final class OfflineFriendPosts: LiveFriendPostsAPI {
    private var published: SharedPlacePost?

    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage {
        guard !mine else { throw URLError(.unsupportedURL) }
        let a = makePost(1, "米亞", "小巷咖啡", .visited, true, "靠窗的位子很安靜。")
        let b = makePost(2, "阿凱", "小巷咖啡", .wantToGo, false, "想試手沖。")
        let c = makePost(3, "阿凱", "午後書店", .visited, false, "樓上有二手書。")
        return cursor == nil ? .init(items: [a], nextCursor: "second") : .init(items: [b, c], nextCursor: nil)
    }

    func fetchSharedPost(id: UUID) async throws -> SharedPlacePost {
        guard let published, published.id == id else { throw SupabaseError.apiError(404, "No share") }
        return published
    }

    func putSharedPost(id: UUID, draft: SharedPostDraft) async throws -> SharedPlacePost {
        let post = makePost(4, "我", "測試", draft.status, draft.recommended, draft.caption, id: id)
        published = post
        return post
    }

    func withdrawSharedPost(id: UUID) async throws { published = nil }
    func saveSharedPost(id: UUID) async throws -> Place { throw URLError(.notConnectedToInternet) }

    private func makePost(_ n: Int, _ author: String, _ name: String, _ status: PlaceStatus,
                          _ recommended: Bool, _ caption: String, id: UUID? = nil) -> SharedPlacePost {
        SharedPlacePost(id: id ?? UUID(uuidString: "12345678-1234-4000-8000-00000000000\(n)")!,
                        name: name, address: "台北市大安區", latitude: n == 3 ? 25.041 : 25.039,
                        longitude: n == 3 ? 121.541 : 121.54, google_place_id: n == 3 ? "ChIJBook" : "ChIJCoffee",
                        coordinate_system: .wgs84, category: n == 3 ? "shopping" : "cafe",
                        status: status, stars: nil, caption: caption, shared_at: "2026-12-12T00:00:00Z",
                        author_id: author, author_name: author, author_handle: nil, author_avatar_url: nil,
                        visible_to_followers: true, recommended: recommended)
    }
}

@MainActor
private final class LiveReviewDeniedBackend: LiveOutingBackend, LivePublicDiscoveryBackend {
    private let servesReviewedVenue: Bool

    init(servesReviewedVenue: Bool = false) { self.servesReviewedVenue = servesReviewedVenue }

    var isConfigured: Bool { false }
    func fetchCollaborativeListRows() async throws -> [SaveCollaborativeListServerRow] { throw URLError(.notConnectedToInternet) }
    func fetchListMembers(listID: UUID) async throws -> [SaveListMemberRow] { throw URLError(.notConnectedToInternet) }
    func fetchSharedPosts(mine: Bool, filter: SharedPostFilter, cursor: String?) async throws -> SharedPlacePostsPage { throw URLError(.notConnectedToInternet) }
    func createCollaborativeListRow(id: UUID, title: String, note: String?) async throws { throw URLError(.notConnectedToInternet) }
    func joinCollaborativeList(code: String) async throws -> SaveCollaborativeListServerRow { throw URLError(.notConnectedToInternet) }
    func createListShareCode(listID: UUID, role: SaveListRole) async throws -> (code: String, url: URL) { throw URLError(.notConnectedToInternet) }
    func addCollaborativeListItem(listID: UUID, payload: SaveListItem) async throws { throw URLError(.notConnectedToInternet) }
    func fetchPublicDiscovery(viewport: LivePublicDiscoveryViewport, cursor: String?) async throws -> LivePublicDiscoveryPage {
        try await fetchPublicDiscovery(viewport: viewport, cursor: cursor, venue: nil)
    }

    func fetchPublicDiscovery(viewport: LivePublicDiscoveryViewport, cursor: String?,
                              venue: LivePublicDiscoveryVenueKey?) async throws -> LivePublicDiscoveryPage {
        guard servesReviewedVenue, LivePlanningReviewFixture.reviewedVenuePostsAreCurrent, cursor == nil else {
            throw URLError(.notConnectedToInternet)
        }
        let fixture = LivePlanningReviewFixture.reviewedVenue
        let place = LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "FixtureCafe",
            name: fixture.name, address: fixture.address, latitude: fixture.latitude, longitude: fixture.longitude,
            coordinateSystem: "WGS84", category: fixture.category.rawValue)
        let other = LivePublicDiscoveryPlace(provider: "apple_maps", providerPlaceID: "FixtureOther",
            name: "Neighbor Fixture", address: "2 Fixture St, 2F", latitude: place.latitude, longitude: place.longitude,
            coordinateSystem: "WGS84", category: place.category)
        let now = Date()
        let date = ISO8601DateFormatter()
        let verifiedAt = date.string(from: now)
        let publishedAt = date.string(from: now.addingTimeInterval(-86_400))
        func post(_ platform: String, _ handle: String, _ id: String, _ path: String,
                  place: LivePublicDiscoveryPlace, rank: Int?, dated: Bool) -> LivePublicDiscoveryPost {
            LivePublicDiscoveryPost(id: "\(platform):\(id)", platform: platform, sourceURL: path,
                authorName: nil, authorHandle: handle, title: "", publishedAt: dated ? publishedAt : nil,
                verifiedAt: verifiedAt, visibility: "public", locationEvidence: "reviewed_match", cover: nil,
                place: place, highlightRank: rank)
        }
        let originals = [
            post("instagram", "grandhyatttpe", "DEzpGLmtFWf", "https://www.instagram.com/p/DEzpGLmtFWf/",
                 place: place, rank: 1, dated: true),
            post("threads", "makan.tw.food", "DeZTko_k3-V", "https://www.threads.com/@makan.tw.food/post/DeZTko_k3-V",
                 place: place, rank: 2, dated: true),
            post("threads", "fixture_source", "FixtureUnlistedSavvyA", "https://www.threads.com/@fixture_source/post/FixtureUnlistedSavvyA",
                 place: place, rank: 3, dated: false),
            post("threads", "fixture_source", "FixtureUnlistedSavvyB", "https://www.threads.com/@fixture_source/post/FixtureUnlistedSavvyB",
                 place: place, rank: nil, dated: false)
        ]
        let exactSavedKey = LivePublicDiscoveryVenueKey(savedPlace: fixture)
        let matched = venue != nil && venue == exactSavedKey
        let map = originals + [
            post("threads", "fixture_neighbor", "FixtureUnlistedSavvyC", "https://www.threads.com/@fixture_neighbor/post/FixtureUnlistedSavvyC",
                 place: other, rank: nil, dated: false)
        ]
        let posts = (venue == nil ? map : (matched ? originals : [])).filter {
            viewport.contains(latitude: $0.place.latitude, longitude: $0.place.longitude)
        }
        return LivePublicDiscoveryPage(schemaVersion: 1, indexRevision: String(repeating: "d", count: 64),
            generatedAt: verifiedAt, expiresAt: date.string(from: now.addingTimeInterval(300)),
            coverage: [.init(platform: "instagram", status: "connected", indexedPostCount: 1),
                       .init(platform: "threads", status: "connected", indexedPostCount: 4),
                       .init(platform: "xiaohongshu", status: "not_connected", indexedPostCount: 0)],
            posts: posts, nextCursor: nil, googlePlaceMatch: matched ? LivePlanningReviewFixture.googleMatch(for: venue, place: place) : nil)
    }
}

@MainActor
private final class LiveReviewDeniedDirections: LiveWalkingDirections {
    func route() async throws -> MKRoute { throw MKError(.directionsNotFound) }
    func cancel() {}
}
#endif
