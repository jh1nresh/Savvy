#if SAVVY_MAIN_APP
import SwiftUI
import MapKit
import UIKit

/// Runtime boundaries can be replaced by isolated simulator fixtures without
/// changing authentication or reimplementing the root's presentation flow.
@MainActor
struct LivePlanningDependencies {
    let outing: LiveOutingModel
    let plan: LiveRoutePlan
    let discovery: LivePublicDiscoveryModel
    let sessionIsCurrent: @MainActor () -> Bool
    var friendPosts: (any LiveFriendPostsAPI)? = nil
    var friendOverlayDefaults: UserDefaults? = nil
    var friendReminders: SaveNearbyWakeupManager? = nil
    var mapSearch: LiveMapSearchModel? = nil
    var consensusStore: CanonicalSocialConsensusStore? = nil
}

enum LiveJourneySubmode: String, Equatable, CaseIterable {
    case mosey
    case trips
}

/// Single source of truth for first-ask AI consent presentation & one-shot resume.
/// Deriving presentation directly from `pending?.presenter` prevents stale sheets,
/// cross-presenter collisions, and duplicate resumes on rapid double-taps.
struct UnifiedAIConsentGate: Equatable {
    enum Presenter: Equatable, CaseIterable {
        case map
        case search
    }

    struct PendingRequest: Equatable {
        let presenter: Presenter
        let query: String
        let resetConversation: Bool
        let cityContext: LiveCityFilter?
    }

    private(set) var pending: PendingRequest?
    private(set) var deferredMapResume: PendingRequest?

    func isPresented(for presenter: Presenter) -> Bool {
        pending?.presenter == presenter
    }

    @discardableResult
    mutating func enqueue(
        rawQuery: String,
        presenter: Presenter,
        resetConversation: Bool = false,
        cityContext: LiveCityFilter? = nil
    ) -> Bool {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        deferredMapResume = nil
        pending = PendingRequest(
            presenter: presenter,
            query: trimmed,
            resetConversation: resetConversation,
            cityContext: cityContext
        )
        return true
    }

    mutating func setPresented(_ presented: Bool, for presenter: Presenter) {
        if !presented, pending?.presenter == presenter {
            pending = nil
            if presenter == .map {
                deferredMapResume = nil
            }
        }
    }

    mutating func dismiss(for presenter: Presenter) {
        if pending?.presenter == presenter {
            pending = nil
        }
        if presenter == .map {
            deferredMapResume = nil
        }
    }

    mutating func syncActivePresenter(_ presenter: Presenter) {
        if let pending, pending.presenter != presenter {
            self.pending = nil
        }
        if presenter != .map {
            deferredMapResume = nil
        }
    }

    mutating func consumeOnAgree(
        activePresenter: Presenter,
        sessionIsCurrent: Bool,
        hasConsented: Bool
    ) -> PendingRequest? {
        guard let request = pending else { return nil }
        pending = nil
        guard sessionIsCurrent, hasConsented, request.presenter == activePresenter else {
            return nil
        }
        return request
    }

    /// Search swaps consent in-place so it resumes immediately; Map presents a UIKit
    /// `.sheet`, so resuming waits for `onDismiss` to avoid sheet-to-alert collisions.
    mutating func agree(
        activePresenter: Presenter,
        sessionIsCurrent: Bool,
        hasConsented: Bool
    ) -> PendingRequest? {
        guard let request = consumeOnAgree(
            activePresenter: activePresenter,
            sessionIsCurrent: sessionIsCurrent,
            hasConsented: hasConsented
        ) else { return nil }
        if request.presenter == .map {
            deferredMapResume = request
            return nil
        }
        return request
    }

    mutating func consumeDeferredMapResume(
        activePresenter: Presenter,
        sessionIsCurrent: Bool,
        hasConsented: Bool
    ) -> PendingRequest? {
        guard let request = deferredMapResume else { return nil }
        deferredMapResume = nil
        guard sessionIsCurrent, hasConsented, activePresenter == .map else {
            return nil
        }
        return request
    }

    mutating func clearDeferredMapResume() {
        deferredMapResume = nil
    }

    mutating func clear() {
        pending = nil
        deferredMapResume = nil
    }
}

/// A child of the existing verified account root. The parent owns loading and persistence.
@MainActor
struct LivePlanningMapRoot: View {
    @ObservedObject var mapVM: MapViewModel
    @ObservedObject private var authService = PrivyAuthService.shared
    let ownerSubject: String
    let sessionGeneration: Int
    let onOpenAccount: () -> Void
    let onSignOut: (() -> Void)?
    let onCapture: () -> Void
    let onSavedAdd: () -> Void
    let savedAddDock: AnyView?
    let onDismissSavedAdd: () -> Void
    @State private var savedAddLocked = false
    let onCaptureLink: ((String) -> Void)?
    let onCapturePhoto: (() -> Void)?
    let onCaptureEmptyPaste: (() -> Void)?
    private let tripStore: TripPackStore?
    private let usesCustomDependencies: Bool
    private let usesCanonicalConsensusDiscovery: Bool
    private let currentSession: @MainActor () -> Bool
    @StateObject private var outing: LiveOutingModel
    @StateObject private var friendFeed: LiveFriendMapFeed
    @StateObject private var friendsTabFeed: LiveFriendMapFeed
    private let friendReminders: SaveNearbyWakeupManager?
    @State private var showingFriendAlert = false
    @State private var friendPanel: LiveFriendPanel?
    @State private var friendSheet: LiveFriendSheet?
    @State private var pendingFriendPin: LiveMapPlace?
    @State private var pendingMapFriendPin: LiveMapPlace?
    @State private var friendsTabFilter: LiveFriendsTabFilter = .recommended
    @State private var friendsTabSelectedAuthorID: String? = nil
    @State private var myReferralURL: URL?
    @State private var dismissedFriendEmptyCard = false
    @State private var friendsInitialCheckComplete = false
    @StateObject private var plan: LiveRoutePlan
    @StateObject private var microRoutePlan: LiveRoutePlan
    @StateObject private var discovery: LivePublicDiscoveryModel
    @ObservedObject private var consensusStore: CanonicalSocialConsensusStore
    @State private var destination = DemoDestination.saved
    @State private var previousRootDestination = DemoDestination.saved
    @State private var savedCategory: PlaceCategory? = nil
    @State private var cityFilter: LiveCityFilter = .all
    @State private var statusFilter: PlaceStatus? = nil
    @State private var exploreState = LiveExploreSourceState()
    @State private var mapQuickScope: LiveMapQuickScope = .all
    @State private var savedQuery = ""
    @State private var savedSearchVisible = false
    @State private var moseyQuery = ""
    @State private var moseySearchVisible = false
    @State private var tripsQuery = ""
    @State private var tripsSearchVisible = false
    @State private var moseySegment: LiveMemorySegment = .timeline
    @State private var moseySelectedBadgeID: String? = nil
    @State private var bottomDockMode: LiveDockExpandMode = .collapsed
    @State private var savedToolsPage: LiveSavedV2ToolsUpwardSheet.Page = .overview
    @State private var journeySubmode: LiveJourneySubmode = .mosey
    @Namespace private var journeySubmodeNS
    @State private var settingsEarExpanded = false
    @State private var unifiedSearchQuery = ""
    @State private var unifiedAIState: LiveUnifiedSearchAIState = .idle
    @State private var unifiedChatTurns: [LiveUnifiedSearchChatTurn] = []
    @State private var unifiedChatCityContext: LiveCityFilter = .all
    @State private var savedChatThreads: [SavvyAIChatThreadRecord] = []
    @State private var activeUnifiedChatThreadID: UUID? = nil
    @State private var isShowingChatHistoryList = false
    @State private var isUnifiedAIChatExpanded = false
    @State private var isUnifiedAISheetPresented = false
    @State private var pendingUnifiedPlace: Place? = nil
    @State private var pendingUnifiedCaptureURL: String? = nil
    @State private var pendingUnifiedCityPlanner: LiveCityFilter? = nil
    @State private var pendingUnifiedPaywallLimit: Int? = nil
    @State private var unifiedAITask: Task<Void, Never>? = nil
    @State private var dockRecentlySavedCelebration = false
    @State private var dockCelebrationTask: Task<Void, Never>? = nil
    @FocusState private var unifiedSearchFocused: Bool
    @Namespace private var tabIndicatorNS
    @State private var moseyShowCheckInSheet = false
    @State private var moseyQuickCheckingInPlaceID: UUID? = nil
    @State private var moseyQuickCheckInError: String? = nil
    @State private var moseyVisitDatesVersion = 0
    @State private var tripsAICity: LiveCityFilter? = nil
    @State private var tripsAIDays: Int = 2
    @State private var tripsAIPacing: LiveTripAIPacing = .foodie
    @State private var tripsLaunchPlan: LiveTripDayPlanLaunch? = nil
    @State private var pendingTripsLaunchPlace: Place? = nil
    @State private var pendingTripsLaunchCaptureURL: String? = nil
    @AccessibilityFocusState private var focusedDestination: DemoDestination?
    @State private var hasOpenedMap = false
    @State private var appliedWeatherArea: PocketCityForecast.Area?
    @State private var mapForecast: PocketCityForecast.Result?
    @State private var reviewInboxPresented = false
    @State private var starterBundlePresented = false
    @State private var pendingReviewCandidateID: UUID?
    @State private var pendingOpenCaptureFromInbox = false
    @State private var assistantPresented = false
    @State private var pendingAssistantPlaceID: UUID?
    @State private var pendingOpenCaptureFromAssistant = false
    @State private var pendingCaptureLinkFromAssistant: String?
    @State private var discoveryReload = 0
    @State private var camera = MapCameraPosition.region(MKCoordinateRegion(
        center: .init(latitude: 25.04, longitude: 121.54), span: .init(latitudeDelta: 0.07, longitudeDelta: 0.07)))
    @State private var searchRegion = MKCoordinateRegion(center: .init(latitude: 25.04, longitude: 121.54),
                                                       span: .init(latitudeDelta: 0.07, longitudeDelta: 0.07))
    @State private var friendsVisitedOnly = false
    @State private var showsHeatZones = LiveMapHeatZoneEngine.defaultEnabled
    @State private var activeMapFieldFilters: Set<LiveMapFieldFilter> = []
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pickedFromMapCenter = false
    @State private var openNearbyPicker: LiveOpenNearbyPickerState? = nil
    @State private var microRouteDraft: LiveMicroRouteDraft? = nil
    @State private var microRouteSessionID: UUID? = nil
    @State private var microRouteEmptyPromptVisible = false
    @State private var microRouteTask: Task<Void, Never>? = nil
    @State private var pendingUnifiedMapAction: PendingUnifiedMapAction? = nil
    @State private var searchPresented = false
    @StateObject private var mapSearch = LiveMapSearchModel()
    @State private var searchDetent: PresentationDetent = .medium
    @State private var pendingSearchSelection: LiveMapPlace?
    @State private var selected: LiveMapPlace?
    @State private var showSignOutConfirmation = false
    @State private var pendingGuideDestination: LivePublicGuideDestination?
    @State private var guideListToOpen: UUID?
    @State private var savingPinID: String?
    @State private var saveError: String?
    @State private var saveOperation: Task<Void, Never>?
    @State private var isImportingStarterPack = false
    @State private var starterPackTask: Task<Void, Never>?
    @State private var searchPin: LiveMapPlace?
    @State private var selectedStops: [String] = []
    @State private var stopSelectionListID: UUID?
    @State private var isMounted = false
    @State private var planOperation: Task<Void, Never>?
    @State private var lifecycleRevision: UInt64 = 0
    @State private var guideAccess = LiveGuideAccess()
    @State private var teamPresented = false
    @State private var showProPaywall = false
    @State private var paywallTrigger: SavvyPaywallTrigger = .passport
    @State private var pendingProPaywallTrigger: SavvyPaywallTrigger? = nil
    @State private var aiConsentStore = SaveAIConsentStore.shared
    @State private var unifiedAIConsentGate = UnifiedAIConsentGate()
    @State private var pendingUnifiedNearbyQuery: LiveAssistantSubmission?
    @State private var newListTitle = ""
    @State private var joinCode = ""
    @State private var isCloningCollaborativeList = false
    @State private var collaborativeCloneFeedback: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.scenePhase) private var scenePhase

    init(mapVM: MapViewModel, ownerSubject: String, sessionGeneration: Int,
         onOpenAccount: @escaping () -> Void,
         onSignOut: (() -> Void)? = nil,
         onCapture: @escaping () -> Void,
         onSavedAdd: (() -> Void)? = nil,
         savedAddDock: AnyView? = nil,
         onDismissSavedAdd: @escaping () -> Void = {},
         onCaptureLink: ((String) -> Void)? = nil,
         onCapturePhoto: (() -> Void)? = nil,
         onCaptureEmptyPaste: (() -> Void)? = nil,
         tripStore: TripPackStore? = nil,
         dependencies: LivePlanningDependencies? = nil) {
        self.tripStore = tripStore
        self.mapVM = mapVM; self.ownerSubject = ownerSubject; self.sessionGeneration = sessionGeneration
        self.onOpenAccount = onOpenAccount; self.onSignOut = onSignOut
        self.onSavedAdd = onSavedAdd ?? onCapture
        self.savedAddDock = savedAddDock
        self.onDismissSavedAdd = onDismissSavedAdd
        self.onCapture = onCapture; self.onCaptureLink = onCaptureLink
        self.onCapturePhoto = onCapturePhoto; self.onCaptureEmptyPaste = onCaptureEmptyPaste
        self.usesCustomDependencies = (dependencies != nil)
        self.usesCanonicalConsensusDiscovery = (dependencies == nil || dependencies?.consensusStore != nil)
        _consensusStore = ObservedObject(wrappedValue: dependencies?.consensusStore ?? CanonicalSocialConsensusStore.shared)
        _mapSearch = StateObject(wrappedValue: dependencies?.mapSearch ?? LiveMapSearchModel())
        _outing = StateObject(wrappedValue: dependencies?.outing
            ?? LiveOutingModel(ownerSubject: ownerSubject, sessionGeneration: sessionGeneration))
        _plan = StateObject(wrappedValue: dependencies?.plan
            ?? LiveRoutePlan(ownerSubject: ownerSubject, sessionGeneration: sessionGeneration))
        _microRoutePlan = StateObject(wrappedValue: LiveRoutePlan(
            ownerSubject: ownerSubject,
            sessionGeneration: sessionGeneration
        ))
        _discovery = StateObject(wrappedValue: dependencies?.discovery
            ?? LivePublicDiscoveryModel(ownerSubject: ownerSubject, sessionGeneration: sessionGeneration))
        if let dependencies {
            currentSession = dependencies.sessionIsCurrent
        } else {
            currentSession = { @MainActor in
                let auth = PrivyAuthService.shared
                guard case .authenticated = auth.authState else { return false }
                return auth.currentUserId == ownerSubject && auth.sessionGeneration == sessionGeneration
            }
        }
        let liveFriends = dependencies == nil && !PrivyAuthService.shared.isReviewerDemo && SupabaseService.shared.isConfigured
        friendReminders = liveFriends ? .shared : dependencies?.friendReminders
        let friendService: (any LiveFriendPostsAPI)? = liveFriends ? SupabaseService.shared : dependencies?.friendPosts
        let session = currentSession
        _friendFeed = StateObject(wrappedValue: LiveFriendMapFeed(service: friendService, owner: ownerSubject,
                                                                 generation: sessionGeneration, overlayDefaults: liveFriends ? .standard : dependencies?.friendOverlayDefaults, isCurrent: session))
        _friendsTabFeed = StateObject(wrappedValue: LiveFriendMapFeed(service: friendService, owner: ownerSubject,
                                                                      generation: sessionGeneration, overlayDefaults: nil, isCurrent: session))
    }

    private var saved: [LiveMapPlace] { mapVM.places.compactMap(LiveMapPlace.saved) }
    private var groupPlaces: [LiveMapPlace] {
        guard let id = outing.selectedListID else { return [] }
        return outing.items.compactMap { LiveMapPlace.shared($0, listID: id) }
    }
    private var friendEntries: [LiveFriendMapPlace] {
        LiveFriendMapPlace.projections(posts: outing.posts)
            .filter { outing.selectedListID != nil || !friendsVisitedOnly || $0.hasVisited }
    }
    private var friendPlaces: [LiveMapPlace] { LiveFriendMapPlace.groupedByVenue(friendEntries).compactMap { $0.first?.pin } }
    // Membership comes only from the active account. Use exact provider IDs to
    // carry its bookmark onto another representation of the same branch.
    private var savedVenueKeys: Set<LivePublicDiscoveryVenueKey> {
        Set(mapVM.places.compactMap { LivePublicDiscoveryVenueKey(savedPlace: $0) })
    }
    private var pendingReviewCandidates: [PlaceReviewCandidate] {
        LiveLibraryReviewProjection(candidates: mapVM.reviewCandidates, batchIDs: nil, query: "").eligible
    }
    private var pendingReviewCount: Int { pendingReviewCandidates.count }
    private var isActiveListIsolated: Bool {
        exploreState.isActiveListIsolated(hasSelectedList: outing.selectedListID != nil)
    }
    private var mergedDiscoveryPins: [LiveMapPlace] {
        var combined = discovery.page?.venues.compactMap(LiveMapPlace.discovery) ?? []
        guard usesCanonicalConsensusDiscovery,
              exploreState.wantsDiscovery(hasSelectedList: outing.selectedListID != nil),
              let viewport = discoveryViewport else {
            return combined
        }
        let activeLanguage = language.language
        let canonicalHits = consensusStore.discoveryPlaces(
            in: (minLat: viewport.south, minLng: viewport.west, maxLat: viewport.north, maxLng: viewport.east),
            limit: 60
        )
        guard !canonicalHits.isEmpty else { return combined }

        var seenGoogleIDs = Set<String>()
        var seenCoordsByNameKey: [String: [(lat: Double, lng: Double)]] = [:]
        seenGoogleIDs.reserveCapacity(combined.count)
        seenCoordsByNameKey.reserveCapacity(combined.count)
        for pin in combined {
            if let gid = pin.place.googlePlaceId, !gid.isEmpty { seenGoogleIDs.insert(gid) }
            let key = CanonicalSocialConsensusStore.normalizedMatchKey(pin.place.name)
            if !key.isEmpty {
                seenCoordsByNameKey[key, default: []].append((pin.coordinate.latitude, pin.coordinate.longitude))
            }
        }

        for resolved in canonicalHits {
            if let gid = resolved.place.externalRefs.googlePlaceId, !gid.isEmpty, seenGoogleIDs.contains(gid) {
                continue
            }
            let key = CanonicalSocialConsensusStore.normalizedMatchKey(resolved.place.canonicalName)
            let lat = resolved.place.canonicalWgs84.lat
            let lng = resolved.place.canonicalWgs84.lng
            let duplicatesPublic = !key.isEmpty && (seenCoordsByNameKey[key]?.contains { entry in
                CanonicalSocialConsensusStore.metersDistance(lat1: entry.lat, lng1: entry.lng, lat2: lat, lng2: lng) < 120
            } ?? false)
            if duplicatesPublic { continue }
            if let pin = LiveMapPlace.canonicalDiscovery(resolved, language: activeLanguage) {
                combined.append(pin)
                if let gid = pin.place.googlePlaceId, !gid.isEmpty { seenGoogleIDs.insert(gid) }
                if !key.isEmpty {
                    seenCoordsByNameKey[key, default: []].append((lat, lng))
                }
            }
        }
        return combined
    }

    private enum PendingUnifiedMapAction {
        case openNearby
        case microRoute
    }

    private var freshUserCoordinate: CLLocationCoordinate2D? {
        if let cached = LocationService.shared.currentLocation,
           CLLocationCoordinate2DIsValid(cached.coordinate),
           cached.coordinate.latitude.isFinite,
           cached.coordinate.longitude.isFinite,
           !SaveLocationFreshness.shouldRefresh(cached: cached) {
            return cached.coordinate
        }
        return nil
    }

    private var mapFieldReferenceCoordinate: CLLocationCoordinate2D {
        freshUserCoordinate ?? searchRegion.center
    }

    private var canBrowseFriends: Bool {
        !outing.hasSelectedOrPendingListIntent && guideListToOpen == nil && !teamPresented
    }

    private var friendsMapActive: Bool {
        friendFeed.overlayEnabled && friendFeed.available && canBrowseFriends
            && (exploreState.sourceFilter == .saved || exploreState.sourceFilter == .all)
            && destination == .map && isMounted && scenePhase == .active && sessionIsCurrent
    }

    private var friendsTabActive: Bool {
        friendsTabFeed.available && destination == .friends && isMounted && scenePhase == .active && sessionIsCurrent
    }

    private var friendsTabDiscoveryKey: String {
        guard destination == .friends, isMounted, scenePhase == .active, sessionIsCurrent,
              usesCanonicalConsensusDiscovery, let viewport = discoveryViewport else { return "inactive" }
        return viewport.queryValue
    }

    private var friendsTrendingSpotlights: [LiveMapTrendingSpotlight] {
        guard usesCanonicalConsensusDiscovery, let viewport = discoveryViewport else {
            return []
        }
        let consensusHits = consensusStore.discoveryPlaces(
            in: (minLat: viewport.south, minLng: viewport.west, maxLat: viewport.north, maxLng: viewport.east),
            limit: 48
        )
        return LiveMapTrendingSpotlightEngine.compute(
            consensusHits: consensusHits,
            publicVenues: discovery.page?.venues ?? [],
            savedPlaces: mapVM.places,
            visibleRegion: searchRegion,
            categoryFilter: nil,
            sourceFilter: .all,
            language: language.language
        )
    }

    private var hasActiveCollaborativeList: Bool {
        outing.selectedListID != nil
    }

    private var sortedOutingItems: [SaveListItem] {
        SaveCollaborativeList.sortedByOverlapAndVotes(outing.items)
    }

    private var activeSearchPin: LiveMapPlace? {
        LiveMapPlace.activeSearchPin(searchPin, reviewCandidates: mapVM.reviewCandidates)
    }

    private var pins: [LiveMapPlace] {
        let activeList = hasActiveCollaborativeList
        let liveSearchPin = activeSearchPin
        let scoped = LiveMapPinScope.resolve(
            saved: saved,
            discovery: mergedDiscoveryPins,
            friendEntries: friendsMapActive ? friendFeed.filtered : [],
            groupPlaces: activeList ? groupPlaces : [],
            savedPlaces: mapVM.places,
            searchPin: liveSearchPin,
            savedOnly: exploreState.savedOnly,
            showsFriends: activeList || friendsMapActive,
            hasActiveCollaborativeList: activeList,
            broadenActiveList: activeList ? exploreState.broadenActiveList : false,
            city: cityFilter,
            category: savedCategory,
            status: statusFilter,
            sourceFilter: exploreState.sourceFilter
        )
        let filtered = LiveMapFieldFilterEngine.filter(
            scoped,
            activeFilters: activeMapFieldFilters,
            referenceCoordinate: mapFieldReferenceCoordinate
        )
        let liveSavedIDs = Set(mapVM.places.map(\.id))
        var requiredPins: [LiveMapPlace] = []
        if let draftPins = microRouteDraft?.pins {
            requiredPins.append(contentsOf: draftPins.filter { liveSavedIDs.contains($0.place.id) })
        }
        if let activeOpenPin = openNearbyPicker?.current?.pin,
           liveSavedIDs.contains(activeOpenPin.place.id) {
            requiredPins.append(activeOpenPin)
        }
        if let reviewSearchPin = liveSearchPin, reviewSearchPin.id.hasPrefix("review:") {
            requiredPins.append(reviewSearchPin)
        }
        return LiveMapFieldFilterEngine.mergingRequiredPins(filtered, requiredPins: requiredPins)
    }
    private var sessionIsCurrent: Bool {
        currentSession()
    }
    private var shouldRefreshOuting: Bool {
        isMounted && scenePhase == .active && (teamPresented || outing.hasSelectedOrPendingListIntent || guideListToOpen != nil)
    }
    private var weatherArea: PocketCityForecast.Area? {
        guard isMounted, destination == .map, scenePhase == .active,
              searchRegion.span.latitudeDelta < 4, searchRegion.span.longitudeDelta < 4 else { return nil }
        return .init(latitude: searchRegion.center.latitude, longitude: searchRegion.center.longitude)
    }

    private func followWeather(in area: PocketCityForecast.Area?) async {
        if appliedWeatherArea != area {
            mapForecast = nil
            appliedWeatherArea = area
        }
        guard let area else { return }
        do {
            try await Task.sleep(for: .milliseconds(700))
            while !Task.isCancelled {
                let forecast = try await PocketCityForecast.shared.forecast(for: area)
                guard !Task.isCancelled, area == weatherArea else { return }
                let now = Date()
                mapForecast = forecast
                let nextHour = forecast.upcoming(at: now).first?.time ?? forecast.refreshAfter
                let nextUpdate = min(nextHour, forecast.refreshAfter)
                try await Task.sleep(for: .seconds(max(1, nextUpdate.timeIntervalSinceNow)))
            }
        } catch { /* Map moved or left the foreground. */ }
    }

    private var discoveryViewport: LivePublicDiscoveryViewport? {
        let span = searchRegion.span
        let center = searchRegion.center
        return LivePublicDiscoveryViewport.mapRegion(
            latitude: center.latitude,
            longitude: center.longitude,
            latitudeSpan: span.latitudeDelta,
            longitudeSpan: span.longitudeDelta
        )
    }
    private var discoveryQuery: String {
        guard isMounted, scenePhase == .active, destination == .map,
              exploreState.wantsDiscovery(hasSelectedList: outing.selectedListID != nil),
              let viewport = discoveryViewport else { return "inactive" }
        return "\(viewport.queryValue):\(discoveryReload)"
    }
    private var canShowPlan: Bool {
        isMounted && scenePhase == .active && exploreState.showsFriends && sessionIsCurrent && guideAccess.permits(plan: plan, outing: outing)
    }

    static func tabIndex(for tab: DemoDestination) -> Int {
        switch tab {
        case .saved: 0
        case .map: 1
        case .friends: 2
        case .trips, .mosey: 3
        case .passport: 0
        }
    }

    private func tabIndex(_ tab: DemoDestination) -> Int {
        Self.tabIndex(for: tab)
    }

    private func pageOffset(for tab: DemoDestination, width: CGFloat) -> CGFloat {
        CGFloat(tabIndex(tab) - tabIndex(destination)) * width
    }

    private var isCanvasInteractive: Bool {
        bottomDockMode == .collapsed && !settingsEarExpanded
    }

    private var showsFloatingAddButton: Bool {
        destination != .passport
            && bottomDockMode == .collapsed
            && savedAddDock == nil
            && !settingsEarExpanded
            && !showSignOutConfirmation
            && !savedSearchVisible
            && !moseySearchVisible
            && !tripsSearchVisible
            && friendPanel == nil
            && openNearbyPicker == nil
            && microRouteDraft == nil
            && !microRouteEmptyPromptVisible
            && !showsFriendsEmptyCard
            && !bottomOverlayBlocked
    }

    var body: some View {
        rootLifecycleView
            .sheet(isPresented: $searchPresented, onDismiss: finishSearchSelection) {
                LiveMapSearch(model: mapSearch, region: searchRegion, detent: $searchDetent) { pin in
                    guard sessionIsCurrent else { return }
                    destination = .map
                    searchPin = pin.existingSavedProjection(in: mapVM.places) == nil ? pin : nil
                    let region = MKCoordinateRegion(center: pin.coordinate, span: .init(latitudeDelta: 0.009, longitudeDelta: 0.00405))
                    camera = .region(region)
                    searchRegion = region
                    pendingSearchSelection = pin
                }
                .presentationDetents([.medium, .large], selection: $searchDetent)
                .presentationDragIndicator(.visible)
                .modifier(LivePlaceSheetMaterial())
            }
            .sheet(item: $selected, onDismiss: finishPlaceDismissal) { pin in
                placeCard(pin)
                    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.58), .large])
                    .presentationDragIndicator(.visible)
                    .modifier(LivePlaceSheetMaterial())
            }
            .onChange(of: selected?.id) { _, _ in saveError = nil }
            .onChange(of: mapVM.focusedReviewCandidateNonce) { _, _ in
                focusLiveMapOnReviewCandidateIfNeeded()
            }
            .onChange(of: mapVM.reviewCandidates) { _, updated in
                if let current = searchPin,
                   current.id.hasPrefix("review:"),
                   LiveMapPlace.activeSearchPin(current, reviewCandidates: updated) == nil {
                    searchPin = nil
                }
            }
            .sheet(item: $friendSheet, onDismiss: finishFriendBrowser) { route in
                Group {
                    if route == .list {
                        LiveFriendBrowser(feed: friendFeed, mapVM: mapVM, reminders: friendReminders) { pin in
                            pendingFriendPin = pin
                            friendSheet = nil
                        }
                    } else { friendSettings(route) }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .modifier(LivePlaceSheetMaterial())
            }
            .sheet(isPresented: $teamPresented, onDismiss: {
                reconcilePlan()
                finishSiblingSheetDismissal()
            }) { teamSheet.presentationDetents([.large]).modifier(LivePlaceSheetMaterial()) }
            .sheet(isPresented: $starterBundlePresented, onDismiss: finishSiblingSheetDismissal) {
                LiveStarterBundleSheet(
                    isImporting: isImportingStarterPack,
                    onImport: { candidates in
                        importStarterCandidates(candidates)
                    },
                    onClose: {
                        starterBundlePresented = false
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $showProPaywall) {
                SavvyPaywallView(trigger: paywallTrigger)
                    .environment(\.appLanguageSettings, language)
            }
            .sheet(isPresented: $reviewInboxPresented, onDismiss: finishReviewInboxDismissal) {
                reviewInboxSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .modifier(LivePlaceSheetMaterial())
            }
            .sheet(isPresented: $isUnifiedAISheetPresented, onDismiss: finishUnifiedAISheetDismissal) {
                LiveUnifiedFullScreenAISheetContainer(
                    query: $unifiedSearchQuery,
                    turns: unifiedChatTurns,
                    places: mapVM.places,
                    aiState: unifiedAIState,
                    activeCity: unifiedChatCityContext,
                    prefersTripPrompts: destination == .trips || destination == .mosey,
                    isChatExpanded: $isUnifiedAIChatExpanded,
                    onSendFollowUp: { followUp in
                        triggerUnifiedSavvyAI(for: followUp)
                    },
                    onStopAI: {
                        cancelUnifiedAI()
                    },
                    onNewChat: {
                        resetUnifiedAIConversation()
                    },
                    onClearQuery: {
                        unifiedSearchQuery = ""
                        cancelUnifiedAI()
                        if unifiedChatTurns.isEmpty {
                            unifiedAIState = .idle
                        }
                    },
                    onUpgradeToPro: { limit in
                        pendingUnifiedPaywallLimit = limit
                        isUnifiedAISheetPresented = false
                    },
                    onOpenPlace: { place in
                        pendingUnifiedPlace = place
                        isUnifiedAISheetPresented = false
                    },
                    onOpenCityPlanner: { city in
                        pendingUnifiedCityPlanner = city
                        isUnifiedAISheetPresented = false
                    },
                    onCaptureURL: { url in
                        pendingUnifiedCaptureURL = url
                        isUnifiedAISheetPresented = false
                    },
                    onDismiss: {
                        dismissUnifiedSearchAndKeyboard()
                    },
                    savedThreads: savedChatThreads,
                    activeThreadID: activeUnifiedChatThreadID,
                    isShowingHistory: $isShowingChatHistoryList,
                    onSelectHistoryThread: { thread in
                        selectSavedChatThread(thread)
                    },
                    onDeleteHistoryThread: { thread in
                        deleteSavedChatThread(thread)
                    },
                    onPickOpenNearby: {
                        pendingUnifiedMapAction = .openNearby
                        isUnifiedAISheetPresented = false
                    },
                    onPlanMicroRoute: {
                        pendingUnifiedMapAction = .microRoute
                        isUnifiedAISheetPresented = false
                    },
                    tripStore: tripStore,
                    canSave: { ids in
                        sessionIsCurrent && Set(ids).isSubset(of: Set(mapVM.places.map(\.id)))
                    }
                )
                .preferredColorScheme(.light)
                .environment(\.colorScheme, .light)
                .environment(\.appLanguageSettings, language)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
                .presentationBackground(EditsPalette.canvas)
                .replacingWithAIConsent(when: unifiedAIConsentGate.isPresented(for: .search)) {
                    unifiedAIConsentSheet
                }
                .modifier(LiveAssistantNearbyPrompt(pending: $pendingUnifiedNearbyQuery, send: runUnifiedSavvyAI))
            }
            .sheet(isPresented: mapConsentPresentation, onDismiss: finishMapConsentSheetDismissal) {
                unifiedAIConsentSheet
            }
            .modifier(LiveAssistantNearbyPrompt(
                pending: isUnifiedAISheetPresented ? .constant(nil) : $pendingUnifiedNearbyQuery,
                send: runUnifiedSavvyAI
            ))
            .sheet(isPresented: $assistantPresented, onDismiss: finishAssistantDismissal) {
                LiveGroundedAssistantSheet(
                    places: mapVM.places,
                    activeCity: cityFilter,
                    onOpenPlace: { place in
                        pendingAssistantPlaceID = place.id
                        assistantPresented = false
                    },
                    onCapture: { link in
                        pendingOpenCaptureFromAssistant = true
                        pendingCaptureLinkFromAssistant = link
                        assistantPresented = false
                    },
                    onClose: { assistantPresented = false }
                )
                .preferredColorScheme(.light)
                .modifier(LivePlaceSheetMaterial())
            }
            .sheet(item: $tripsLaunchPlan, onDismiss: finishTripsLaunchDismissal) { launch in
                LiveCityDayPlannerSheet(
                    city: launch.city,
                    places: mapVM.places,
                    onOpenPlace: { place in
                        pendingTripsLaunchPlace = place
                        tripsLaunchPlan = nil
                    },
                    onClose: { tripsLaunchPlan = nil },
                    onCaptureURL: onCaptureLink != nil ? { url in
                        pendingTripsLaunchCaptureURL = url
                        tripsLaunchPlan = nil
                    } : nil,
                    initialSelectedDays: launch.dayCount,
                    initialPacing: launch.pacing
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
    }

    private var rootCanvasView: some View {
        GeometryReader { geometry in
            let canvasWidth = geometry.size.width.isFinite ? max(0, geometry.size.width) : 0
            let canvasHeight = geometry.size.height.isFinite ? max(0, geometry.size.height) : 0
            ZStack {
                EditsPalette.canvas.ignoresSafeArea()

                // Tab 1: Saved keeps its gallery mounted across tab changes.
                savedPage
                    .id([ownerSubject, String(sessionGeneration)])
                    .padding(.top, 8)
                    .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
                    .background(EditsPalette.canvas.ignoresSafeArea())
                    .clipShape(LiveHorizontalPageClip())
                    .offset(x: pageOffset(for: .saved, width: canvasWidth))
                    .opacity(destination == .passport ? 0 : 1)
                    .allowsHitTesting(destination == .saved && isCanvasInteractive)
                    .accessibilityHidden(destination != .saved)

                // Tab 2: Map (full-bleed 2D canvas, zero top-left clutter)
                if hasOpenedMap || destination == .map {
                    mapPage(height: canvasHeight)
                        .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
                        .clipShape(LiveHorizontalPageClip())
                        .transition(reduceMotion ? .identity : .move(edge: .trailing))
                        .offset(x: pageOffset(for: .map, width: canvasWidth))
                        .opacity(destination == .passport ? 0 : 1)
                        .allowsHitTesting(destination == .map && isCanvasInteractive)
                        .accessibilityHidden(destination != .map)
                }

                // Tab 3: Independent Snapchat-style Friends Hub (stories strip, feed, local buzz)
                friendsPage(width: canvasWidth, height: canvasHeight)
                    .clipShape(LiveHorizontalPageClip())
                    .offset(x: pageOffset(for: .friends, width: canvasWidth))
                    .opacity(destination == .passport ? 0 : 1)
                    .allowsHitTesting(destination == .friends && isCanvasInteractive)
                    .accessibilityHidden(destination != .friends)

                // Tab 4: Unified Journey & Memory Hub (zero header switch — controlled cleanly from bottom List Menu)
                unifiedJourneyPage(width: canvasWidth, height: canvasHeight)
                    .clipShape(LiveHorizontalPageClip())
                    .offset(x: pageOffset(for: .trips, width: canvasWidth))
                    .opacity(destination == .passport ? 0 : 1)
                    .allowsHitTesting((destination == .trips || destination == .mosey) && isCanvasInteractive)
                    .accessibilityHidden(destination != .trips && destination != .mosey)

                if destination == .passport {
                    passport
                        .padding(.horizontal, 16).padding(.top, 52)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(EditsPalette.canvas.ignoresSafeArea())
                    VStack(spacing: 0) {
                        rootHeader.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .padding(.horizontal, 16).padding(.vertical, 4)
                        Spacer(minLength: 0)
                    }
                } else {
                    // Subtle white top-fade for crisp top-left Ampersand clock legibility across all 3 clean tabs
                    // Kept compact on Saved so the pull-to-refresh Savvy wordmark is never occluded.
                    VStack(spacing: 0) {
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.88), location: 0.0),
                                .init(color: Color.white.opacity(0.36), location: 0.56),
                                .init(color: Color.white.opacity(0.0), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: destination == .saved ? 56 : 84)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }

                    // Ampersand-style live clock left of Dynamic Island + Map Weather tucked cleanly below it
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            LiveAmpersandStatusClock(
                                isShiftedLeft: settingsEarExpanded,
                                topSafeAreaInset: geometry.safeAreaInsets.top
                            )
                            Spacer(minLength: 0)
                        }
                        if destination == .map {
                            LiveMapWeatherCard(
                                area: weatherArea,
                                forecast: appliedWeatherArea == weatherArea ? mapForecast : nil
                            )
                            .id(weatherArea)
                            .padding(.leading, 16)
                            .padding(.top, max(18, geometry.safeAreaInsets.top - 28))
                        }
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                }

                if settingsEarExpanded {
                    Color.clear
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(LiveTopRightSettingsEar.transitionAnimation(expanding: false, reduceMotion: reduceMotion)) {
                                settingsEarExpanded = false
                            }
                        }
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("live.settingsEar.backdrop")
                }

                if supportsExpandableBottomDock && bottomDockMode != .collapsed {
                    unifiedBottomGlassOverlay
                }

                // Dynamic Island Savvy AI Mascot anchored top-center beneath the hardware island / top bezel
                if destination != .passport && !isUnifiedAISheetPresented && !settingsEarExpanded && savedAddDock == nil {
                    VStack(spacing: 0) {
                        LiveDynamicIslandAIMascot(
                            mood: dockAvatarMood,
                            topSafeAreaInset: geometry.safeAreaInsets.top,
                            onTap: {
                                openUnifiedAskSavvy()
                            }
                        )
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                    .transition(.opacity)
                }

                // Ampersand-style Top-Right Black Corner Cutout flush to (top: 0, right: 0)
                if destination != .passport && savedAddDock == nil {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            LiveTopRightSettingsEar(
                                isExpanded: $settingsEarExpanded,
                                pendingReviewCount: pendingReviewCount,
                                topSafeAreaInset: geometry.safeAreaInsets.top,
                                expandedWidth: LiveTopRightSettingsEar.resolvedExpandedWidth(for: geometry.size.width),
                                onOpenAccount: { onOpenAccount() },
                                onOpenPaywall: {
                                    presentProPaywall(trigger: .passport)
                                },
                                onOpenReviewInbox: { reviewInboxPresented = true },
                                onSignOut: onSignOut != nil ? { showSignOutConfirmation = true } : nil,
                                onBeforeExpand: {
                                    showSignOutConfirmation = false
                                    dismissUnifiedSearchAndKeyboard()
                                },
                                onOpenFriends: {
                                    dismissUnifiedSearchAndKeyboard()
                                    friendSheet = .connections
                                }
                            )
                        }
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                }

                if showSignOutConfirmation {
                    SavvySignOutConfirmationOverlay(
                        onConfirm: {
                            showSignOutConfirmation = false
                            onSignOut?()
                        },
                        onCancel: {
                            showSignOutConfirmation = false
                        }
                    )
                }
            }
            .frame(width: canvasWidth, height: canvasHeight)
            .overlay(alignment: .bottomTrailing) {
                if showsFloatingAddButton {
                    Button {
                        SaveHaptics.tap()
                        onSavedAdd()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: 52, height: 52)
                            .modifier(MoseyLiquidGlassSurface(shape: Circle()))
                            .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                            .contentShape(Circle())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityLabel(copy("Add place", "新增地點", "添加地点", "場所を追加", "장소 추가"))
                    .accessibilityIdentifier("live.saved.capture")
                    .padding(.trailing, 16)
                    .padding(.bottom, 14)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.82).combined(with: .opacity))
                }
            }
            .animation(
                reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86),
                value: showsFloatingAddButton
            )
            .foregroundStyle(EditsPalette.ink)
        }
        .statusBarHidden(destination != .passport)
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if destination != .passport {
                dock.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .disabled(savedAddLocked)
                    .simultaneousGesture(pageSwipe)
                    .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .onChange(of: mapVM.places.count) { oldCount, newCount in
            guard newCount > oldCount else { return }
            dockCelebrationTask?.cancel()
            dockRecentlySavedCelebration = true
            dockCelebrationTask = Task {
                try? await Task.sleep(for: .milliseconds(2400))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    dockRecentlySavedCelebration = false
                }
            }
        }
    }

    private var rootNavigationLifecycleView: some View {
        rootCanvasView
            .onChange(of: savedAddDock != nil) { _, adding in
                withAnimation(moseyGlassAnimation) {
                    if adding {
                        bottomDockMode = .secondary
                    } else if bottomDockMode == .secondary {
                        bottomDockMode.dismiss()
                    }
                }
            }
            .background {
                if let manager = friendReminders {
                    LiveFriendReminderHost(manager: manager, owner: ownerSubject, feed: friendFeed,
                        ready: isMounted && sessionIsCurrent && !hasActiveSiblingSheet && !showProPaywall,
                        alreadySaved: { pin in
                if isOwnedFriendVenue(pin) { return true }
                if let key = LivePublicDiscoveryVenueKey(savedPlace: pin.place) {
                    return savedVenueKeys.contains(key)
                }
                return false
            }, saving: savingPinID != nil, error: saveError,
                        save: { saveFriendPost($0, source: $1) }, directions: { openWalkingDirections(to: $0) },
                        presented: $showingFriendAlert)
                }
            }
            .onChange(of: showingFriendAlert) { _, visible in
                saveError = nil
                if !visible { finishSiblingSheetDismissal() }
            }
            .onChange(of: bottomDockMode) { _, mode in
                if mode != .secondary && savedAddDock != nil { onDismissSavedAdd() }
                handleBottomDockModeChange(mode)
            }
            .onAppear(perform: handleRootAppear)
            .task {
                await handlePreviewAccountTaskIfNeeded()
                guard !hasOpenedMap else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, isMounted, !hasOpenedMap else { return }
                hasOpenedMap = true
            }
            .onChange(of: destination) { old, next in
                handleDestinationChange(old: old, next: next)
            }
            .onChange(of: exploreState.showsFriends) { _, enabled in
                handleShowsFriendsChange(enabled)
            }
    }

    private var rootOutingLifecycleView: some View {
        rootNavigationLifecycleView
            .onChange(of: outing.selectedListID) { _, _ in
                exploreState.broadenActiveList = false
            }
            .onChange(of: exploreState.savedOnly) { _, enabled in
                if enabled { searchPin = nil }
            }
            .onChange(of: outing.snapshotRevision) { _, _ in
                handleOutingSnapshotRevisionChange()
            }
            .onChange(of: outing.error) { _, value in
                handleOutingErrorChange(value)
            }
            .onChange(of: outing.posts) { _, _ in
                if selected?.origin == .shared { selected = nil }
            }
    }

    private var rootSessionLifecycleView: some View {
        rootOutingLifecycleView
            .onChange(of: scenePhase) { _, phase in
                handleScenePhaseChange(phase)
            }
            .onChange(of: mapVM.places) { _, _ in
                reconcileQuickPlansWithSavedPlaces()
            }
            .onChange(of: ownerSubject) { _, _ in resetSessionScopedFilters() }
            .onChange(of: sessionGeneration) { _, _ in resetSessionScopedFilters() }
            .onChange(of: authService.currentUserId) { _, _ in handleChatHistoryAccountChange() }
            .onChange(of: isUnifiedAISheetPresented) { _, presented in
                unifiedAIConsentGate.syncActivePresenter(presented ? .search : .map)
                pendingUnifiedNearbyQuery = nil
            }
            .onChange(of: aiConsentStore.hasConsented) { _, consented in
                if !consented {
                    cancelUnifiedAI()
                }
            }
            .onDisappear(perform: handleRootDisappear)
    }

    private var rootLifecycleView: some View {
        rootSessionLifecycleView
            .task(id: weatherArea) { await followWeather(in: weatherArea) }
            .task(id: discoveryQuery) {
                await refreshDiscoveryViewportIfNeeded()
            }
            .onChange(of: discovery.page?.indexRevision) { _, _ in
                handleDiscoveryPageIndexChange()
            }
            .task(id: friendsMapActive) {
                guard friendsMapActive else {
                    friendFeed.clear()
                    friendsInitialCheckComplete = false
                    return
                }
                dismissedFriendEmptyCard = false
                friendsInitialCheckComplete = false
                mapQuickScope = .all
                await friendFeed.refresh()
                guard !Task.isCancelled, sessionIsCurrent else { return }
                await mapVM.refreshFollowedFriends(query: "", force: false)
                guard !Task.isCancelled, sessionIsCurrent else { return }
                friendsInitialCheckComplete = true
                if myReferralURL == nil {
                    myReferralURL = await mapVM.myReferralURL()
                }
                if let pendingPin = pendingMapFriendPin {
                    pendingMapFriendPin = nil
                    focusCamera(on: pendingPin.coordinate)
                    if friendFeed.filtered.contains(where: { $0.pin.id == pendingPin.id }) {
                        friendPanel = .place(pendingPin.id)
                    }
                }
            }
            .task(id: friendsTabActive) {
                guard friendsTabActive else {
                    friendsTabFeed.clear()
                    return
                }
                await refreshFriendsTabData()
            }
            .task(id: friendsTabDiscoveryKey) {
                guard friendsTabDiscoveryKey != "inactive", let viewport = discoveryViewport, sessionIsCurrent else { return }
                await refreshCanonicalConsensusViewport(viewport)
            }
            .task(id: shouldRefreshOuting) {
                await refreshOutingIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: SaveReviewJobNotification.didReceiveCandidates)) { _ in
                guard sessionIsCurrent else { return }
                reviewInboxPresented = true
            }
            .preferredColorScheme(.light)
            .tint(EditsPalette.ink)
    }

    private func handleBottomDockModeChange(_ mode: LiveDockExpandMode) {
        if mode != .collapsed { friendPanel = nil }
        if mode == .primary {
            if LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat(
                existingTurnCount: unifiedChatTurns.count,
                isThinking: unifiedAIState.isThinking
            ) {
                isUnifiedAIChatExpanded = true
                unifiedSearchFocused = false
            } else if !isUnifiedAIChatExpanded {
                unifiedSearchFocused = true
            }
        } else {
            unifiedSearchFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            cancelUnifiedAI()
            isUnifiedAIChatExpanded = false
        }
    }

    private func handleRootAppear() {
        isMounted = true
        reloadSavedChatThreads()
        resumeQuickPlansOnActive()
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--preview-tab-saved") {
            destination = .saved
        } else if args.contains("--preview-tab-map") {
            destination = .map
            hasOpenedMap = true
        } else if args.contains("--uitest-live-review-rail") {
            destination = .trips
            journeySubmode = .mosey
        }

        if args.contains("--map-mode-personal") {
            exploreState.setSavedOnly(true)
        } else if args.contains("--map-mode-explore")
                    || args.contains("--uitest-reviewed-venue-posts") {
            exploreState.select(.all)
        }
    }

    private func handlePreviewAccountTaskIfNeeded() async {
        if ProcessInfo.processInfo.arguments.contains("--preview-account")
            || ProcessInfo.processInfo.arguments.contains("--preview-tab-passport") {
            await Task.yield()
            guard !Task.isCancelled, sessionIsCurrent else { return }
            onOpenAccount()
        }
    }

    private func handleDestinationChange(old: DemoDestination, next: DemoDestination) {
        if next == .map { hasOpenedMap = true }
        if next != .map { friendPanel = nil; pendingMapFriendPin = nil }
        if next != .map && next != .friends { friendSheet = nil }
        if next == .passport, old != .passport { previousRootDestination = old }
        if next != .saved { savedSearchVisible = false }
        if next != .mosey && next != .trips {
            moseySearchVisible = false
            moseyQuery = ""
            tripsSearchVisible = false
            tripsQuery = ""
        }
        settingsEarExpanded = false
        showSignOutConfirmation = false
        unifiedSearchFocused = false
        cancelUnifiedAI()
        bottomDockMode.dismiss()
    }

    private func handleShowsFriendsChange(_ enabled: Bool) {
        if enabled {
            mapQuickScope = .all
            return
        }
        lifecycleRevision &+= 1
        guideAccess.invalidate()
        planOperation?.cancel()
        plan.cancel()
        if destination != .trips && !teamPresented { outing.deactivate() }
        if selected?.origin == .shared { selected = nil }
        selectedStops = []
        stopSelectionListID = nil
        guideListToOpen = nil
    }

    private func handleOutingSnapshotRevisionChange() {
        reconcilePlan()
        if selected?.origin == .shared { selected = nil }
    }

    private func handleOutingErrorChange(_ value: String?) {
        if value != nil, shouldRefreshOuting, outing.selectedListID == nil { plan.cancel() }
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        if phase != .active {
            suspendPlanning()
        } else {
            resumeQuickPlansOnActive()
        }
    }

    private func handleRootDisappear() {
        unifiedAIConsentGate.clear()
        clearMapSearch()
        reviewInboxPresented = false
        pendingReviewCandidateID = nil
        pendingOpenCaptureFromInbox = false
        starterPackTask?.cancel()
        starterPackTask = nil
        isImportingStarterPack = false
        starterBundlePresented = false
        assistantPresented = false
        pendingAssistantPlaceID = nil
        pendingOpenCaptureFromAssistant = false
        isMounted = false
        suspendPlanning()
        saveOperation?.cancel()
        cancelUnifiedAI()
    }

    private func handleDiscoveryPageIndexChange() {
        if selected?.origin == .publicPost, selected?.id.hasPrefix("canonical:") == false {
            selected = nil
        }
    }

    private func clearFilters() {
        cityFilter = .all
        savedCategory = nil
        statusFilter = nil
        activeMapFieldFilters = []
        mapQuickScope = .all
    }

    private func resetSessionScopedFilters() {
        unifiedAIConsentGate.clear()
        pendingUnifiedNearbyQuery = nil
        clearMapSearch()
        clearFilters()
        dismissOpenNearbyPicker()
        dismissMicroRoute()
        pendingUnifiedMapAction = nil
        savedSearchVisible = false
        moseySearchVisible = false
        moseyQuery = ""
        tripsSearchVisible = false
        tripsQuery = ""
        bottomDockMode.dismiss()
        settingsEarExpanded = false
        unifiedSearchFocused = false
        unifiedSearchQuery = ""
        cancelUnifiedAI()
        unifiedAIState = .idle
        unifiedChatTurns = []
        activeUnifiedChatThreadID = nil
        unifiedChatCityContext = .all
        isShowingChatHistoryList = false
        isUnifiedAIChatExpanded = false
        isUnifiedAISheetPresented = false
        reloadSavedChatThreads()
        pendingUnifiedPlace = nil
        pendingUnifiedCaptureURL = nil
        pendingUnifiedCityPlanner = nil
        pendingUnifiedPaywallLimit = nil
        pendingProPaywallTrigger = nil
        moseySelectedBadgeID = nil
        moseySegment = .timeline
        tripsLaunchPlan = nil
        pendingTripsLaunchPlace = nil
        pendingTripsLaunchCaptureURL = nil
        exploreState.reset()
        friendPanel = nil
        friendSheet = nil
        pendingFriendPin = nil
        pendingMapFriendPin = nil
        friendsTabFilter = .recommended
        friendsTabSelectedAuthorID = nil
        myReferralURL = nil
        dismissedFriendEmptyCard = false
        friendsInitialCheckComplete = false
        friendFeed.clear(resetFilters: true)
        friendsTabFeed.clear(resetFilters: true)
        reviewInboxPresented = false
        pendingReviewCandidateID = nil
        pendingOpenCaptureFromInbox = false
        assistantPresented = false
        pendingAssistantPlaceID = nil
        pendingOpenCaptureFromAssistant = false
        pendingCaptureLinkFromAssistant = nil
    }

    private func finishAssistantDismissal() {
        if flushPendingProPaywallIfReady() { return }
        if pendingOpenCaptureFromAssistant {
            let link = pendingCaptureLinkFromAssistant
            pendingOpenCaptureFromAssistant = false
            pendingCaptureLinkFromAssistant = nil
            pendingAssistantPlaceID = nil
            guard sessionIsCurrent, scenePhase == .active else { return }
            if let link, !link.isEmpty, let onCaptureLink {
                onCaptureLink(link)
            } else {
                onCapture()
            }
            return
        }
        guard let id = pendingAssistantPlaceID else { return }
        pendingAssistantPlaceID = nil
        guard sessionIsCurrent, scenePhase == .active,
              let place = mapVM.places.first(where: { $0.id == id }) else { return }
        selected = LiveMapPlace.savedDetail(place)
    }

    private func selectCityFilter(_ value: LiveCityFilter) {
        cityFilter = value
        guard value != .all, !value.contains(searchRegion.center), let base = value.defaultRegion else { return }
        let matchingCenter = (saved + groupPlaces).first {
            value.matches(address: $0.place.address, coordinate: $0.coordinate)
        }?.coordinate
        let region = MKCoordinateRegion(center: matchingCenter ?? base.center, span: base.span)
        camera = .region(region)
        searchRegion = region
    }

    private func finishReviewInboxDismissal() {
        if flushPendingProPaywallIfReady() { return }
        if pendingOpenCaptureFromInbox {
            pendingOpenCaptureFromInbox = false
            pendingReviewCandidateID = nil
            guard sessionIsCurrent, scenePhase == .active else { return }
            onCapture()
            return
        }
        guard let id = pendingReviewCandidateID else { return }
        pendingReviewCandidateID = nil
        guard sessionIsCurrent, scenePhase == .active,
              let candidate = pendingReviewCandidates.first(where: { $0.id == id }) else { return }
        mapVM.selectReviewCandidate(candidate)
    }

    private var reviewInboxSheet: some View {
        NavigationStack {
            LivePlanningLibraryView(
                places: mapVM.places,
                isLoading: mapVM.isLoading,
                onOpen: { _ in },
                onCapture: {
                    pendingOpenCaptureFromInbox = true
                    reviewInboxPresented = false
                },
                reviewCandidates: mapVM.reviewCandidates,
                onOpenReview: { id in
                    pendingReviewCandidateID = id
                    reviewInboxPresented = false
                },
                reviewOnly: true
            )
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .navigationTitle(copy("To review (\(pendingReviewCount))", "待確認 (\(pendingReviewCount))", "待确认 (\(pendingReviewCount))", "確認待ち (\(pendingReviewCount))", "확인 대기 (\(pendingReviewCount))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成", "完成", "完了", "완료")) { reviewInboxPresented = false }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("live.review.inbox.close")
                }
            }
        }
        .preferredColorScheme(.light)
        .tint(EditsPalette.ink)
        .foregroundStyle(EditsPalette.ink)
    }

    private func clearMapSearch() {
        mapSearch.reset()
        pendingSearchSelection = nil
        searchPresented = false
    }

    private func finishSearchSelection() {
        if flushPendingProPaywallIfReady() { return }
        guard let pin = pendingSearchSelection else { return }
        pendingSearchSelection = nil
        guard sessionIsCurrent else { return }
        selectMapPin(pin, fromMapFeature: false)
    }

    private func mapPage(height: CGFloat) -> some View {
        let hasActiveTopChips = savedCategory != nil || statusFilter != nil || !activeMapFieldFilters.isEmpty
        return ZStack {
            realMap
            VStack(spacing: 10) {
                if destination == .map, hasActiveTopChips {
                    activeMapFilterChipRow
                }
                Spacer(minLength: 0)
                if destination == .map {
                    let hasFloatingBottomCard = openNearbyPicker != nil || microRouteDraft != nil || microRouteEmptyPromptVisible
                    if let friendPanel, canBrowseFriends, friendFeed.available,
                       friendPanel == .filters || friendsMapActive {
                        friendMapCard(friendPanel)
                            .id(friendPanel.pinID)
                            .frame(maxHeight: height * 0.58, alignment: .bottom)
                            .padding(.bottom, 6)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else if hasFloatingBottomCard {
                        VStack(spacing: 10) {
                            HStack {
                                Spacer()
                                mapControls
                            }
                            if let picker = openNearbyPicker {
                                openNearbyFloatingCard(picker)
                                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            } else if let draft = microRouteDraft {
                                microRouteFloatingCard(draft)
                                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            } else if microRouteEmptyPromptVisible {
                                microRouteEmptyCard
                                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .padding(.bottom, 6)
                    } else {
                        VStack(spacing: 10) {
                            if showsFriendsEmptyCard {
                                LiveFriendEmptyMapCard(
                                    referralURL: myReferralURL,
                                    onAddFriend: { friendSheet = .connections },
                                    onDismiss: {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                            dismissedFriendEmptyCard = true
                                        }
                                    }
                                )
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            }
                            HStack(alignment: .bottom) {
                                Spacer()
                                mapControls
                                    .padding(.trailing, showsFloatingAddButton ? 4 : 0)
                            }
                        }
                        .padding(.bottom, showsFloatingAddButton ? 70 : 14)
                    }
                }
            }
            // The root safeAreaInset already reserves the dock height; top padding clears clock + weather pill only when chips appear.
            .padding(.horizontal, 16)
            .padding(.top, hasActiveTopChips ? 52 : 12)
            .padding(.bottom, 6)
        }
    }

    private var activeMapFilterChipRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(LiveMapFieldFilter.allCases.filter { activeMapFieldFilters.contains($0) }) { filter in
                    Button {
                        SaveHaptics.tap()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            activeMapFieldFilters.remove(filter)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.iconName)
                                .font(.caption2.weight(.semibold))
                            Text(filter.title(language: language.language))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.8))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(EditsPalette.ink, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Clear \(filter.title(language: .english)) filter", "清除 \(filter.title(language: .traditionalChinese)) 篩選", "清除 \(filter.title(language: .simplifiedChinese)) 筛选", "\(filter.title(language: .japanese))フィルターを解除", "\(filter.title(language: .korean)) 필터 해제"))
                    .accessibilityIdentifier("live.map.fieldFilter.\(filter.rawValue).clear")
                }

                if let category = savedCategory {
                    Button {
                        SaveHaptics.tap()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            savedCategory = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: category.iconName)
                                .font(.caption2.weight(.semibold))
                            Text(category.displayName(language: language.language))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.8))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(EditsPalette.ink, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Clear \(category.displayName(language: .english)) filter", "清除 \(category.displayName(language: .traditionalChinese)) 篩選", "清除 \(category.displayName(language: .simplifiedChinese)) 筛选", "\(category.displayName(language: .japanese))のフィルターを解除", "\(category.displayName(language: .korean)) 필터 해제"))
                    .accessibilityIdentifier("live.map.filter.category.clear")
                }

                if let status = statusFilter {
                    Button {
                        SaveHaptics.tap()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            statusFilter = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: status == .visited ? "checkmark.circle.fill" : "heart.fill")
                                .font(.caption2.weight(.semibold))
                            Text(status == .visited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.8))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(EditsPalette.ink, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Clear visit status filter", "清除造訪狀態篩選", "清除到访状态筛选", "訪問状況フィルターを解除", "방문 상태 필터 해제"))
                    .accessibilityIdentifier("live.map.filter.status.clear")
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.map.activeFilters")
    }

    private var showsFriendsEmptyCard: Bool {
        let isFriendsSelected = friendFeed.overlayEnabled && canBrowseFriends && destination == .map
        let readyToEvaluate = !friendFeed.available || friendsInitialCheckComplete
        return isFriendsSelected
            && readyToEvaluate
            && friendPanel == nil
            && !dismissedFriendEmptyCard
            && !friendFeed.isLoading
            && !friendFeed.failed
            && !mapVM.isLoadingFollowedFriends
            && mapVM.followedFriends.isEmpty
            && friendFeed.entries.isEmpty
    }

    private func activateOpenNearbyPicker(inMapArea: Bool = false) {
        guard sessionIsCurrent else { return }
        dismissMicroRoute()
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
        if destination != .map {
            navigate(to: .map)
        }
        // Capture the reference before focusing the map on the chosen pin.
        let location = inMapArea ? nil : freshUserCoordinate
        pickedFromMapCenter = location == nil
        let state = LiveOpenNearbyPickerState.build(
            from: mapVM.places,
            referenceCoordinate: location ?? searchRegion.center,
            now: Date(),
            calendar: .current,
            language: language.language,
            allowUnknownHoursFallback: true
        )
        if !state.isEmpty {
            clearFilters()
            if exploreState.sourceFilter != .saved && exploreState.sourceFilter != .all {
                exploreState.select(.saved)
            }
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            openNearbyPicker = state
        }
        if let picked = state.current {
            focusCamera(on: picked.pin.coordinate)
        }
    }

    private func shuffleOpenNearbyPicker() {
        guard sessionIsCurrent, let state = openNearbyPicker else { return }
        SaveHaptics.select()
        if let (nextState, picked) = state.advancingPickAfterReconciling(
            with: mapVM.places,
            now: Date(),
            calendar: .current,
            language: language.language
        ) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                openNearbyPicker = nextState
            }
            focusCamera(on: picked.pin.coordinate)
        } else {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                openNearbyPicker = .empty
            }
        }
    }

    private func dismissOpenNearbyPicker() {
        guard openNearbyPicker != nil else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            openNearbyPicker = nil
        }
    }

    private func activateMicroRoute() {
        guard sessionIsCurrent else { return }
        dismissOpenNearbyPicker()
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
        if destination != .map {
            navigate(to: .map)
        }
        let draft = LiveMicroRoutePlanner.plan(
            from: mapVM.places,
            referenceCoordinate: mapFieldReferenceCoordinate,
            outputLanguage: language.language
        )
        guard !draft.isEmpty else {
            microRouteTask?.cancel()
            microRouteTask = nil
            microRoutePlan.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                microRouteDraft = nil
                microRouteEmptyPromptVisible = true
            }
            return
        }

        clearFilters()
        if exploreState.sourceFilter != .saved && exploreState.sourceFilter != .all {
            exploreState.select(.saved)
        }
        microRouteEmptyPromptVisible = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            microRouteDraft = draft
        }
        if let region = draft.boundingRegion {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                camera = .region(region)
                searchRegion = region
            }
        }

        startMicroRouteCalculation(for: draft)
    }

    private func startMicroRouteCalculation(for draft: LiveMicroRouteDraft) {
        guard sessionIsCurrent, scenePhase == .active else { return }
        let sessionID = UUID()
        microRouteSessionID = sessionID
        microRouteTask?.cancel()
        microRouteTask = Task { @MainActor in
            defer {
                if microRouteSessionID == sessionID {
                    microRouteTask = nil
                }
            }
            await microRoutePlan.build(draft.pins, listID: sessionID)
        }
    }

    private func resumeQuickPlansOnActive() {
        guard sessionIsCurrent, scenePhase == .active else { return }
        if microRouteDraft != nil {
            resumeMicroRouteIfNeeded()
        } else {
            reconcileQuickPlansWithSavedPlaces()
        }
    }

    private func resumeMicroRouteIfNeeded() {
        guard sessionIsCurrent, scenePhase == .active, microRouteDraft != nil else { return }
        reconcileQuickPlansWithSavedPlaces()
        guard let activeDraft = microRouteDraft else { return }
        if let sessionID = microRouteSessionID,
           microRoutePlan.routes.count == activeDraft.pins.count - 1 {
            microRoutePlan.reconcile(listID: sessionID, places: activeDraft.pins)
            if microRoutePlan.isAccessValidated {
                return
            }
        }
        if microRouteTask == nil {
            startMicroRouteCalculation(for: activeDraft)
        }
    }

    private func reconcileQuickPlansWithSavedPlaces() {
        let currentPlaces = mapVM.places
        if let picker = openNearbyPicker, !picker.isEmpty {
            openNearbyPicker = picker.reconciled(
                with: currentPlaces,
                now: Date(),
                calendar: .current,
                language: language.language
            )
        }
        if let draft = microRouteDraft {
            if let reconciled = draft.reconciled(with: currentPlaces) {
                let stopsChanged = draft.stops.count != reconciled.stops.count
                    || zip(draft.stops, reconciled.stops).contains { lhs, rhs in
                        lhs.pin.place.name != rhs.pin.place.name
                            || lhs.pin.place.address != rhs.pin.place.address
                            || lhs.pin.place.category != rhs.pin.place.category
                            || abs(lhs.pin.coordinate.latitude - rhs.pin.coordinate.latitude) > 1e-6
                            || abs(lhs.pin.coordinate.longitude - rhs.pin.coordinate.longitude) > 1e-6
                    }
                microRouteDraft = reconciled
                if stopsChanged {
                    startMicroRouteCalculation(for: reconciled)
                }
            } else {
                dismissMicroRoute()
            }
        }
    }

    private func dismissMicroRoute() {
        microRouteTask?.cancel()
        microRouteTask = nil
        microRouteSessionID = nil
        microRoutePlan.cancel()
        if microRouteDraft != nil || microRouteEmptyPromptVisible {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                microRouteDraft = nil
                microRouteEmptyPromptVisible = false
            }
        }
    }

    private func focusCamera(on coordinate: CLLocationCoordinate2D) {
        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.0036)
        )
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            camera = .region(region)
            searchRegion = region
        }
    }

    private func openWalkingDirections(to pin: LiveMapPlace) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
        item.name = pin.place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func openNearbyFloatingCard(_ state: LiveOpenNearbyPickerState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(state.hoursUnconfirmed
                         ? copy("Hours unconfirmed", "營業時間待確認", "营业时间待确认", "営業時間未確認", "영업시간 미확인")
                         : state.isEmpty
                            ? copy("Nearby saves", "附近收藏", "附近收藏", "近くの保存済み", "주변 저장 장소")
                            : copy("Open nearby", "附近營業中口袋名單", "附近营业中口袋名单", "近くで営業中", "주변 영업 중"))
                        .accessibilityIdentifier("live.map.openNearby.hours")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    if !state.isEmpty {
                        Text("\(state.displayPosition)/\(state.candidates.count)")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(EditsPalette.card, in: Capsule())
                    }
                }
                Spacer(minLength: 4)
                Button {
                    SaveHaptics.tap()
                    dismissOpenNearbyPicker()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 28, height: 28)
                        .background(EditsPalette.card, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Close open nearby", "關閉附近營業中", "关闭附近营业中", "閉じる", "닫기"))
                .accessibilityIdentifier("live.map.openNearby.close")
            }

            if let candidate = state.current {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: candidate.pin.place.name)
                        .accessibilityIdentifier("live.map.openNearby.name")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)

                    let place = candidate.pin.place
                    let note = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl)
                        .personalNote.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !note.isEmpty {
                        Label(note, systemImage: "note.text")
                            .font(.subheadline)
                            .foregroundStyle(EditsPalette.ink)
                            .lineLimit(2)
                            .accessibilityIdentifier("live.map.openNearby.note")
                    }

                    HStack(spacing: 6) {
                        Label(pickedFromMapCenter
                              ? copy("From map center", "距選區中心", "距选区中心", "選択エリアの中心から", "선택 영역 중심에서")
                              : copy("From you", "距你", "距你", "現在地から", "현재 위치에서"),
                              systemImage: pickedFromMapCenter ? "map" : "location")
                        Text("≈ \(Int(round(candidate.distanceMeters))) m")
                            .monospacedDigit()
                        if let closing = candidate.closingLabel {
                            Text("·")
                            Text(closing)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        if candidate.sourceCount >= 2 {
                            Text("·")
                            Text(copy("\(candidate.sourceCount) sources", "\(candidate.sourceCount) 來源", "\(candidate.sourceCount) 来源", "\(candidate.sourceCount) 件", "\(candidate.sourceCount) 출처"))
                                .monospacedDigit()
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(1)

                    if note.isEmpty && !candidate.topDishes.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                ForEach(candidate.topDishes, id: \.self) { dish in
                                    Text(verbatim: dish)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(EditsPalette.card, in: Capsule())
                                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    } else if note.isEmpty, let highlight = candidate.highlight {
                        Text(verbatim: highlight)
                            .font(.caption)
                            .foregroundStyle(EditsPalette.muted)
                            .lineLimit(2)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        SaveHaptics.tap()
                        selected = candidate.pin
                    } label: {
                        Text(copy("Open details", "查看詳情", "查看详情", "詳細を見る", "상세 보기"))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("live.map.openNearby.openDetail")

                    Button {
                        openWalkingDirections(to: candidate.pin)
                    } label: {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .foregroundStyle(EditsPalette.ink)
                            .background(EditsPalette.card, in: Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Directions", "導航", "导航", "経路", "길찾기"))
                    .accessibilityIdentifier("live.map.openNearby.directions")

                    if state.canShuffle {
                        Button {
                            shuffleOpenNearbyPicker()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.bold))
                                Text(copy("Next pick", "換一家", "换一家", "別の候補", "다른 곳"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(EditsPalette.ink.opacity(0.22), lineWidth: 0.75))
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("live.map.openNearby.next")
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(copy(
                        "No eligible Want to go spots within 1.5 km.",
                        "1.5 公里內沒有合適的「想去」地點。",
                        "1.5 公里内没有合适的“想去”地点。",
                        "1.5 km 以内に条件に合う行きたい場所がありません。",
                        "1.5 km 안에 조건에 맞는 가고 싶은 장소가 없어요."
                    ))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditsPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(copy("Closed places are excluded. Try another area or add a place to visit.",
                              "已排除休息中的店家。試試其他區域，或新增想去的地點。",
                              "已排除休息中的店家。试试其他区域，或添加想去的地点。",
                              "営業時間外の場所は除外されます。別のエリアを見るか行きたい場所を追加してください。",
                              "영업이 끝난 곳은 제외했어요. 다른 지역을 보거나 가고 싶은 장소를 추가하세요."))
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            SaveHaptics.tap()
                            dismissOpenNearbyPicker()
                            if mapVM.places.isEmpty {
                                importStarterPack()
                            } else {
                                onCapture()
                            }
                        } label: {
                            Text(mapVM.places.isEmpty
                                 ? copy("Browse starter spots", "匯入精選清單", "导入精选清单", "おすすめを取り込む", "추천 리스트 가져오기")
                                 : copy("Add a place", "新增地點", "添加地点", "場所を追加", "장소 추가"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(EditsPalette.ink, in: Capsule())
                        }
                        .savvyPressFeedback(prominent: true)
                        .accessibilityIdentifier("live.map.openNearby.emptyAction")

                        if !mapVM.places.isEmpty {
                            Button {
                                SaveHaptics.tap()
                                dismissOpenNearbyPicker()
                                clearFilters()
                            } label: {
                                Text(copy("Show all pins", "看全部收藏", "看全部收藏", "すべて表示", "전체 보기"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(EditsPalette.ink)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(Color.white, in: Capsule())
                                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.map.openNearby.showAll")
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas.opacity(0.97), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.map.openNearby.card")
    }

    private func microRouteFloatingCard(_ draft: LiveMicroRouteDraft) -> some View {
        let totalWalkMinutes: Int = {
            if microRoutePlan.routes.count == draft.stops.count - 1 {
                let totalSeconds = microRoutePlan.routes.reduce(0.0) { $0 + $1.expectedTravelTime }
                return max(1, Int(ceil(totalSeconds / 60.0)))
            }
            return draft.estimatedWalkMinutesBetweenStops.reduce(0, +)
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        Text(copy("Half-day micro-route", "半日順路微行程", "半日顺路微行程", "半日ウォーキングルート", "반나절 도보 코스"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                            .lineLimit(1)
                    }
                    HStack(spacing: 5) {
                        Text(copy("\(draft.stops.count) stops", "\(draft.stops.count) 站", "\(draft.stops.count) 站", "\(draft.stops.count) か所", "\(draft.stops.count)곳"))
                            .monospacedDigit()
                        Text("·")
                        if microRoutePlan.isLoading {
                            Text(copy("Calculating walking route…", "計算步行路線中…", "计算步行路线中…", "徒歩ルートを計算中…", "도보 경로 계산 중…"))
                        } else {
                            Text(copy("Walk ~\(totalWalkMinutes) min total", "總步行約 \(totalWalkMinutes) 分", "总步行约 \(totalWalkMinutes) 分", "合計徒歩約 \(totalWalkMinutes) 分", "총 도보 약 \(totalWalkMinutes)분"))
                                .monospacedDigit()
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    SaveHaptics.tap()
                    dismissMicroRoute()
                } label: {
                    Text(copy("End route", "結束路線", "结束路线", "ルート終了", "경로 종료"))
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(EditsPalette.ink, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.map.microRoute.dismiss")
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(draft.stops.enumerated()), id: \.element.id) { index, stop in
                        Button {
                            SaveHaptics.select()
                            focusCamera(on: stop.pin.coordinate)
                            selected = stop.pin
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text("\(index + 1)")
                                        .font(.caption2.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.white)
                                        .frame(width: 18, height: 18)
                                        .background(EditsPalette.ink, in: Circle())
                                    Text(stop.role.label(language: language.language))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                    Text(stop.scheduledTimeLabel)
                                        .font(.caption2.weight(.medium))
                                        .monospacedDigit()
                                        .foregroundStyle(EditsPalette.muted)
                                        .lineLimit(1)
                                }
                                Text(verbatim: stop.pin.place.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .lineLimit(1)
                                if stop.hasOpeningHoursConflict {
                                    HStack(spacing: 3) {
                                        Image(systemName: "clock.badge.exclamationmark")
                                            .font(.system(size: 10, weight: .semibold))
                                        Text(copy("Check hours", "留意營業時段", "留意营业时段", "営業時間を確認", "영업시간 확인"))
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(EditsPalette.muted)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .frame(minWidth: 132, maxWidth: 176, minHeight: 54, alignment: .leading)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
                            )
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("live.map.microRoute.stop.\(index)")

                        if index < draft.stops.count - 1 {
                            let legMinutes: Int = {
                                if microRoutePlan.routes.indices.contains(index) {
                                    return max(1, Int(ceil(microRoutePlan.routes[index].expectedTravelTime / 60.0)))
                                }
                                return draft.estimatedWalkMinutesBetweenStops.indices.contains(index)
                                    ? draft.estimatedWalkMinutesBetweenStops[index]
                                    : 5
                            }()
                            VStack(spacing: 2) {
                                Image(systemName: "figure.walk")
                                    .font(.caption2.weight(.semibold))
                                Text("\(legMinutes)m")
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(EditsPalette.muted)
                            .accessibilityHidden(true)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas.opacity(0.97), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.map.microRoute.card")
    }

    private var microRouteEmptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(copy("Half-day micro-route", "半日順路微行程", "半日顺路微行程", "半日ウォーキングルート", "반나절 도보 코스"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Button {
                    SaveHaptics.tap()
                    dismissMicroRoute()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 28, height: 28)
                        .background(EditsPalette.card, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("live.map.microRoute.emptyClose")
            }
            Text(copy(
                "Save at least 2 mapped places to generate a walkable half-day route.",
                "收藏至少 2 個已定位地點，就能自動排出一條順路步行微行程。",
                "收藏至少 2 个已定位地点，就能自动排出一条顺路步行微行程。",
                "地図上の場所を2件以上保存すると、半日ウォーキングルートを作成できます。",
                "지도에 표시된 장소를 2곳 이상 저장하면 반나절 도보 코스를 만들 수 있어요."
            ))
            .font(.caption)
            .foregroundStyle(EditsPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                SaveHaptics.tap()
                dismissMicroRoute()
                if mapVM.places.isEmpty {
                    importStarterPack()
                } else {
                    onCapture()
                }
            } label: {
                Text(mapVM.places.isEmpty
                     ? copy("Browse starter spots", "匯入精選清單", "导入精选清单", "おすすめを取り込む", "추천 리스트 가져오기")
                     : copy("Add a place", "新增地點", "添加地点", "場所を追加", "장소 추가"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(EditsPalette.ink, in: Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.map.microRoute.emptyAction")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas.opacity(0.97), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.map.microRoute.emptyCard")
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 28).onEnded { value in
            let horizontal = value.translation.width
            guard abs(horizontal) > abs(value.translation.height) * 1.5, abs(horizontal) > 55 else { return }
            let next: DemoDestination
            switch destination {
            case .saved where horizontal < 0: next = .map
            case .map where horizontal > 0: next = .saved
            case .map where horizontal < 0: next = .friends
            case .friends where horizontal > 0: next = .map
            case .friends where horizontal < 0: next = .trips
            case .trips where horizontal > 0, .mosey where horizontal > 0: next = .friends
            default: return
            }
            navigate(to: next)
        }
    }

    private var mapCanSelect: Bool {
        friendSheet == nil && !showingFriendAlert && LivePlanningModalStateGate.canSelectMapPin(
            isMounted: isMounted,
            scenePhaseActive: scenePhase == .active,
            isMapDestination: destination == .map,
            searchPresented: searchPresented,
            teamPresented: teamPresented,
            reviewInboxPresented: reviewInboxPresented,
            assistantPresented: assistantPresented,
            hasSelectedPlace: selected != nil,
            unifiedAISheetPresented: isUnifiedAISheetPresented,
            proPaywallPresented: showProPaywall
        )
    }

    private var hasActiveSiblingSheet: Bool {
        LivePlanningModalStateGate.hasActiveSiblingSheet(
            hasSelectedPlace: selected != nil,
            searchPresented: searchPresented,
            teamPresented: teamPresented,
            reviewInboxPresented: reviewInboxPresented,
            unifiedAISheetPresented: isUnifiedAISheetPresented,
            assistantPresented: assistantPresented,
            hasTripsLaunchPlan: tripsLaunchPlan != nil
        ) || starterBundlePresented || friendSheet != nil || showingFriendAlert
    }

    private func presentProPaywall(trigger: SavvyPaywallTrigger) {
        if settingsEarExpanded {
            withAnimation(LiveTopRightSettingsEar.transitionAnimation(expanding: false, reduceMotion: reduceMotion)) {
                settingsEarExpanded = false
            }
        }
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
        switch LivePlanningModalStateGate.paywallPresentationAction(hasActiveSiblingSheet: hasActiveSiblingSheet) {
        case .presentImmediately:
            pendingProPaywallTrigger = nil
            paywallTrigger = trigger
            showProPaywall = true
        case .dismissSiblingSheetsThenPresent:
            pendingProPaywallTrigger = trigger
            selected = nil
            friendSheet = nil
            showingFriendAlert = false
            searchPresented = false
            teamPresented = false
            reviewInboxPresented = false
            isUnifiedAISheetPresented = false
            assistantPresented = false
            tripsLaunchPlan = nil
            pendingTripsLaunchPlace = nil
            pendingTripsLaunchCaptureURL = nil
            starterBundlePresented = false
        }
    }

    private func finishSiblingSheetDismissal() {
        _ = flushPendingProPaywallIfReady()
    }

    private func finishTripsLaunchDismissal() {
        if flushPendingProPaywallIfReady() {
            pendingTripsLaunchPlace = nil
            pendingTripsLaunchCaptureURL = nil
            return
        }
        if let link = pendingTripsLaunchCaptureURL {
            pendingTripsLaunchCaptureURL = nil
            pendingTripsLaunchPlace = nil
            guard sessionIsCurrent, scenePhase == .active else { return }
            if let onCaptureLink {
                onCaptureLink(link)
            } else {
                onCapture()
            }
            return
        }
        guard let place = pendingTripsLaunchPlace else { return }
        pendingTripsLaunchPlace = nil
        guard sessionIsCurrent, scenePhase == .active else { return }
        selected = LiveMapPlace.savedDetail(place)
    }

    @discardableResult
    private func flushPendingProPaywallIfReady() -> Bool {
        guard let trigger = pendingProPaywallTrigger else {
            if !hasActiveSiblingSheet {
                NotificationCenter.default.post(name: SaveFirstPlaceSavedNotification.chromeDidClear, object: nil)
            }
            return false
        }
        guard !hasActiveSiblingSheet else { return true }
        pendingProPaywallTrigger = nil
        guard sessionIsCurrent, scenePhase == .active else { return true }
        paywallTrigger = trigger
        showProPaywall = true
        return true
    }

    private func suspendPlanning() {
        friendFeed.clear()
        friendsTabFeed.clear()
        friendPanel = nil
        pendingFriendPin = nil
        pendingMapFriendPin = nil
        lifecycleRevision &+= 1
        guideAccess.invalidate()
        planOperation?.cancel(); plan.suspendForNavigation(); outing.suspendForNavigation()
        microRouteTask?.cancel(); microRouteTask = nil; microRoutePlan.suspendForNavigation()
        cancelUnifiedAI()
        discovery.clear()
        settingsEarExpanded = false
        showSignOutConfirmation = false
        selected = nil
        pendingGuideDestination = nil; guideListToOpen = nil
        pendingProPaywallTrigger = nil
        reviewInboxPresented = false; pendingReviewCandidateID = nil; pendingOpenCaptureFromInbox = false
        starterPackTask?.cancel(); starterPackTask = nil; isImportingStarterPack = false
        starterBundlePresented = false
        assistantPresented = false; pendingAssistantPlaceID = nil; pendingOpenCaptureFromAssistant = false
        tripsLaunchPlan = nil; pendingTripsLaunchPlace = nil; pendingTripsLaunchCaptureURL = nil
    }

    private func performOutingAction(_ action: @escaping @MainActor () async -> Void,
                                    after: (@MainActor () -> Void)? = nil) {
        let ticket = lifecycleRevision
        Task {
            guard ticket == lifecycleRevision, shouldRefreshOuting, sessionIsCurrent, !Task.isCancelled else { return }
            await action()
            guard ticket == lifecycleRevision, shouldRefreshOuting, sessionIsCurrent, !Task.isCancelled else { return }
            if outing.selectedListID == nil && !outing.isLoading && !outing.isWorking { plan.cancel() }
            after?()
        }
    }

    private func reconcilePlan() {
        guard shouldRefreshOuting, sessionIsCurrent else { return }
        if stopSelectionListID != outing.selectedListID {
            selectedStops = []; stopSelectionListID = outing.selectedListID
        }
        selectedStops = selectedStops.filter { id in groupPlaces.contains { $0.id == id } }
        guideAccess.reconcile(plan: plan, outing: outing, places: groupPlaces)
    }

    static func resolvedSearchPinAfterSelection(
        currentSearchPin: LiveMapPlace?,
        resolvedPin: LiveMapPlace,
        fromMapFeature: Bool
    ) -> LiveMapPlace? {
        if fromMapFeature {
            // Native Apple Maps POI tap must NEVER drop a black Savvy searchPin over Apple's native POI.
            return nil
        }
        if resolvedPin.origin == .search {
            return resolvedPin
        }
        return currentSearchPin
    }

    private func focusLiveMapOnReviewCandidateIfNeeded() {
        guard sessionIsCurrent,
              let candidate = mapVM.reviewCandidatesOnMap.first,
              let previewPin = LiveMapPlace.reviewPreview(candidate) else { return }
        destination = .map
        bottomDockMode = .collapsed
        reviewInboxPresented = false
        selected = nil
        searchPin = previewPin
        let region = MKCoordinateRegion(
            center: previewPin.coordinate,
            span: .init(latitudeDelta: 0.009, longitudeDelta: 0.00405)
        )
        camera = .region(region)
        searchRegion = region
    }

    @discardableResult
    private func selectMapPin(_ pin: LiveMapPlace, fromMapFeature: Bool = false) -> String? {
        guard sessionIsCurrent, mapCanSelect else { return nil }
        friendPanel = nil
        if pin.id.hasPrefix("review:") {
            selected = nil
            if let reviewID = UUID(uuidString: String(pin.id.dropFirst("review:".count))),
               let candidate = mapVM.reviewCandidates.first(where: { $0.id == reviewID && $0.status != "source_only" }) {
                mapVM.selectReviewCandidate(candidate)
                return pin.id
            }
            if searchPin?.id == pin.id { searchPin = nil }
            return nil
        }
        // Preserve the public post or the friend's sharing context when its
        // branch is also in the owner's collection.
        let resolved = pin.origin == .search ? (pin.existingSavedProjection(in: mapVM.places) ?? pin) : pin
        searchPin = Self.resolvedSearchPinAfterSelection(
            currentSearchPin: searchPin,
            resolvedPin: resolved,
            fromMapFeature: fromMapFeature
        )
        if let postID = resolved.friendPostID ?? (resolved.id.hasPrefix("post:") ? resolved.id : nil) {
            guard friendsMapActive, friendFeed.filtered.contains(where: { $0.pin.id == postID }) else { return nil }
            friendFeed.refreshForSelection()
            saveError = nil
            friendPanel = .place(postID)
            return resolved.id
        }
        selected = resolved
        return resolved.id
    }

    private var heatZones: [LiveMapHeatZone] {
        guard showsHeatZones else { return [] }
        let publicVenues = exploreState.wantsDiscovery(hasSelectedList: hasActiveCollaborativeList)
            ? (discovery.page?.venues ?? [])
            : []
        let activeSavedPlaces = pins.filter { $0.origin == .saved }.map(\.place)
        return LiveMapHeatZoneEngine.compute(
            discoveryVenues: publicVenues,
            savedPlaces: activeSavedPlaces
        )
    }

    private var activeMapRoutes: [MKRoute] {
        guard microRouteDraft != nil, microRoutePlan.isAccessValidated else { return [] }
        return microRoutePlan.routes
    }

    private var unsavedTrendingSpotlights: [LiveMapTrendingSpotlight] {
        // Deliberately rendered as a subtle ambient layer alongside saved POI stickers on the default
        // overview, while respecting explicit narrowing filters (status, friends, city, field filters,
        // collaborative list isolation, and specific social platform source filters).
        guard usesCanonicalConsensusDiscovery,
              !isActiveListIsolated,
              statusFilter == nil,
              cityFilter == nil,
              activeMapFieldFilters.isEmpty,
              exploreState.sourceFilter != .friends,
              let viewport = discoveryViewport else {
            return []
        }
        let consensusHits = consensusStore.discoveryPlaces(
            in: (minLat: viewport.south, minLng: viewport.west, maxLat: viewport.north, maxLng: viewport.east),
            limit: 48
        )
        return LiveMapTrendingSpotlightEngine.compute(
            consensusHits: consensusHits,
            publicVenues: discovery.page?.venues ?? [],
            savedPlaces: mapVM.places,
            visibleRegion: searchRegion,
            categoryFilter: savedCategory,
            sourceFilter: exploreState.sourceFilter,
            language: language.language
        )
    }

    private var realMap: some View {
        LiveInteractiveMapSurface(
            position: $camera, pins: pins, routes: activeMapRoutes, isInteractive: mapCanSelect,
            activePinID: selected?.id ?? friendPanel?.pinID ?? openNearbyPicker?.current?.pin.id,
            friends: friendsMapActive ? friendFeed.filtered : [],
            publicVenues: exploreState.wantsDiscovery(hasSelectedList: hasActiveCollaborativeList) ? (discovery.page?.venues ?? []) : [],
            consensusStore: usesCanonicalConsensusDiscovery ? consensusStore : nil,
            consensusRevision: usesCanonicalConsensusDiscovery ? consensusStore.revision : 0,
            heatZones: heatZones,
            trendingSpotlights: unsavedTrendingSpotlights,
            savedVenueKeys: savedVenueKeys,
            ownerSubject: ownerSubject, sessionGeneration: sessionGeneration,
            quickScope: $mapQuickScope,
            showsQuickScopeFilter: false,
            showsFriendsScope: canBrowseFriends,
            isFriendsScopeActive: friendFeed.overlayEnabled && canBrowseFriends,
            onToggleFriendsScope: canBrowseFriends ? {
                let next = !friendFeed.overlayEnabled
                if next {
                    dismissedFriendEmptyCard = false
                    if exploreState.sourceFilter != .saved && exploreState.sourceFilter != .all {
                        exploreState.select(.all)
                    }
                }
                friendFeed.setOverlayEnabled(next)
            } : nil,
            friendVisits: friendFeed.filter == .visited,
            onTapBackground: friendPanel == nil ? nil : { friendPanel = nil },
            onSelect: { _ = selectMapPin($0, fromMapFeature: false) },
            onSelectMapFeature: { selectMapPin($0, fromMapFeature: true) },
            onCameraSettled: { _, region in
                if sessionIsCurrent && destination == .map { searchRegion = region }
            }
        )
        .id([ownerSubject, String(sessionGeneration)])
        .ignoresSafeArea()
        .accessibilityIdentifier("live.map")
    }

    private var sectionHeaderTitle: String {
        let base: String = {
            switch destination {
            case .trips: copy("Trips", "旅程", "旅程", "旅行", "여행")
            case .saved: copy("Saved", "收藏", "收藏", "保存済み", "저장됨")
            case .map: copy("Explore", "探索", "探索", "探索", "탐색")
            case .friends: copy("Friends", "朋友", "朋友", "友だち", "친구")
            case .mosey: copy("Memory", "紀錄", "记录", "記録", "기록")
            case .passport: copy("Profile", "個人", "个人", "プロフィール", "프로필")
            }
        }()
        if destination == .map && isActiveListIsolated {
            return "\(base) · \(outing.selectedTitle)"
        }
        if cityFilter != .all && (destination == .saved || destination == .map) {
            return "\(base) · \(cityFilter.displayName(language: language.language))"
        }
        return base
    }

    private var hasActiveScopeFilters: Bool {
        cityFilter != .all || savedCategory != nil || statusFilter != nil
    }

    private var rootHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            if destination == .passport {
                Button {
                    SaveHaptics.tap()
                    navigate(to: previousRootDestination)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Back", "返回", "返回", "戻る", "뒤로"))
                .accessibilityIdentifier("live.passport.back")
                Spacer(minLength: 8)
                Text(copy("Profile", "個人檔案", "个人资料", "プロフィール", "프로필")).font(.system(size: 17, weight: .semibold)).foregroundStyle(EditsPalette.ink)
                Spacer(minLength: 8)
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            } else {
                if destination == .mosey || destination == .saved || destination == .trips {
                    Text(sectionHeaderTitle)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                        .accessibilityIdentifier("live.\(destination.key).headerTitle")
                } else {
                    sectionTitleMenu
                }
                Spacer(minLength: 8).contentShape(Rectangle()).simultaneousGesture(pageSwipe)
                if destination == .mosey {
                    moseySearchToggleButton
                    headerAssistantButton
                } else if destination == .saved {
                    savedSearchToggleButton
                    headerAssistantButton
                } else if destination == .trips {
                    tripsSearchToggleButton
                } else if destination == .map {
                    LiveMapWeatherCard(area: weatherArea,
                                       forecast: appliedWeatherArea == weatherArea ? mapForecast : nil)
                        .id(weatherArea)
                    headerAssistantButton
                    if pendingReviewCount > 0 {
                        reviewInboxBadgeButton(floating: true)
                    }
                }
                profileAvatarButton
            }
        }
        .frame(height: 44)
    }

    private var tripsSearchToggleButton: some View {
        Button {
            SaveHaptics.tap()
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : SavvyMoseyHomeView.liquidGlassSpring) {
                bottomDockMode.dismiss()
                tripsSearchVisible.toggle()
                if !tripsSearchVisible { tripsQuery = "" }
            }
        } label: {
            Image(systemName: tripsSearchVisible ? "xmark" : "magnifyingglass")
                .font(.system(size: tripsSearchVisible ? 15 : 18, weight: tripsSearchVisible ? .semibold : .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 34, height: 34)
                .background(tripsSearchVisible ? EditsPalette.activePill : Color.clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Search Trips", "搜尋旅程", "搜索旅程", "旅行を検索", "여행 검색"))
        .accessibilityIdentifier("live.trips.search.toggle")
    }

    private var moseySearchToggleButton: some View {
        Button {
            SaveHaptics.tap()
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : SavvyMoseyHomeView.liquidGlassSpring) {
                bottomDockMode.dismiss()
                moseySearchVisible.toggle()
                if !moseySearchVisible { moseyQuery = "" }
            }
        } label: {
            Image(systemName: moseySearchVisible ? "xmark" : "magnifyingglass")
                .font(.system(size: moseySearchVisible ? 15 : 18, weight: moseySearchVisible ? .semibold : .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 34, height: 34)
                .background(moseySearchVisible ? EditsPalette.activePill : Color.clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Search Memory", "搜尋紀錄", "搜索记录", "記録を検索", "기록 검색"))
        .accessibilityIdentifier("live.mosey.search.toggle")
    }

    private var headerAssistantButton: some View {
        Button {
            SaveHaptics.tap()
            bottomDockMode.dismiss()
            assistantPresented = true
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Savvy AI assistant", "Savvy AI 助理", "Savvy AI 助手", "Savvy AI アシスタント", "Savvy AI 어시스턴트"))
        .accessibilityIdentifier("live.ai.open")
    }

    private var savedSearchToggleButton: some View {
        Button {
            SaveHaptics.tap()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                bottomDockMode.dismiss()
                savedSearchVisible.toggle()
                if !savedSearchVisible { savedQuery = "" }
            }
        } label: {
            Image(systemName: savedSearchVisible ? "xmark" : "magnifyingglass")
                .font(.system(size: savedSearchVisible ? 15 : 18, weight: savedSearchVisible ? .semibold : .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 34, height: 34)
                .background(savedSearchVisible ? EditsPalette.activePill : Color.clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Search Saved", "搜尋收藏", "搜索收藏", "保存済みを検索", "저장한 장소 검색"))
        .accessibilityIdentifier("live.library.search.toggle")
    }

    private var savedUtilityMenu: some View {
        let profileSummary = LiveProfileShareSummary.text(places: mapVM.places, language: language.language)
        return Menu {
            if pendingReviewCount > 0 {
                Button { reviewInboxPresented = true } label: {
                    Label(copy("To review (\(pendingReviewCount))", "待確認 (\(pendingReviewCount))", "待确认 (\(pendingReviewCount))", "確認待ち (\(pendingReviewCount))", "확인 대기 (\(pendingReviewCount))"), systemImage: "tray.full")
                }
            }
            Section(copy("City", "城市", "城市", "都市", "도시")) {
                ForEach(LiveCityFilter.allCases) { option in
                    Button { selectCityFilter(option) } label: {
                        if cityFilter == option {
                            Label(option.displayName(language: language.language), systemImage: "checkmark")
                        } else {
                            Text(option.displayName(language: language.language))
                        }
                    }
                }
            }
            Section(copy("Share", "分享", "分享", "共有", "공유")) {
                ShareLink(item: profileSummary, subject: Text(copy("My Savvy Map", "我的 Savvy 地圖", "我的 Savvy 地图", "マイ Savvy マップ", "내 Savvy 지도"))) {
                    Label(copy("Share profile", "分享個人檔案", "分享个人资料", "プロフィールを共有", "프로필 공유"), systemImage: "person.crop.circle")
                }
            }
            if hasActiveScopeFilters {
                Button(role: .destructive) { clearFilters() } label: {
                    Label(copy("Clear filters", "清除全部篩選", "清除全部筛选", "フィルターをすべて解除", "필터 모두 지우기"), systemImage: "xmark.circle")
                }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 44, height: 44)
                if pendingReviewCount > 0 {
                    Circle()
                        .fill(EditsPalette.ink)
                        .frame(width: 7, height: 7)
                        .offset(x: -9, y: 10)
                }
            }
            .contentShape(Circle())
        }
        .accessibilityLabel(
            pendingReviewCount > 0
                ? copy("Sort, city and review", "篩選、城市與待確認", "筛选、城市与待确认", "絞り込み・都市・確認待ち", "필터, 도시 및 확인 대기")
                : copy("City and share", "城市與分享", "城市与分享", "都市と共有", "도시 및 공유")
        )
        .accessibilityIdentifier("live.review.inbox.open")
    }

    private var sectionTitleMenu: some View {
        Menu {
            Section(copy("City", "城市", "城市", "都市", "도시")) {
                ForEach(LiveCityFilter.allCases) { option in
                    Button { selectCityFilter(option) } label: {
                        if cityFilter == option {
                            Label(option.displayName(language: language.language), systemImage: "checkmark")
                        } else {
                            Text(option.displayName(language: language.language))
                        }
                    }
                }
            }
            if destination == .saved || destination == .map {
                Menu {
                    LiveCategoryMenuOptions(selected: savedCategory) { savedCategory = $0 }
                } label: {
                    Label(savedCategory?.displayName(language: language.language) ?? copy("Category", "分類", "分类", "カテゴリー", "카테고리"),
                          systemImage: savedCategory?.iconName ?? "square.grid.2x2")
                }

                Menu {
                    LiveStatusMenuOptions(selected: statusFilter) { statusFilter = $0 }
                } label: {
                    Label(statusFilter == .visited
                          ? copy("Visited", "去過", "去过", "訪問済み", "방문함")
                          : (statusFilter == .wantToGo ? copy("Want to go", "想去", "想去", "行きたい", "가고 싶음") : copy("Visit status", "想去・去過", "想去·去过", "行きたい・訪問済み", "가고 싶음·방문함")),
                          systemImage: statusFilter == .visited ? "checkmark.circle.fill" : "bookmark")
                }
            }
            if destination == .map {
                Section(copy("Field filters", "現場篩選", "现场筛选", "現地フィルター", "현장 필터")) {
                    ForEach(LiveMapFieldFilter.allCases) { filter in
                        let selected = activeMapFieldFilters.contains(filter)
                        Button {
                            SaveHaptics.select()
                            if selected {
                                activeMapFieldFilters.remove(filter)
                            } else {
                                activeMapFieldFilters.insert(filter)
                            }
                        } label: {
                            Label(
                                filter.title(language: language.language),
                                systemImage: selected ? "checkmark.circle.fill" : filter.iconName
                            )
                        }
                        .accessibilityIdentifier("live.map.menu.fieldFilter.\(filter.rawValue)")
                    }
                }
                Button {
                    SaveHaptics.select()
                    showsHeatZones.toggle()
                } label: {
                    Label(
                        copy("Heat zones", "熱議區", "热议区", "話題エリア", "인기 구역"),
                        systemImage: showsHeatZones ? "checkmark.circle.fill" : "flame"
                    )
                }
                .accessibilityIdentifier("live.map.heatZones.toggle")
            }
            if destination == .map && exploreState.wantsDiscovery(hasSelectedList: hasActiveCollaborativeList) {
                if discovery.unavailable || discovery.paginationFailed {
                    Button {
                        discoveryReload &+= 1
                    } label: {
                        Label(copy("Reload posts", "重新載入貼文", "重新加载帖子", "投稿を再読み込み", "게시물 다시 불러오기"), systemImage: "arrow.clockwise")
                    }
                } else if discovery.page?.nextCursor != nil {
                    Button {
                        Task { await discovery.loadMore() }
                    } label: {
                        Label(copy("More posts", "更多貼文", "更多帖子", "さらに投稿を見る", "게시물 더 보기"), systemImage: "plus.circle")
                    }
                }
            }
            if hasActiveScopeFilters {
                Button(role: .destructive) { clearFilters() } label: {
                    Label(copy("Clear filters", "清除全部篩選", "清除全部筛选", "フィルターをすべて解除", "필터 모두 지우기"), systemImage: "xmark.circle")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(sectionHeaderTitle)
                    .font(.system(size: destination == .map ? 17 : 24, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(EditsPalette.muted)
            }
            .foregroundStyle(EditsPalette.ink)
            .padding(.horizontal, destination == .map ? 12 : 0)
            .frame(height: destination == .map ? 36 : 44)
            .background {
                if destination == .map {
                    Capsule()
                        .fill(Color.white.opacity(0.94))
                        .overlay(Capsule().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(sectionHeaderTitle)
        .accessibilityIdentifier("live.filter.city")
    }

    private func reviewInboxBadgeButton(floating: Bool) -> some View {
        Button {
            SaveHaptics.tap()
            reviewInboxPresented = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "tray.full")
                    .font(.system(size: floating ? 15 : 17, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: floating ? 34 : 36, height: floating ? 34 : 36)
                    .background {
                        if floating {
                            Circle()
                                .fill(Color.white.opacity(0.94))
                                .overlay(Circle().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                        }
                    }
                Text(min(pendingReviewCount, 99), format: .number)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                    .background(EditsPalette.ink, in: Capsule())
                    .offset(x: 4, y: -3)
            }
            .padding(.top, 3).padding(.trailing, 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("To review, \(pendingReviewCount) pending clues", "待確認，共 \(pendingReviewCount) 則線索", "待确认，共 \(pendingReviewCount) 条线索", "確認待ち、手がかり \(pendingReviewCount) 件", "확인 대기, 단서 \(pendingReviewCount)개"))
        .accessibilityIdentifier("live.review.inbox.open")
    }

    private var headerShareMenu: some View {
        let profileSummary = LiveProfileShareSummary.text(places: mapVM.places, language: language.language)
        return ShareLink(item: profileSummary, subject: Text(copy("My Savvy Map", "我的 Savvy 地圖", "我的 Savvy 地图", "マイ Savvy マップ", "내 Savvy 지도"))) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Share profile", "分享個人檔案", "分享个人资料", "プロフィールを共有", "프로필 공유"))
        .accessibilityIdentifier("live.header.share")
    }

    private var profileAvatarButton: some View {
        Button {
            SaveHaptics.tap()
            bottomDockMode.dismiss()
            onOpenAccount()
        } label: {
            ZStack {
                Circle().fill(EditsPalette.card)
                Image(systemName: "person.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
            }
            .frame(width: 30, height: 30)
            .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .savvyPressFeedback()
        .accessibilityLabel(copy("Profile and account", "個人檔案與帳號", "个人资料与账号", "プロフィールとアカウント", "프로필 및 계정"))
        .accessibilityIdentifier("demo.tab.passport")
        .simultaneousGesture(pageSwipe)
    }

    private func openTripListOnMap(_ listID: UUID) {
        friendPanel = nil
        activeMapFieldFilters = []
        dismissOpenNearbyPicker()
        dismissMicroRoute()
        exploreState.openTripList()
        guideListToOpen = listID
        navigate(to: .map)
        performOutingAction { await outing.selectList(listID) }
    }

    private func openCityOnMap(_ city: LiveCityFilter) {
        exploreState.select(.saved)
        selectCityFilter(city)
        navigate(to: .map)
    }

    private func openCityInSaved(_ city: LiveCityFilter) {
        selectCityFilter(city)
        navigate(to: .saved)
    }

    static let bottomTabOrder: [DemoDestination] = [.saved, .map, .friends, .trips]

    // Clean 4-Tab Expandable Liquid Glass capsule: Saved / Map / Friends / Trips.
    private var bottomTabPill: some View {
        let tabs: [(DemoDestination, String, String, String)] = [
            (.saved, copy("Saved", "收藏", "收藏", "保存済み", "저장됨"), "bookmark", "bookmark.fill"),
            (.map, copy("Map", "地圖", "地图", "マップ", "지도"), "map", "map.fill"),
            (.friends, copy("Friends", "朋友", "朋友", "友だち", "친구"), "person.2", "person.2.fill"),
            (.trips, copy("Trips", "旅程", "旅程", "旅行", "여행"), "suitcase", "suitcase.fill"),
        ]
        return HStack(spacing: 2) {
            ForEach(tabs, id: \.0) { tab, title, icon, selectedIcon in
                let isSelected = (destination == tab) || (tab == .trips && destination == .mosey)
                Button {
                    SaveHaptics.select()
                    navigate(to: tab)
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(EditsPalette.activePill)
                                .matchedGeometryEffect(id: "activeTabCapsule", in: tabIndicatorNS)
                        }
                        Image(systemName: isSelected ? selectedIcon : icon)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.ink.opacity(0.76))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .contentShape(Capsule())
                }
                .savvyPressFeedback()
                .accessibilityLabel(title)
                .accessibilityFocused($focusedDestination, equals: tab)
                .accessibilityIdentifier("demo.tab.\(tab.key)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    }

    private func navigate(to value: DemoDestination) {
        let resolved: DemoDestination
        if value == .mosey {
            journeySubmode = .mosey
            resolved = .trips
        } else {
            resolved = value
        }
        guard destination != resolved else { return }
        settingsEarExpanded = false
        let switchesTabs = destination != .passport && resolved != .passport
        let pageAnimation: Animation? = switchesTabs && !reduceMotion
            ? SavvyMoseyHomeView.liquidGlassSpring
            : nil
        withAnimation(pageAnimation) { destination = resolved }
    }

    private func friendsPage(width: CGFloat, height: CGFloat) -> some View {
        LiveFriendsTabView(
            feed: friendsTabFeed,
            mapVM: mapVM,
            filter: $friendsTabFilter,
            selectedAuthorID: $friendsTabSelectedAuthorID,
            trendingSpotlights: friendsTrendingSpotlights,
            reminders: friendReminders,
            referralURL: myReferralURL,
            alreadySaved: { pin in
                ownedSavedPlace(matchingFriendOrDiscoveryPin: pin) != nil
            },
            savingPinID: savingPinID,
            saveError: saveError,
            onOpenConnections: {
                friendSheet = .connections
            },
            onOpenReminders: {
                if friendReminders != nil {
                    friendSheet = .reminders
                }
            },
            onSavePost: { post in
                if let mine = ownedSavedPlace(matchingFriendOrDiscoveryPin: post.pin) {
                    selected = LiveMapPlace.savedDetail(mine)
                } else {
                    saveFriendPost(post.pin, source: friendsTabFeed)
                }
            },
            onViewPostOnMap: { post in
                viewFriendPostOnMap(post)
            },
            onSaveSpotlight: { spotlight in
                saveTrendingSpotlight(spotlight)
            },
            onViewSpotlightOnMap: { spotlight in
                viewTrendingSpotlightOnMap(spotlight)
            },
            onExploreMap: {
                navigate(to: .map)
            },
            onRefresh: {
                await refreshFriendsTabData(forceFollowed: true)
            }
        )
        .frame(width: width, height: height, alignment: .top)
        .background(EditsPalette.canvas.ignoresSafeArea())
    }

    private func ownedSavedPlace(matchingFriendOrDiscoveryPin pin: LiveMapPlace) -> Place? {
        if let friendKey = SaveFriendReminderPoint.key(pin.place),
           let mine = mapVM.places.first(where: { SaveFriendReminderPoint.key($0) == friendKey }) {
            return mine
        }
        if let venueKey = LivePublicDiscoveryVenueKey(savedPlace: pin.place),
           let mine = mapVM.places.first(where: { LivePublicDiscoveryVenueKey(savedPlace: $0) == venueKey }) {
            return mine
        }
        return nil
    }

    private func refreshFriendsTabData(forceFollowed: Bool = false) async {
        guard friendsTabActive else { return }
        await friendsTabFeed.refresh()
        guard !Task.isCancelled, sessionIsCurrent else { return }
        await mapVM.refreshFollowedFriends(query: "", force: forceFollowed)
        guard !Task.isCancelled, sessionIsCurrent else { return }
        if myReferralURL == nil {
            myReferralURL = await mapVM.myReferralURL()
        }
    }

    private func viewFriendPostOnMap(_ post: LiveFriendMapPlace) {
        guard sessionIsCurrent else { return }
        dismissedFriendEmptyCard = false
        guideListToOpen = nil
        if outing.hasSelectedOrPendingListIntent {
            outing.deactivate()
        }
        if exploreState.sourceFilter != .saved && exploreState.sourceFilter != .all {
            exploreState.select(.all)
        }
        friendFeed.authorID = nil
        friendFeed.filter = post.isRecommended ? .recommended : (post.hasVisited ? .visited : .all)
        if !friendFeed.overlayEnabled {
            friendFeed.setOverlayEnabled(true)
        }
        pendingMapFriendPin = post.pin
        hasOpenedMap = true
        navigate(to: .map)
        focusCamera(on: post.pin.coordinate)
        if friendFeed.filtered.contains(where: { $0.pin.id == post.pin.id }) {
            pendingMapFriendPin = nil
            friendPanel = .place(post.pin.id)
        }
    }

    private func viewTrendingSpotlightOnMap(_ spotlight: LiveMapTrendingSpotlight) {
        guard sessionIsCurrent else { return }
        hasOpenedMap = true
        navigate(to: .map)
        focusCamera(on: spotlight.coordinate)
        selected = spotlight.pin
    }

    private func saveTrendingSpotlight(_ spotlight: LiveMapTrendingSpotlight) {
        guard sessionIsCurrent else { return }
        if let existing = ownedSavedPlace(matchingFriendOrDiscoveryPin: spotlight.pin) {
            selected = LiveMapPlace.savedDetail(existing)
            return
        }
        if spotlight.pin.confirmationCandidate != nil {
            selected = spotlight.pin
            save(spotlight.pin)
        } else {
            selected = spotlight.pin
        }
    }

    private func unifiedJourneyPage(width: CGFloat, height: CGFloat) -> some View {
        Group {
            if journeySubmode == .mosey {
                SavvyMoseyHomeView(
                    places: mapVM.places,
                    isActive: (destination == .trips || destination == .mosey) && journeySubmode == .mosey && scenePhase == .active,
                    onOpen: { place in
                        selected = LiveMapPlace.savedDetail(place)
                    },
                    onCapture: onCapture,
                    ownerSubject: ownerSubject,
                    onCheckIn: { place, note in
                        try await checkInToday(place: place, note: note)
                    },
                    isSearchVisible: $moseySearchVisible,
                    searchQuery: $moseyQuery,
                    selectedSegment: $moseySegment,
                    selectedBadgeID: $moseySelectedBadgeID,
                    showCheckInSheet: $moseyShowCheckInSheet,
                    visitDatesVersion: moseyVisitDatesVersion
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
            } else {
                tripsPage
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .background(EditsPalette.canvas.ignoresSafeArea())
    }

    private func friendSettings(_ route: LiveFriendSheet) -> some View {
        NavigationStack {
            Group {
                if route == .connections {
                    LiveFriendConnections(
                        mapVM: mapVM,
                        feed: destination == .friends ? friendsTabFeed : friendFeed,
                        reminders: friendReminders
                    )
                } else if let manager = friendReminders {
                    LiveFriendReminderSettings(manager: manager, owner: ownerSubject)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(copy("Done", "完成", "完成", "完了", "완료")) { friendSheet = nil }
                    .accessibilityIdentifier("friends.settings.close")
            }
        }
    }

    private var friendFilterAction: (() -> Void)? {
        guard canBrowseFriends, friendFeed.available else { return nil }
        return {
            guard canBrowseFriends, friendFeed.available, sessionIsCurrent else { return }
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
            friendPanel = .filters
        }
    }

    private func friendMapCard(_ panel: LiveFriendPanel) -> some View {
        LiveFriendMapCard(panel: panel, feed: friendFeed, reminders: friendReminders, alreadySaved: isOwnedFriendVenue,
            isSaving: savingPinID != nil, saveError: saveError, open: { friendSheet = $0 }, close: { friendPanel = nil },
            onSave: { pin in
                if let key = SaveFriendReminderPoint.key(pin.place),
                   let mine = mapVM.places.first(where: { SaveFriendReminderPoint.key($0) == key }) {
                    friendPanel = nil
                    selected = LiveMapPlace.savedDetail(mine)
                } else { saveFriendPost(pin, source: friendFeed) }
            }, onDirections: { openWalkingDirections(to: $0) })
    }

    private func finishFriendBrowser() {
        defer { pendingFriendPin = nil }
        guard !flushPendingProPaywallIfReady(), friendsMapActive,
              let pin = pendingFriendPin, friendFeed.filtered.contains(where: { $0.pin.id == pin.id }) else { return }
        focusCamera(on: pin.coordinate)
        _ = selectMapPin(pin)
    }

    private var mapControls: some View {
        LiveMapLocationControl(position: $camera, ownerSubject: ownerSubject,
                               sessionGeneration: sessionGeneration)
    }

    private var placesStillBootstrapping: Bool {
        mapVM.isLoading || (!mapVM.hasLoadedPlaces && mapVM.places.isEmpty)
    }

    private var tripsPage: some View {
        LiveTripsHomeView(
            places: mapVM.places,
            isLoadingPlaces: placesStillBootstrapping,
            outing: outing,
            pendingReviewCount: pendingReviewCount,
            onOpenListOnMap: openTripListOnMap,
            onOpenCityOnMap: openCityOnMap,
            onOpenCityInSaved: openCityInSaved,
            onManageTrips: { teamPresented = true },
            onOpenReviewInbox: { reviewInboxPresented = true },
            onCapture: onCapture,
            onOpenPlace: { place in
                selected = LiveMapPlace.savedDetail(place)
            },
            onImportStarterPack: importStarterPack,
            isImportingStarterPack: isImportingStarterPack,
            isSearchVisible: $tripsSearchVisible,
            searchQuery: $tripsQuery
        )
    }

    private var savedPage: some View {
        LivePlanningLibraryView(
            places: mapVM.places,
            isLoading: placesStillBootstrapping,
            onOpen: { place in
                selected = LiveMapPlace.savedDetail(place)
            },
            onCapture: onCapture,
            onCapturePhoto: onCapturePhoto,
            onDeletePlace: deleteSavedPlace,
            sharedQuery: $savedQuery,
            isActive: destination == .saved && !reviewInboxPresented && !starterBundlePresented && !assistantPresented && !teamPresented && selected == nil && !isUnifiedAISheetPresented && !showProPaywall,
            isSearchBarVisible: savedSearchVisible,
            onDismissSearch: { savedSearchVisible = false },
            category: savedCategory,
            city: cityFilter,
            status: statusFilter,
            onSelectCategory: { savedCategory = $0 },
            onSelectStatus: { statusFilter = $0 },
            onClearCity: { cityFilter = .all },
            onClearFilters: clearFilters,
            onImportStarterPack: importStarterPack,
            isImportingStarterPack: isImportingStarterPack,
            onRefresh: {
                guard sessionIsCurrent, scenePhase == .active, destination == .saved,
                      saveOperation == nil, !isImportingStarterPack else { return }
                await mapVM.refreshSavedPlaces()
            }
        )
    }

    private func importStarterPack() {
        guard sessionIsCurrent, !isImportingStarterPack else { return }
        dismissUnifiedSearchAndKeyboard()
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
        starterBundlePresented = true
    }

    private func importStarterCandidates(_ candidates: [SaveMapCandidate]) {
        guard sessionIsCurrent, !isImportingStarterPack, !candidates.isEmpty else { return }
        isImportingStarterPack = true
        let activeOwner = ownerSubject
        let activeGen = sessionGeneration
        starterPackTask = Task { @MainActor in
            defer {
                isImportingStarterPack = false
                starterPackTask = nil
                starterBundlePresented = false
            }
            for candidate in candidates {
                guard !Task.isCancelled, sessionIsCurrent else { break }
                do {
                    _ = try await LiveMapConfirmation.save(
                        candidate,
                        using: mapVM,
                        ownerSubject: activeOwner,
                        sessionGeneration: activeGen
                    )
                } catch ReviewCandidateError.alreadySavedMapStamp {
                    continue
                } catch is SavePlaceLimitError {
                    break
                } catch {
                    continue
                }
            }
        }
    }

    private var passport: some View {
        LivePlanningPassportView(
            places: mapVM.places,
            pendingReviewCount: pendingReviewCount,
            activeTripTitle: outing.selectedListID != nil ? outing.selectedTitle : nil,
            activeTripShareURL: outing.shareURL,
            onOpenReviewInbox: { reviewInboxPresented = true },
            onManageTrips: { teamPresented = true },
            onOpenLibrary: { navigate(to: .saved) },
            onOpenAccount: onOpenAccount,
            onOpenPro: {
                presentProPaywall(trigger: .passport)
            }
        )
    }

    private var outingPanel: some View {
        let memberCount = outing.members.count
        let placeCount = outing.items.count
        let unmappedCount = outing.unmappedItemCount + outing.items.count - groupPlaces.count
        let stopCount = selectedStops.count
        return VStack(alignment: .leading, spacing: 10) {
            if canShowPlan {
                LiveGuidePanel(title: outing.selectedTitle, plan: plan,
                               onManage: { teamPresented = true }, onSelect: selectGuideStop)
            }
            else {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(outing.selectedListID == nil ? copy("Plan together", "一起出遊", "一起出游", "一緒に計画", "함께 계획하기") : outing.selectedTitle)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                        Text(outing.selectedListID == nil
                             ? copy("Choose a shared list and invite friends to add places.", "選擇共同清單，邀朋友一起加入地點。", "选择共享清单，邀请朋友一起添加地点。", "共有リストを選んで、友だちを招待して場所を追加しましょう。", "공유 리스트를 선택하고 친구를 초대해 장소를 추가해 보세요.")
                             : copy("\(memberCount) \(memberCount == 1 ? "member" : "members") · \(placeCount) \(placeCount == 1 ? "place" : "places")",
                                    "\(memberCount) 位成員 · \(placeCount) 個地點",
                                    "\(memberCount) 位成员 · \(placeCount) 个地点",
                                    "メンバー \(memberCount) 人・場所 \(placeCount) 件",
                                    "멤버 \(memberCount)명 · 장소 \(placeCount)곳"))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                    }
                    Spacer()
                    Button {
                        SaveHaptics.tap()
                        teamPresented = true
                    } label: {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Shared lists and members", "共同清單與成員", "共享清单与成员", "共有リストとメンバー", "공유 리스트 및 멤버")).accessibilityIdentifier("live.team")
                }
                if outing.selectedListID == nil {
                    HStack(spacing: 8) {
                        ForEach([false, true], id: \.self) { visitedOnly in
                            let isSelected = friendsVisitedOnly == visitedOnly
                            Button {
                                SaveHaptics.select()
                                friendsVisitedOnly = visitedOnly
                            } label: {
                                Label(visitedOnly ? copy("Visited", "朋友去過", "朋友去过", "訪問済み", "방문함") : copy("Shared", "朋友分享", "朋友分享", "共有", "공유됨"),
                                      systemImage: visitedOnly ? (isSelected ? "checkmark.seal.fill" : "checkmark.seal") : (isSelected ? "person.2.fill" : "person.2"))
                                    .font(.caption.weight(isSelected ? .bold : .semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                                    .background(isSelected ? EditsPalette.ink : EditsPalette.card,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(isSelected ? Color.clear : EditsPalette.hairline, lineWidth: 0.75)
                                    )
                            }.savvyPressFeedback()
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                if outing.isLoading || outing.isWorking { ProgressView(copy("Loading shared lists…", "連線共同清單…", "正在连接共享清单…", "共有リストを読み込み中…", "공유 리스트 불러오는 중…")) }
                if outing.error != nil {
                    Label(copy("Couldn’t complete this outing action. Try again.", "無法完成此次出遊操作，請重試。", "无法完成此次出游操作，请重试。", "この操作を完了できませんでした。もう一度お試しください。", "이 작업을 완료하지 못했어요. 다시 시도해 주세요."), systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.saveError)
                    Button(copy("Try again", "重新載入", "重新加载", "もう一度試す", "다시 시도")) {
                        SaveHaptics.tap()
                        performOutingAction { await outing.refresh() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(minHeight: 44)
                }
                if outing.notice != nil {
                    Text(copy("Your change was submitted. Reload the shared list to confirm it.", "你的變更已提交，請重新讀取共同清單以確認。", "你的更改已提交，请重新加载共享清单以确认。", "変更を送信しました。共有リストを再読み込みして確認してください。", "변경 사항이 제출되었어요. 공유 리스트를 새로고침해 확인하세요."))
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                    Button(copy("Reload shared list", "重新讀取共同清單", "重新加载共享清单", "共有リストを再読み込み", "공유 리스트 새로고침")) {
                        SaveHaptics.tap()
                        performOutingAction { await outing.refresh() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .disabled(outing.isLoading || outing.isWorking).frame(minHeight: 44)
                }
                if outing.selectedListID == nil, outing.feedError != nil {
                    Label(copy("Couldn’t load friends’ shared places. Try again later.", "暫時無法載入朋友分享的地點，請稍後再試。", "暂时无法加载朋友分享的地点，请稍后再试。", "友だちが共有した場所を読み込めませんでした。しばらくしてからお試しください。", "친구가 공유한 장소를 불러오지 못했어요. 잠시 후 다시 시도해 주세요."), systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.saveError)
                }
                if unmappedCount > 0 {
                    Text(copy("\(unmappedCount) \(unmappedCount == 1 ? "place has" : "places have") no supported map coordinates and remain in the list.", "\(unmappedCount) 筆地點尚無可顯示的座標，仍保留於共同清單。", "\(unmappedCount) 个地点暂无可显示的坐标，仍保留在共享清单中。", "\(unmappedCount) 件の場所は地図座標が未対応のため、リスト内に保持されています。", "\(unmappedCount)개 장소는 표시할 지도 좌표가 없어 공유 리스트에 유지됩니다."))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                }
                if plan.error != nil {
                    Label(copy("Apple Maps couldn’t find walking routes. Try again or open directions.", "Apple 地圖無法找到步行路線，請重試或直接開啟導航。", "Apple 地图未能找到步行路线，请重试或直接打开导航。", "Apple マップで徒歩ルートを見つけられませんでした。再試行するか経路案内を開いてください。", "Apple 지도에서 도보 경로를 찾지 못했어요. 다시 시도하거나 길찾기를 열어 보세요."), systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.saveError)
                }
                if plan.isLoading { ProgressView(copy("Finding walking routes…", "向 Apple Maps 查詢步行路線…", "正在向 Apple 地图查询步行路线…", "Apple マップで徒歩ルートを検索中…", "Apple 지도에서 도보 경로 찾는 중…")) }
                ScrollView {
                    VStack(spacing: 8) {
                        if outing.selectedListID == nil {
                            ForEach(friendEntries) { friend in
                                Button {
                                    SaveHaptics.tap()
                                    selected = friend.pin
                                } label: { venueRow(name: friend.pin.place.name, address: friend.pin.place.address, symbol: friend.pin.place.category.iconName, suffix: friend.statusTitle(language.language)) }
                                    .savvyPressFeedback()
                            }
                            if friendPlaces.isEmpty, !outing.isLoading {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: friendsVisitedOnly ? "checkmark.seal" : "person.2")
                                        .font(.headline)
                                        .foregroundStyle(EditsPalette.muted)
                                    Text(friendsVisitedOnly
                                         ? copy("No shared visited places yet.", "還沒有朋友分享去過的地點。", "还没有朋友分享去过的地点。", "友だちが共有した訪問済みの場所はまだありません。", "친구가 공유한 방문 장소가 아직 없어요.")
                                         : copy("No shared places yet. Create a list or join with an invite code.", "還沒有朋友分享的地點。先建立共同清單或用邀請碼加入。", "还没有可显示的朋友分享，可以先创建共享清单或用邀请码加入。", "共有された場所はまだありません。リストを作成するか招待コードで参加してください。", "공유된 장소가 아직 없어요. 리스트를 만들거나 초대 코드로 참여해 보세요."))
                                        .font(.subheadline)
                                        .foregroundStyle(EditsPalette.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(EditsPalette.hairline, lineWidth: 0.75)
                                )
                            }
                        } else {
                            let groupPinsByID = Dictionary(uniqueKeysWithValues: groupPlaces.map { ($0.id, $0) })
                            ForEach(sortedOutingItems) { item in
                                if let listID = outing.selectedListID,
                                   let pin = groupPinsByID["list:\(listID.uuidString):\(item.id.uuidString)"] {
                                    HStack(spacing: 8) {
                                        Button {
                                            SaveHaptics.tap()
                                            selected = pin
                                        } label: {
                                            collaborativeVenueRow(item: item)
                                        }
                                        .savvyPressFeedback()

                                        collaborativeHeartVoteButton(for: item)

                                        Button {
                                            SaveHaptics.select()
                                            toggleStop(pin.id)
                                        } label: {
                                            Image(systemName: selectedStops.contains(pin.id) ? "checkmark.circle.fill" : "plus.circle")
                                                .font(.system(size: 24, weight: selectedStops.contains(pin.id) ? .semibold : .regular))
                                                .frame(width: 44, height: 48)
                                        }
                                        .savvyPressFeedback()
                                        .foregroundStyle(selectedStops.contains(pin.id) ? EditsPalette.ink : EditsPalette.muted)
                                        .disabled(plan.isLoading)
                                    }
                                }
                            }
                            if groupPlaces.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.headline)
                                        .foregroundStyle(EditsPalette.muted)
                                    Text(copy("Add places from your collection or search to start planning.", "這份清單還沒有可放上地圖的地點。可從個人收藏或搜尋結果加入。", "这份清单还没有可放到地图上的地点，可从个人收藏或搜索结果中添加。", "コレクションや検索から場所を追加して計画を始めましょう。", "저장 목록이나 검색에서 장소를 추가해 계획을 시작해 보세요."))
                                        .font(.subheadline)
                                        .foregroundStyle(EditsPalette.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(EditsPalette.hairline, lineWidth: 0.75)
                                )
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if plan.stops.isEmpty && !outing.isLoading && !outing.isWorking {
                let canBuildRoute = stopCount >= 2 && !plan.isLoading
                let ctaTitle = stopCount == 0
                    ? copy("Choose places · up to 6 stops", "選擇出遊地點 · 最多 6 站", "选择出游地点 · 最多 6 站", "場所を選択・最大 6 か所", "장소 선택 · 최대 6곳")
                    : copy("Plan route · \(stopCount) \(stopCount == 1 ? "stop" : "stops")", "安排順路路線 · \(stopCount) 站", "安排顺路路线 · \(stopCount) 站", "ルートを作成・\(stopCount) か所", "경로 계획 · \(stopCount)곳")
                Button {
                    SaveHaptics.tap()
                    guard let listID = outing.selectedListID else { return }
                    let values = selectedStops.compactMap { id in groupPlaces.first { $0.id == id } }
                    planOperation?.cancel()
                    planOperation = Task {
                        guard shouldRefreshOuting, !Task.isCancelled, sessionIsCurrent,
                              outing.selectedListID == listID else { return }
                        await plan.build(values, listID: listID)
                        guard shouldRefreshOuting, !Task.isCancelled, sessionIsCurrent else { return }
                        reconcilePlan()
                    }
                } label: {
                    Text(ctaTitle)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(canBuildRoute ? Color.white : EditsPalette.muted)
                        .background(canBuildRoute ? EditsPalette.ink : EditsPalette.card, in: Capsule())
                        .overlay(Capsule().stroke(canBuildRoute ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback(prominent: true)
                .disabled(!canBuildRoute)
            }
        }
    }

    private func selectGuideStop(_ pin: LiveMapPlace) {
        guard canShowPlan, mapCanSelect else { return }
        selected = pin
    }

    private var floatingAddButton: some View {
        Button {
            SaveHaptics.tap()
            onCapture()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(EditsPalette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback(prominent: true)
        .accessibilityLabel(copy("Add place or clue", "新增地點或線索", "添加地点或线索", "場所や手がかりを追加", "장소 또는 단서 추가"))
        .accessibilityIdentifier("live.library.add")
    }

    private var moseyBadges: [LiveCityBadge] {
        let visitDates = SaveVisitDateStore.shared.allVisitDates(ownerSubject: ownerSubject)
        let visited = SavvyMoseyHomeView.orderedVisitedPlaces(from: mapVM.places, visitDates: visitDates)
        return SavvyMoseyHomeView.cityBadges(from: visited)
    }

    private var moseyActiveBadge: LiveCityBadge? {
        moseyBadges.first(where: { $0.id == moseySelectedBadgeID && $0.isUnlocked })
    }

    private var moseyQuickWantToGo: [Place] {
        Array(
            mapVM.places
                .filter { $0.status == .wantToGo }
                .sorted {
                    if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                    return $0.id.uuidString < $1.id.uuidString
                }
                .prefix(4)
        )
    }

    private var moseyGlassAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : SavvyMoseyHomeView.liquidGlassSpring
    }

    private var supportsExpandableBottomDock: Bool {
        destination == .mosey || destination == .saved || destination == .map || destination == .friends || destination == .trips
    }

    private var activeSavedFilterCount: Int {
        (cityFilter != .all ? 1 : 0) + (statusFilter != nil ? 1 : 0) + (savedCategory != nil ? 1 : 0)
    }

    private var activeMapFilterCount: Int {
        (exploreState.savedOnly ? 1 : 0) + (friendsMapActive ? 1 : 0)
            + (statusFilter != nil ? 1 : 0)
            + (savedCategory != nil ? 1 : 0)
            + (showsHeatZones != LiveMapHeatZoneEngine.defaultEnabled ? 1 : 0)
            + activeMapFieldFilters.count
    }

    private var bottomOverlayBlocked: Bool {
        LivePlanningModalStateGate.isBottomOverlayBlocked(
            assistantPresented: assistantPresented,
            moseyShowCheckInSheet: moseyShowCheckInSheet,
            hasSelectedPlace: selected != nil,
            reviewInboxPresented: reviewInboxPresented,
            teamPresented: teamPresented,
            hasTripsLaunchPlan: tripsLaunchPlan != nil,
            unifiedAISheetPresented: isUnifiedAISheetPresented,
            proPaywallPresented: showProPaywall
        )
    }

    private func handleSavedPasteLinkTap() {
        let pasteAction = LiveSavedCaptureClipboard.resolvePasteAction()
        withAnimation(moseyGlassAnimation) {
            bottomDockMode.dismiss()
        }
        switch pasteAction {
        case .captureLink(let value):
            if let onCaptureLink {
                onCaptureLink(value)
            } else {
                onCapture()
            }
        case .emptyClipboard:
            if let onCaptureEmptyPaste {
                onCaptureEmptyPaste()
            } else {
                onCapture()
            }
        }
    }

    private func dismissUnifiedSearchAndKeyboard() {
        unifiedAIConsentGate.dismiss(for: .search)
        unifiedSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        cancelUnifiedAI()
        isShowingChatHistoryList = false
        isUnifiedAISheetPresented = false
        isUnifiedAIChatExpanded = false
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
    }

    private func finishUnifiedAISheetDismissal() {
        unifiedAIConsentGate.dismiss(for: .search)
        unifiedSearchFocused = false
        cancelUnifiedAI()
        isShowingChatHistoryList = false

        if flushPendingProPaywallIfReady() {
            pendingUnifiedPaywallLimit = nil
            return
        }
        if let limit = pendingUnifiedPaywallLimit {
            pendingUnifiedPaywallLimit = nil
            presentProPaywall(trigger: .dailyAILimitReached(limit: limit))
            return
        }
        if let place = pendingUnifiedPlace {
            pendingUnifiedPlace = nil
            selected = LiveMapPlace.savedDetail(place)
            return
        }
        if let city = pendingUnifiedCityPlanner {
            pendingUnifiedCityPlanner = nil
            tripsLaunchPlan = LiveTripDayPlanLaunch(
                city: city,
                dayCount: tripsAIDays,
                pacing: tripsAIPacing
            )
            return
        }
        if let url = pendingUnifiedCaptureURL {
            pendingUnifiedCaptureURL = nil
            if let onCaptureLink { onCaptureLink(url) } else { onCapture() }
            return
        }
        if let action = pendingUnifiedMapAction {
            pendingUnifiedMapAction = nil
            switch action {
            case .openNearby:
                activateOpenNearbyPicker()
            case .microRoute:
                activateMicroRoute()
            }
        }
    }

    private func cancelUnifiedAI() {
        pendingUnifiedNearbyQuery = nil
        unifiedAIConsentGate.clearDeferredMapResume()
        unifiedAITask?.cancel()
        unifiedAITask = nil
        if unifiedAIState.isThinking {
            unifiedAIState = .idle
        }
    }

    private var chatHistoryUserId: String? {
        if let liveUserId = authService.currentUserId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !liveUserId.isEmpty {
            return liveUserId
        }
        if usesCustomDependencies {
            let trimmedOwner = ownerSubject.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedOwner.isEmpty {
                return trimmedOwner
            }
        }
        return nil
    }

    private func reloadSavedChatThreads() {
        savedChatThreads = SavvyAIChatHistoryStore.shared.loadThreads(for: chatHistoryUserId)
    }

    private func handleChatHistoryAccountChange() {
        unifiedAIConsentGate.clear()
        cancelUnifiedAI()
        unifiedChatTurns = []
        activeUnifiedChatThreadID = nil
        unifiedChatCityContext = .all
        unifiedAIState = .idle
        isShowingChatHistoryList = false
        isUnifiedAIChatExpanded = false
        reloadSavedChatThreads()
    }

    private func persistActiveUnifiedChatThread(
        turns: [LiveUnifiedSearchChatTurn],
        city: LiveCityFilter
    ) {
        guard sessionIsCurrent, !turns.isEmpty else { return }
        let threadID = activeUnifiedChatThreadID ?? UUID()
        activeUnifiedChatThreadID = threadID
        let existingCreatedAt = savedChatThreads.first(where: { $0.id == threadID })?.createdAt
        let record = LiveUnifiedSearchConversation.makeThreadRecord(
            id: threadID,
            existingCreatedAt: existingCreatedAt,
            turns: turns,
            city: city
        )
        savedChatThreads = SavvyAIChatHistoryStore.shared.upsertThread(
            record,
            for: chatHistoryUserId
        )
    }

    private func selectSavedChatThread(_ thread: SavvyAIChatThreadRecord) {
        cancelUnifiedAI()
        unifiedSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let restoredTurns = LiveUnifiedSearchConversation.restoreTurns(from: thread, places: mapVM.places)
        let restoredCity = LiveUnifiedSearchConversation.restoreCity(from: thread)
        withAnimation(moseyGlassAnimation) {
            activeUnifiedChatThreadID = thread.id
            unifiedChatTurns = restoredTurns
            unifiedChatCityContext = restoredCity
            unifiedAIState = .idle
            unifiedSearchQuery = ""
            isShowingChatHistoryList = false
            isUnifiedAIChatExpanded = true
        }
    }

    private func deleteSavedChatThread(_ thread: SavvyAIChatThreadRecord) {
        SaveHaptics.warning()
        let updated = SavvyAIChatHistoryStore.shared.deleteThread(
            id: thread.id,
            for: chatHistoryUserId
        )
        let deletedActive = (activeUnifiedChatThreadID == thread.id)
        if deletedActive {
            cancelUnifiedAI()
        }
        withAnimation(moseyGlassAnimation) {
            savedChatThreads = updated
            if deletedActive {
                activeUnifiedChatThreadID = nil
                unifiedChatTurns = []
                unifiedChatCityContext = .all
                unifiedAIState = .idle
                isUnifiedAIChatExpanded = false
            }
        }
    }

    private func resetUnifiedAIConversation() {
        cancelUnifiedAI()
        withAnimation(moseyGlassAnimation) {
            activeUnifiedChatThreadID = nil
            unifiedChatTurns = []
            unifiedChatCityContext = .all
            unifiedAIState = .idle
            unifiedSearchQuery = ""
            isShowingChatHistoryList = false
            isUnifiedAIChatExpanded = false
        }
        unifiedSearchFocused = true
    }

    private var activeConsentPresenter: UnifiedAIConsentGate.Presenter {
        isUnifiedAISheetPresented ? .search : .map
    }

    // Only map requests need a new sheet. Search uses its own presentation.
    private var mapConsentPresentation: Binding<Bool> {
        Binding(
            get: { unifiedAIConsentGate.isPresented(for: .map) },
            set: { presented in
                unifiedAIConsentGate.setPresented(presented, for: .map)
            }
        )
    }

    private func finishMapConsentSheetDismissal() {
        guard let pending = unifiedAIConsentGate.consumeDeferredMapResume(
            activePresenter: activeConsentPresenter,
            sessionIsCurrent: sessionIsCurrent,
            hasConsented: aiConsentStore.hasConsented
        ) else { return }
        triggerUnifiedSavvyAI(
            for: pending.query,
            resetConversation: pending.resetConversation,
            cityContext: pending.cityContext
        )
    }

    private var unifiedAIConsentSheet: some View {
        SaveAIConsentSheet(
            consentStore: aiConsentStore,
            onAgree: {
                guard let pending = unifiedAIConsentGate.agree(
                    activePresenter: activeConsentPresenter,
                    sessionIsCurrent: sessionIsCurrent,
                    hasConsented: aiConsentStore.hasConsented
                ) else { return }
                triggerUnifiedSavvyAI(
                    for: pending.query,
                    resetConversation: pending.resetConversation,
                    cityContext: pending.cityContext
                )
            },
            onDecline: { unifiedAIConsentGate.clear() }
        )
        .environment(\.appLanguageSettings, language)
    }

    private func triggerUnifiedSavvyAI(
        for rawQuery: String,
        resetConversation: Bool = false,
        cityContext: LiveCityFilter? = nil
    ) {
        guard sessionIsCurrent else { return }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard aiConsentStore.hasConsented else {
            unifiedSearchFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            unifiedAIConsentGate.enqueue(
                rawQuery: trimmed,
                presenter: activeConsentPresenter,
                resetConversation: resetConversation,
                cityContext: cityContext
            )
            return
        }
        let submission = LiveAssistantSubmission(
            query: trimmed,
            resetConversation: resetConversation,
            cityContext: cityContext
        )
        if submission.shouldPromptForNearby(emptyLibrary: mapVM.places.isEmpty) {
            unifiedSearchFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            pendingUnifiedNearbyQuery = submission
            return
        }
        runUnifiedSavvyAI(submission, shareLocation: false)
    }

    private func runUnifiedSavvyAI(_ submission: LiveAssistantSubmission, shareLocation: Bool) {
        guard sessionIsCurrent, aiConsentStore.hasConsented else { return }
        let trimmed = submission.query
        let resetConversation = submission.resetConversation
        let cityContext = submission.cityContext
        SaveHaptics.tap()
        unifiedSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        unifiedAITask?.cancel()

        if resetConversation {
            activeUnifiedChatThreadID = nil
        }
        let priorTurns: [LiveUnifiedSearchChatTurn] = resetConversation ? [] : unifiedChatTurns
        let effectiveCity = LiveUnifiedSearchConversation.inferCity(
            query: trimmed,
            activeCity: cityContext ?? (resetConversation ? .all : unifiedChatCityContext),
            turns: priorTurns
        )
        guard let request = LiveUnifiedSearchConversation.buildAssistantRequest(
            query: trimmed,
            places: mapVM.places,
            language: language.language,
            activeCity: effectiveCity,
            turns: priorTurns
        ) else { return }

        let userTurn = LiveUnifiedSearchChatTurn(role: .user, text: trimmed)
        let updatedUserTurns = priorTurns + [userTurn]
        let threadID = activeUnifiedChatThreadID ?? UUID()
        activeUnifiedChatThreadID = threadID
        withAnimation(moseyGlassAnimation) {
            unifiedChatCityContext = effectiveCity
            unifiedChatTurns = updatedUserTurns
            unifiedSearchQuery = ""
            isShowingChatHistoryList = false
            isUnifiedAIChatExpanded = true
            unifiedAIState = .thinking(query: trimmed, phase: 0)
        }
        persistActiveUnifiedChatThread(turns: updatedUserTurns, city: effectiveCity)

        unifiedAITask = Task { @MainActor in
            let phaseTask = Task { @MainActor in
                var tick = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(900))
                    guard !Task.isCancelled else { return }
                    tick += 1
                    if case .thinking(let q, _) = unifiedAIState, q == trimmed {
                        unifiedAIState = .thinking(query: q, phase: tick)
                    } else {
                        return
                    }
                }
            }
            defer { phaseTask.cancel() }

            do {
                let prepared = try await LiveAssistantSubmission.prepare(request, shareLocation: shareLocation)
                try Task.checkCancellation()
                guard sessionIsCurrent, activeUnifiedChatThreadID == threadID else { return }
                let response = try await SupabaseService.shared.queryAssistant(prepared)
                guard !Task.isCancelled, sessionIsCurrent, activeUnifiedChatThreadID == threadID else { return }
                guard aiConsentStore.hasConsented else {
                    if unifiedAIState.isThinking {
                        unifiedAIState = .idle
                    }
                    return
                }
                let reply = LiveUnifiedSearchConversation.sanitizeResponse(
                    response,
                    query: trimmed,
                    places: mapVM.places,
                    language: language.language
                )
                let matchedIDs = reply.matches.map(\.id)
                let assistantTurn = LiveUnifiedSearchChatTurn(
                    role: .assistant,
                    text: reply.answer,
                    matchedPlaceIDs: matchedIDs,
                    groundingPlaces: reply.groundingPlaces,
                    taxiCard: reply.taxiCard,
                    detectedURL: reply.detectedURL
                )
                withAnimation(moseyGlassAnimation) {
                    unifiedChatTurns.append(assistantTurn)
                    unifiedAIState = .answered(
                        query: trimmed,
                        answer: reply.answer,
                        matchedPlaceIDs: matchedIDs,
                        groundingPlaces: reply.groundingPlaces,
                        detectedURL: reply.detectedURL
                    )
                }
                SaveHaptics.select()
                persistActiveUnifiedChatThread(turns: unifiedChatTurns, city: effectiveCity)
            } catch is CancellationError {
                return
            } catch SaveAIConsentError.consentRequired {
                guard !Task.isCancelled, sessionIsCurrent, activeUnifiedChatThreadID == threadID else { return }
                aiConsentStore.reloadFromStorage()
                withAnimation(moseyGlassAnimation) {
                    if unifiedChatTurns.last?.id == userTurn.id {
                        unifiedChatTurns.removeLast()
                    }
                    if unifiedSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        unifiedSearchQuery = trimmed
                    }
                    unifiedAIState = .idle
                }
                if !unifiedChatTurns.isEmpty {
                    persistActiveUnifiedChatThread(turns: unifiedChatTurns, city: effectiveCity)
                }
                if !aiConsentStore.hasConsented {
                    unifiedAIConsentGate.enqueue(
                        rawQuery: trimmed,
                        presenter: activeConsentPresenter,
                        resetConversation: resetConversation,
                        cityContext: cityContext
                    )
                }
                return
            } catch {
                guard !Task.isCancelled, sessionIsCurrent, activeUnifiedChatThreadID == threadID else { return }
                if let dailyLimit = SaveAssistantDailyLimitError.from(error) {
                    let limitMessage = copy("You've reached today's free Savvy AI limit (\(dailyLimit.limit)/day). Upgrade to Savvy Pro for unlimited trip planning.", "今日免費 Savvy AI 額度已達上限（每日 \(dailyLimit.limit) 次）。升級 Savvy Pro 即可無限討論行程與推薦。", "今日免费 Savvy AI 额度已达上限（每日 \(dailyLimit.limit) 次）。升级 Savvy Pro 即可无限讨论行程与推荐。", "本日の無料 Savvy AI 利用上限（1日 \(dailyLimit.limit) 回）に達しました。Savvy Pro にアップグレードすると無制限で旅行計画を相談できます。", "오늘의 무료 Savvy AI 사용 한도(하루 \(dailyLimit.limit)회)에 도달했어요. Savvy Pro로 업그레이드하면 무제한으로 일정을 계획할 수 있어요.")
                    let limitTurn = LiveUnifiedSearchChatTurn(
                        role: .assistant,
                        text: limitMessage,
                        isError: true,
                        isDailyAILimitReached: true,
                        dailyAILimit: dailyLimit.limit
                    )
                    withAnimation(moseyGlassAnimation) {
                        unifiedChatTurns.append(limitTurn)
                        unifiedAIState = .failed(query: trimmed, message: limitMessage)
                    }
                    SaveHaptics.warning()
                    persistActiveUnifiedChatThread(turns: unifiedChatTurns, city: effectiveCity)
                    return
                }
                let errorMessage = copy("Couldn't reach Savvy AI right now. Tap Retry or try another message.", "暫時無法連線至 Savvy AI，可點擊重試或換個說法再問。", "暂时无法连接到 Savvy AI，可点击重试或换种说法再问。", "現在 Savvy AI に接続できません。再試行をタップするか、別のメッセージでお試しください。", "지금 Savvy AI에 연결할 수 없어요. 다시 시도를 누르거나 다른 메시지로 물어보세요.")
                let errorTurn = LiveUnifiedSearchChatTurn(
                    role: .assistant,
                    text: errorMessage,
                    isError: true,
                    retryQuery: trimmed
                )
                withAnimation(moseyGlassAnimation) {
                    unifiedChatTurns.append(errorTurn)
                    unifiedAIState = .failed(query: trimmed, message: errorMessage)
                }
                SaveHaptics.warning()
                persistActiveUnifiedChatThread(turns: unifiedChatTurns, city: effectiveCity)
            }
        }
    }

    private var isShowingLargeUnifiedAIChat: Bool {
        bottomDockMode == .primary && (isUnifiedAIChatExpanded || unifiedAIState.isThinking)
    }

    private var unifiedBottomGlassOverlay: some View {
        let showsLargeChat = isShowingLargeUnifiedAIChat
        return ZStack(alignment: .bottom) {
            Color.black.opacity(showsLargeChat ? 0.22 : 0.14)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !savedAddLocked else { return }
                    dismissUnifiedSearchAndKeyboard()
                }
                .transition(.opacity)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(copy("Dismiss menu", "關閉選單", "关闭菜单", "メニューを閉じる", "메뉴 닫기"))
                .accessibilityIdentifier("live.dock.glass.backdrop")

            Group {
                if bottomDockMode == .primary {
                    if showsLargeChat {
                        LiveUnifiedSearchAIConversationSheet(
                            turns: unifiedChatTurns,
                            places: mapVM.places,
                            aiState: unifiedAIState,
                            activeCity: unifiedChatCityContext,
                            isKeyboardFocused: unifiedSearchFocused,
                            onSendFollowUp: { followUp in
                                triggerUnifiedSavvyAI(for: followUp)
                            },
                            onStopAI: {
                                cancelUnifiedAI()
                            },
                            onNewChat: {
                                resetUnifiedAIConversation()
                            },
                            onSwitchToSearch: {
                                withAnimation(moseyGlassAnimation) {
                                    isUnifiedAIChatExpanded = false
                                }
                                unifiedSearchFocused = true
                            },
                            onDismissKeyboard: {
                                unifiedSearchFocused = false
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            },
                            onUpgradeToPro: { limit in
                                dismissUnifiedSearchAndKeyboard()
                                presentProPaywall(trigger: .dailyAILimitReached(limit: limit))
                            },
                            onOpenPlace: { place in
                                dismissUnifiedSearchAndKeyboard()
                                selected = LiveMapPlace.savedDetail(place)
                            },
                            onCaptureURL: { url in
                                dismissUnifiedSearchAndKeyboard()
                                if let onCaptureLink { onCaptureLink(url) } else { onCapture() }
                            },
                            onDismiss: {
                                dismissUnifiedSearchAndKeyboard()
                            },
                            composerQuery: $unifiedSearchQuery,
                            composerFocusBinding: $unifiedSearchFocused,
                            onComposerClear: {
                                unifiedSearchQuery = ""
                                cancelUnifiedAI()
                            },
                            onComposerAskSavvy: {
                                triggerUnifiedSavvyAI(for: unifiedSearchQuery)
                            },
                            savedHistoryCount: savedChatThreads.count,
                            onOpenHistory: {
                                withAnimation(moseyGlassAnimation) {
                                    isShowingChatHistoryList = true
                                }
                            }
                        )
                    } else {
                        LiveUnifiedSearchAIUpwardSheet(
                            query: unifiedSearchQuery,
                            places: mapVM.places,
                            aiState: .idle,
                            prefersTripPrompts: destination == .trips || destination == .mosey,
                            resumableChatTurnCount: unifiedChatTurns.count,
                            onResumeChat: {
                                unifiedSearchFocused = false
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                withAnimation(moseyGlassAnimation) {
                                    isUnifiedAIChatExpanded = true
                                }
                            },
                            onSelectPrompt: { prompt in
                                triggerUnifiedSavvyAI(for: prompt)
                            },
                            onAskSavvy: { prompt in
                                triggerUnifiedSavvyAI(for: prompt)
                            },
                            onStopAI: {
                                cancelUnifiedAI()
                            },
                            onResetToSearch: {
                                resetUnifiedAIConversation()
                            },
                            onOpenPlace: { place in
                                dismissUnifiedSearchAndKeyboard()
                                selected = LiveMapPlace.savedDetail(place)
                            },
                            onOpenCityPlanner: { city in
                                dismissUnifiedSearchAndKeyboard()
                                tripsLaunchPlan = LiveTripDayPlanLaunch(
                                    city: city,
                                    dayCount: tripsAIDays,
                                    pacing: tripsAIPacing
                                )
                            },
                            onCaptureURL: { url in
                                dismissUnifiedSearchAndKeyboard()
                                if let onCaptureLink { onCaptureLink(url) } else { onCapture() }
                            },
                            onDismiss: {
                                dismissUnifiedSearchAndKeyboard()
                            },
                            composerQuery: $unifiedSearchQuery,
                            composerFocusBinding: $unifiedSearchFocused,
                            onComposerClear: {
                                unifiedSearchQuery = ""
                                cancelUnifiedAI()
                                if unifiedChatTurns.isEmpty {
                                    unifiedAIState = .idle
                                }
                            },
                            onComposerAskSavvy: {
                                triggerUnifiedSavvyAI(for: unifiedSearchQuery)
                            },
                            savedThreads: savedChatThreads,
                            onOpenHistory: {
                                withAnimation(moseyGlassAnimation) {
                                    isShowingChatHistoryList = true
                                }
                            },
                            onSelectHistoryThread: { thread in
                                selectSavedChatThread(thread)
                            },
                            onPickOpenNearby: {
                                dismissUnifiedSearchAndKeyboard()
                                activateOpenNearbyPicker()
                            },
                            onPlanMicroRoute: {
                                dismissUnifiedSearchAndKeyboard()
                                activateMicroRoute()
                            }
                        )
                    }
                } else if let savedAddDock {
                    LiveUpwardGlassSheet(identifier: "live.saved.glass.add") {
                        savedAddDock
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .padding(.top, 8)
                    .onPreferenceChange(SavedAddDismissLock.self) { savedAddLocked = $0 }
                    .onDisappear { savedAddLocked = false }
                } else if destination == .saved {
                    LiveSavedV2ToolsUpwardSheet(
                        selectedCity: cityFilter,
                        selectedStatus: statusFilter,
                        selectedCategory: savedCategory,
                        pendingReviewCount: pendingReviewCount,
                        onSelectCity: { selectCityFilter($0) },
                        onSelectStatus: { statusFilter = $0 },
                        onSelectCategory: { savedCategory = $0 },
                        onResetFilters: { clearFilters() },
                        onOpenReviewInbox: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            reviewInboxPresented = true
                        },
                        page: $savedToolsPage,
                        onFinishDisplaySelection: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                        }
                    )
                } else if destination == .map {
                    LiveMapUpwardGlassSheet(
                        mode: .primary,
                        savedOnly: exploreState.savedOnly,
                        selectedStatus: statusFilter,
                        selectedCategory: savedCategory,
                        showsHeatZones: $showsHeatZones,
                        onSelectSavedOnly: { exploreState.setSavedOnly($0) },
                        onSelectStatus: { statusFilter = $0 },
                        onSelectCategory: { savedCategory = $0 },
                        onResetFilters: {
                            exploreState.setSavedOnly(false)
                            statusFilter = nil
                            savedCategory = nil
                            activeMapFieldFilters = []
                            mapQuickScope = .all
                            showsHeatZones = LiveMapHeatZoneEngine.defaultEnabled
                        },
                        onPasteLinkFromClipboard: handleSavedPasteLinkTap,
                        onCapturePhotoOrManual: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            onCapture()
                        },
                        onCapturePhoto: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            if let onCapturePhoto {
                                onCapturePhoto()
                            } else {
                                onCapture()
                            }
                        },
                        activeFieldFilters: activeMapFieldFilters,
                        onToggleFieldFilter: { filter in
                            if activeMapFieldFilters.contains(filter) {
                                activeMapFieldFilters.remove(filter)
                            } else {
                                activeMapFieldFilters.insert(filter)
                            }
                        },
                        friendLayerEnabled: friendsMapActive,
                        onOpenFriends: friendFilterAction,
                        onPlanMicroRoute: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            activateMicroRoute()
                        }
                    )
                } else if destination == .friends {
                    LiveFriendsUpwardGlassSheet(
                        filter: $friendsTabFilter,
                        reminders: friendReminders,
                        owner: ownerSubject,
                        referralURL: myReferralURL,
                        onOpenConnections: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            friendSheet = .connections
                        },
                        onOpenReminders: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            if friendReminders != nil {
                                friendSheet = .reminders
                            }
                        },
                        onDismiss: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                        }
                    )
                } else {
                    LiveJourneyMenuListSheet(
                        activeSubmode: journeySubmode,
                        unlockedCityCount: moseyBadges.filter(\.isUnlocked).count,
                        pendingReviewCount: pendingReviewCount,
                        onSelectMosey: {
                            withAnimation(moseyGlassAnimation) {
                                journeySubmode = .mosey
                                moseySegment = .timeline
                                bottomDockMode.dismiss()
                            }
                        },
                        onSelectTrips: {
                            withAnimation(moseyGlassAnimation) {
                                journeySubmode = .trips
                                bottomDockMode.dismiss()
                            }
                        },
                        onQuickCheckInToday: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            journeySubmode = .mosey
                            moseyShowCheckInSheet = true
                        },
                        onOpenCityPassport: {
                            withAnimation(moseyGlassAnimation) {
                                journeySubmode = .mosey
                                moseySegment = .badges
                                bottomDockMode.dismiss()
                            }
                        },
                        onAddOrManageTrips: {
                            withAnimation(moseyGlassAnimation) { bottomDockMode.dismiss() }
                            if mapVM.places.isEmpty {
                                onCapture()
                            } else {
                                teamPresented = true
                            }
                        },
                        onImportStarterPack: { importStarterPack() },
                        showsPassport: journeySubmode == .mosey && moseySegment == .badges,
                        hasSavedPlaces: !mapVM.places.isEmpty
                    )
                }
            }
            .id("\(destination.key)-\(bottomDockMode.rawValue)")
            .padding(.top, showsLargeChat ? 12 : 0)
            .padding(.horizontal, showsLargeChat ? 12 : 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: showsLargeChat ? .infinity : nil, alignment: .bottom)
            .transition(LiveUpwardGlassSheet<EmptyView>.upwardTransition(reduceMotion: reduceMotion))
        }
        .onChange(of: bottomOverlayBlocked) { _, blocked in
            guard blocked else { return }
            if LivePlanningModalStateGate.shouldDismissUnifiedAISheetOnBottomOverlayBlock(
                bottomOverlayBlocked: blocked,
                unifiedAISheetPresented: isUnifiedAISheetPresented
            ) {
                dismissUnifiedSearchAndKeyboard()
            } else if bottomDockMode != .collapsed {
                withAnimation(moseyGlassAnimation) {
                    bottomDockMode.dismiss()
                }
            }
        }
    }

    private struct DockConfiguration {
        let collapsedTabIcon: String
        let secondaryIcon: String
        let secondaryLabel: String
        let secondaryExpandedTitle: String
        let secondaryHasIndicator: Bool
        let secondaryID: String
        let secondaryExpandedID: String
        let dockID: String
    }

    private var activeDockConfiguration: DockConfiguration {
        if savedAddDock != nil {
            let title = copy("Add to Saved", "新增收藏", "新增收藏", "保存先に追加", "저장 목록에 추가")
            let tabIcon: String = {
                switch destination {
                case .saved: "bookmark.fill"
                case .map: "map.fill"
                case .friends: "person.2.fill"
                case .trips, .mosey, .passport: "suitcase.fill"
                }
            }()
            let dockID: String = {
                switch destination {
                case .saved: "live.saved.dock"
                case .map: "live.map.dock"
                case .friends: "live.friends.dock"
                case .trips, .mosey, .passport: "live.trips.dock"
                }
            }()
            return DockConfiguration(
                collapsedTabIcon: tabIcon, secondaryIcon: "plus",
                secondaryLabel: title, secondaryExpandedTitle: title, secondaryHasIndicator: false,
                secondaryID: "live.library.add", secondaryExpandedID: "live.saved.dock.add.expanded",
                dockID: dockID
            )
        }
        switch destination {
        case .saved:
            let organize = copy("Organize saves", "整理收藏", "整理收藏", "保存を整理", "저장 정리")
            return DockConfiguration(
                collapsedTabIcon: "bookmark.fill",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: organize,
                secondaryExpandedTitle: organize,
                secondaryHasIndicator: activeSavedFilterCount > 0 || pendingReviewCount > 0,
                secondaryID: "live.library.add",
                secondaryExpandedID: "live.saved.dock.tools.expanded",
                dockID: "live.saved.dock"
            )
        case .map:
            return DockConfiguration(
                collapsedTabIcon: "map.fill",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: copy("Map filters", "地圖篩選", "地图筛选", "地図フィルター", "지도 필터"),
                secondaryExpandedTitle: activeMapFilterCount > 0
                    ? copy("Map filter · \(activeMapFilterCount)", "地圖篩選 · \(activeMapFilterCount)", "地图筛选 · \(activeMapFilterCount)", "地図フィルター · \(activeMapFilterCount)", "지도 필터 · \(activeMapFilterCount)")
                    : copy("Map filters", "地圖篩選", "地图筛选", "地図フィルター", "지도 필터"),
                secondaryHasIndicator: activeMapFilterCount > 0,
                secondaryID: "live.map.dock.filter",
                secondaryExpandedID: "live.map.dock.filter.expanded",
                dockID: "live.map.dock"
            )
        case .friends:
            return DockConfiguration(
                collapsedTabIcon: "person.2.fill",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: copy("Friends tools", "朋友工具", "朋友工具", "友だちツール", "친구 도구"),
                secondaryExpandedTitle: copy("Friends tools", "朋友工具", "朋友工具", "友だちツール", "친구 도구"),
                secondaryHasIndicator: friendsTabSelectedAuthorID != nil || friendsTabFilter != .recommended,
                secondaryID: "live.friends.dock.tools",
                secondaryExpandedID: "live.friends.dock.tools.expanded",
                dockID: "live.friends.dock"
            )
        case .trips, .mosey, .passport:
            return DockConfiguration(
                collapsedTabIcon: "suitcase.fill",
                secondaryIcon: "slider.horizontal.3",
                secondaryLabel: copy("Journey menu", "旅程選單", "旅程菜单", "旅メニュー", "여정 메뉴"),
                secondaryExpandedTitle: copy("Journey menu", "旅程選單", "旅程菜单", "旅メニュー", "여정 메뉴"),
                secondaryHasIndicator: pendingReviewCount > 0 || moseyActiveBadge != nil,
                secondaryID: "live.trips.dock.ai",
                secondaryExpandedID: "live.trips.dock.ai.expanded",
                dockID: "live.trips.dock"
            )
        }
    }

    private var dockAvatarMood: SavvyCompanionMood {
        // The sheet owns the conversation. Its state must not animate the dock underneath.
        dockRecentlySavedCelebration && !isUnifiedAISheetPresented ? .happy : .idle
    }

    private func openUnifiedAskSavvy() {
        if settingsEarExpanded {
            withAnimation(LiveTopRightSettingsEar.transitionAnimation(expanding: false, reduceMotion: reduceMotion)) {
                settingsEarExpanded = false
            }
        }
        if bottomDockMode != .collapsed {
            withAnimation(moseyGlassAnimation) {
                bottomDockMode.dismiss()
            }
        }
        isUnifiedAIChatExpanded = LiveUnifiedSearchSheetRouter.shouldOpenDirectlyIntoChat(
            existingTurnCount: unifiedChatTurns.count,
            isThinking: unifiedAIState.isThinking
        )
        isUnifiedAISheetPresented = true
    }

    private var dock: some View {
        let cfg = activeDockConfiguration
        return LiveExpandableBottomDock(
            mode: $bottomDockMode,
            collapsedTabIcon: cfg.collapsedTabIcon,
            primaryIcon: "",
            primaryAvatarMood: dockAvatarMood,
            primaryBadgeSymbol: nil,
            primaryLabel: copy("Savvy Trip Planner", "Savvy 行程規劃夥伴", "Savvy 行程规划伙伴", "Savvy 旅行プランナー", "Savvy 여행 플래너"),
            primaryExpandedTitle: copy("Search & Trip Planner", "搜尋與行程規劃", "搜索与行程规划", "検索と旅行プランナー", "검색 및 여행 플래너"),
            primaryExpandedSubtitle: nil,
            primaryHasIndicator: false,
            primaryID: "live.ai.open",
            primaryExpandedID: "live.searchAI.bar",
            secondaryIcon: cfg.secondaryIcon,
            secondaryLabel: cfg.secondaryLabel,
            secondaryExpandedTitle: cfg.secondaryExpandedTitle,
            secondaryHasIndicator: cfg.secondaryHasIndicator,
            secondaryID: cfg.secondaryID,
            secondaryExpandedID: cfg.secondaryExpandedID,
            dockID: cfg.dockID,
            showsPrimaryButton: false,
            hidesSecondaryWhenPrimaryExpanded: true,
            usesLightPrimaryExpandedSurface: true,
            onPrimaryTap: {
                openUnifiedAskSavvy()
            },
            onSwipeUpToAskSavvy: {
                openUnifiedAskSavvy()
            },
            onBeforeToggle: {
                savedToolsPage = .overview
                moseyQuickCheckInError = nil
                if settingsEarExpanded {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : LiveTopRightSettingsEar.earSpring) {
                        settingsEarExpanded = false
                    }
                }
            },
            onBeforeCollapse: {
                dismissUnifiedSearchAndKeyboard()
            },
            collapsedTabs: {
                bottomTabPill
            },
            primaryExpandedContent: { _ in
                LiveUnifiedBottomSearchBar(
                    query: $unifiedSearchQuery,
                    aiState: unifiedAIState,
                    focusBinding: $unifiedSearchFocused,
                    onClear: {
                        unifiedSearchQuery = ""
                        cancelUnifiedAI()
                        if unifiedChatTurns.isEmpty {
                            unifiedAIState = .idle
                        }
                    },
                    onAskSavvy: {
                        triggerUnifiedSavvyAI(for: unifiedSearchQuery)
                    },
                    onStopAI: {
                        cancelUnifiedAI()
                    },
                    onDismiss: {
                        dismissUnifiedSearchAndKeyboard()
                    }
                )
            }
        )
    }

    private func refreshDiscoveryViewportIfNeeded() async {
        guard discoveryQuery != "inactive", let viewport = discoveryViewport, sessionIsCurrent else {
            discovery.clear()
            return
        }
        async let publicTask: Void = discovery.refreshMap(viewport)
        async let canonicalTask: Void = refreshCanonicalConsensusViewport(viewport)
        _ = await (publicTask, canonicalTask)
    }

    private func refreshCanonicalConsensusViewport(_ viewport: LivePublicDiscoveryViewport) async {
        guard usesCanonicalConsensusDiscovery else { return }
        await consensusStore.refreshViewport(
            minLat: viewport.south,
            minLng: viewport.west,
            maxLat: viewport.north,
            maxLng: viewport.east
        )
    }

    private func refreshOutingIfNeeded() async {
        guard shouldRefreshOuting, outing.isConfigured, !Task.isCancelled, sessionIsCurrent else { return }
        outing.resumeAfterNavigation()
        let previousSnapshot = outing.snapshotRevision
        if let listID = guideListToOpen {
            guideListToOpen = nil
            await outing.selectList(listID)
        } else {
            await outing.refresh()
        }
        guard !Task.isCancelled, shouldRefreshOuting, sessionIsCurrent else { return }
        if outing.snapshotRevision == previousSnapshot {
            plan.cancel()
            selectedStops = []
        }
    }

    @ViewBuilder private func placeCard(_ pin: LiveMapPlace) -> some View {
        let isCanonicalDiscovery = pin.origin == .publicPost && pin.id.hasPrefix("canonical:")
        let key = LivePublicDiscoveryVenueKey(savedPlace: pin.place)
        let owned = ownedSavedPlace(for: pin, key: key, isCanonicalDiscovery: isCanonicalDiscovery)
        let detailPin = resolvedDetailPin(for: pin, owned: owned, isCanonicalDiscovery: isCanonicalDiscovery)
        if pin.origin == .publicPost,
           let venue = discovery.page?.venues.first(where: { "public:\($0.id)" == pin.id }) {
            publicDiscoveryDetailCard(pin: pin, venue: venue, owned: owned)
        } else if pin.origin != .publicPost || isCanonicalDiscovery {
            savedOrCandidateDetailCard(pin: pin, resolvedDetailPin: detailPin, key: key, owned: owned)
        }
    }

    private func ownedSavedPlace(
        for pin: LiveMapPlace,
        key: LivePublicDiscoveryVenueKey?,
        isCanonicalDiscovery: Bool
    ) -> Place? {
        if pin.origin == .saved || isCanonicalDiscovery,
           let direct = mapVM.places.first(where: { $0.id == pin.place.id }) {
            return direct
        }
        guard let key else { return nil }
        return mapVM.places.first { LivePublicDiscoveryVenueKey(savedPlace: $0) == key }
    }

    private func resolvedDetailPin(
        for pin: LiveMapPlace,
        owned: Place?,
        isCanonicalDiscovery: Bool
    ) -> LiveMapPlace {
        let detailPin: LiveMapPlace = {
            guard pin.origin != .publicPost, let owned else { return pin }
            var current = LiveMapPlace.savedDetail(owned)
            current.nativeMapItem = pin.nativeMapItem
            return current
        }()
        guard isCanonicalDiscovery, let owned else { return detailPin }
        return LiveMapPlace.savedDetail(owned)
    }

    private func publicDiscoveryDetailCard(
        pin: LiveMapPlace,
        venue: LivePublicDiscoveryVenue,
        owned: Place?
    ) -> some View {
        LivePublicDiscoveryDetail(
            venue: venue,
            ownerSubject: ownerSubject,
            sessionGeneration: sessionGeneration,
            alreadySaved: owned != nil,
            isSaving: savingPinID != nil,
            saveError: saveError,
            onSave: { save(pin) },
            onDirections: {
                openWalkingDirections(to: pin)
            },
            onClose: { selected = nil },
            discoveryExpiresAt: discovery.page?.expiresAt,
            onGuideDestination: { target in
                guard sessionIsCurrent, scenePhase == .active else { return }
                pendingGuideDestination = target
                selected = nil
            },
            canReadPost: { post in
                guard sessionIsCurrent, scenePhase == .active,
                      selected?.id == pin.id, let page = discovery.page,
                      Date() < page.expiresAt else { return false }
                return page.venues.first(where: { $0.id == venue.id })?.posts.contains(post) == true
            },
            initialPlatformFilter: exploreState.sourceFilter.socialPlatformKey
        )
    }

    private func savedOrCandidateDetailCard(
        pin: LiveMapPlace,
        resolvedDetailPin: LiveMapPlace,
        key: LivePublicDiscoveryVenueKey?,
        owned: Place?
    ) -> some View {
        let matchedPublicVenue: LivePublicDiscoveryVenue? = key.flatMap { venueKey in
            discovery.page?.venues.first {
                LivePublicDiscoveryVenueKey(provider: $0.place.provider, id: $0.place.providerPlaceID) == venueKey
            }
        }
        let onSaveAction: (() -> Void)?
        if owned != nil || pin.confirmationCandidate == nil {
            onSaveAction = nil
        } else {
            onSaveAction = { save(pin) }
        }
        let onShowOnMapAction: (() -> Void)?
        if destination == .map {
            onShowOnMapAction = nil
        } else {
            onShowOnMapAction = { showPlaceOnMap(pin) }
        }
        let onDirectionsAction: () -> Void = { openWalkingDirections(for: pin) }
        let onChangeVisitStatusAction: ((PlaceStatus) -> Void)?
        let onSaveNoteAction: ((String?) async throws -> Void)?
        let onUpdatePlaceAction: ((Place) async throws -> Void)?
        let onDeletePlaceAction: (() async throws -> Void)?
        let onCreateListAction: ((String) -> SaveCollaborativeList)?
        let onAddPlaceToListAction: ((UUID) throws -> Void)?
        if let place = owned {
            onChangeVisitStatusAction = { status in
                updateVisitStatus(status, placeID: place.id)
            }
            onSaveNoteAction = { note in
                try await updatePlaceNote(note, placeID: place.id)
            }
            onUpdatePlaceAction = { updated in
                try await updateSavedPlace(updated)
            }
            onDeletePlaceAction = {
                try await deleteSavedPlace(place)
            }
            onCreateListAction = { title in
                mapVM.createCollaborativeList(title: title, note: nil)
            }
            onAddPlaceToListAction = { listID in
                try mapVM.addPlace(place, toListID: listID)
            }
        } else {
            onChangeVisitStatusAction = nil
            onSaveNoteAction = nil
            onUpdatePlaceAction = nil
            onDeletePlaceAction = nil
            onCreateListAction = nil
            onAddPlaceToListAction = nil
        }
        let editableLists: [SaveCollaborativeList] = mapVM.collaborativeLists.filter(\.canEdit)
        return LivePlaceDetail(
            pin: resolvedDetailPin,
            isSaving: savingPinID != nil,
            saveError: saveError,
            ownerSubject: ownerSubject,
            sessionGeneration: sessionGeneration,
            publicVenue: matchedPublicVenue,
            friendFeed: pin.origin == .saved && owned != nil ? friendFeed : nil,
            onSave: onSaveAction,
            onShowOnMap: onShowOnMapAction,
            onDirections: onDirectionsAction,
            onAddToOuting: nil,
            canAddToOuting: false,
            onClose: { selected = nil },
            onChangeVisitStatus: onChangeVisitStatusAction,
            onSaveNote: onSaveNoteAction,
            onUpdatePlace: onUpdatePlaceAction,
            onDeletePlace: onDeletePlaceAction,
            editableLists: editableLists,
            onCreateList: onCreateListAction,
            onAddPlaceToList: onAddPlaceToListAction
        )
    }

    private func showPlaceOnMap(_ pin: LiveMapPlace) {
        guard sessionIsCurrent else { return }
        selected = nil
        if pin.origin == .search { searchPin = pin }
        destination = .map
        let region = MKCoordinateRegion(center: pin.coordinate, span: .init(latitudeDelta: 0.008, longitudeDelta: 0.0036))
        camera = .region(region)
        searchRegion = region
    }

    private func openWalkingDirections(for pin: LiveMapPlace) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
        item.name = pin.place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func updateSavedPlace(_ updated: Place) async throws {
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        while let pending = saveOperation {
            _ = await pending.value
        }
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        let pinID = "saved:\(updated.id.uuidString)"
        savingPinID = pinID
        saveError = nil
        var capturedError: Error?
        let operation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                try await mapVM.updatePlace(updated)
                guard !Task.isCancelled, sessionIsCurrent,
                      let currentSelected = selected,
                      currentSelected.place.id == updated.id || currentSelected.place.matches(updated),
                      let saved = mapVM.places.first(where: { $0.id == updated.id }) else { return }
                var projection = LiveMapPlace.savedDetail(saved)
                projection.nativeMapItem = currentSelected.nativeMapItem
                selected = projection
            } catch {
                capturedError = error
            }
        }
        saveOperation = operation
        await operation.value
        if let capturedError {
            throw capturedError
        }
    }

    private func deleteSavedPlace(_ place: Place) async throws {
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        while let pending = saveOperation {
            _ = await pending.value
        }
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        let pinID = "saved:\(place.id.uuidString)"
        savingPinID = pinID
        saveError = nil
        var capturedError: Error?
        let operation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                try await mapVM.deletePlace(place)
                guard !Task.isCancelled, sessionIsCurrent else { return }
                SaveHaptics.warning()
                if let currentSelected = selected,
                   currentSelected.place.id == place.id || currentSelected.place.matches(place) {
                    selected = nil
                }
                reconcileQuickPlansWithSavedPlaces()
            } catch {
                capturedError = error
            }
        }
        saveOperation = operation
        await operation.value
        if let capturedError {
            throw capturedError
        }
    }

    private func updatePlaceNote(_ note: String?, placeID: UUID) async throws {
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        while let pending = saveOperation {
            _ = await pending.value
        }
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        guard var place = mapVM.places.first(where: { $0.id == placeID }) else {
            throw CancellationError()
        }
        let migratedHours = LivePlaceNotePersistence.effectiveOpeningHours(for: place)
        let normalized = LivePlaceNotePersistence.normalize(note)
        let hoursChanged = LivePlaceNotePersistence.normalize(place.openingHours) != migratedHours
        guard LivePlaceNotePersistence.normalize(place.note) != normalized || hoursChanged else { return }
        if hoursChanged {
            place.openingHours = migratedHours
        }
        place.note = normalized
        let pinID = "saved:\(placeID.uuidString)"
        savingPinID = pinID
        saveError = nil
        var capturedError: Error?
        let operation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                try await mapVM.updatePlace(place)
                guard !Task.isCancelled, sessionIsCurrent, selected?.id == pinID,
                      let saved = mapVM.places.first(where: { $0.id == placeID }) else { return }
                var projection = LiveMapPlace.savedDetail(saved)
                projection.nativeMapItem = selected?.nativeMapItem
                selected = projection
            } catch {
                capturedError = error
            }
        }
        saveOperation = operation
        await operation.value
        if let capturedError {
            throw capturedError
        }
    }

    private func checkInToday(place: Place, note: String?) async throws {
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        while let pending = saveOperation {
            _ = await pending.value
        }
        guard sessionIsCurrent, scenePhase == .active else {
            throw ReviewCandidateError.signInRequired
        }
        guard var updated = mapVM.places.first(where: { $0.id == place.id }) else {
            throw CancellationError()
        }
        let visitTimestamp = Date()
        updated.status = .visited
        updated.visitedAt = visitTimestamp
        if let cleanNote = LivePlaceNotePersistence.normalize(note) {
            let legacy = LivePlaceNotePersistence.split(rawNote: updated.note, sourceURL: updated.sourceUrl).legacyMetadata
            updated.note = LivePlaceNotePersistence.recombine(
                personalNote: cleanNote,
                preservingLegacyMetadata: legacy
            )
        }
        let pinID = "saved:\(updated.id.uuidString)"
        savingPinID = pinID
        saveError = nil
        var capturedError: Error?
        let operation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                try await mapVM.updatePlace(updated)
                SaveVisitDateStore.shared.recordVisit(for: updated.id, at: visitTimestamp, ownerSubject: ownerSubject)
                SaveAppStoreReviewPrompt.shared.requestIfEligible(
                    for: .visitedStamp,
                    isReviewerDemo: authService.isReviewerDemo
                )
            } catch {
                capturedError = error
            }
        }
        saveOperation = operation
        await operation.value
        if let capturedError {
            throw capturedError
        }
    }

    private func updateVisitStatus(_ status: PlaceStatus, placeID: UUID) {
        guard sessionIsCurrent, scenePhase == .active, savingPinID == nil,
              let pin = selected, pin.origin == .saved, pin.place.id == placeID,
              var place = mapVM.places.first(where: { $0.id == placeID }),
              place.status != status else { return }
        let visitTimestamp = status == .visited ? Date() : nil
        place.status = status
        if let visitTimestamp {
            place.visitedAt = visitTimestamp
        }
        savingPinID = pin.id
        saveError = nil
        saveOperation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                try await mapVM.updatePlace(place)
                if status == .visited, let visitTimestamp {
                    SaveVisitDateStore.shared.recordVisit(for: placeID, at: visitTimestamp, ownerSubject: ownerSubject)
                    SaveAppStoreReviewPrompt.shared.requestIfEligible(
                        for: .visitedStamp,
                        isReviewerDemo: authService.isReviewerDemo
                    )
                }
                guard !Task.isCancelled, sessionIsCurrent, selected?.id == pin.id,
                      let saved = mapVM.places.first(where: { $0.id == placeID }) else { return }
                var projection = LiveMapPlace.savedDetail(saved)
                projection.nativeMapItem = pin.nativeMapItem
                selected = projection
                SaveHaptics.select()
            } catch {
                guard !Task.isCancelled, sessionIsCurrent, selected?.id == pin.id else { return }
                SaveHaptics.warning()
                saveError = copy("Couldn’t update visit status. Try again.", "暫時無法更新造訪狀態，請再試一次。", "暂时无法更新到访状态，请再试一次。", "訪問状況を更新できませんでした。もう一度お試しください。", "방문 상태를 업데이트하지 못했어요. 다시 시도해 주세요.")
            }
        }
    }

    private func isOwnedFriendVenue(_ pin: LiveMapPlace) -> Bool {
        guard let key = SaveFriendReminderPoint.key(pin.place) else { return false }
        return mapVM.places.contains { SaveFriendReminderPoint.key($0) == key }
    }

    private func saveFriendPost(_ pin: LiveMapPlace, source: LiveFriendMapFeed) {
        guard sessionIsCurrent, scenePhase == .active, friendsMapActive || showingFriendAlert || friendsTabActive, savingPinID == nil,
              let friend = source.filtered.first(where: { $0.pin.id == pin.id })
                ?? source.entries.first(where: { $0.pin.id == pin.id }) else { return }
        savingPinID = pin.id
        saveError = nil
        saveOperation = Task {
            defer { savingPinID = nil; saveOperation = nil }
            do {
                let place = try await source.savePost(id: friend.postID, into: mapVM)
                SaveHaptics.stamp()
                if friendPanel?.pinID == pin.id {
                    friendPanel = nil
                    selected = LiveMapPlace.savedDetail(place)
                } else if selected?.id == pin.id {
                    selected = LiveMapPlace.savedDetail(place)
                }
                await mapVM.loadPlaces(force: true)
            } catch {
                guard !(error is CancellationError), sessionIsCurrent, !Task.isCancelled else { return }
                if error is SavePlaceLimitError,
                   (try? mapVM.parkPlaceInUnplacedInbox(friend.unplacedVenue(ownerSubject: ownerSubject))) != nil {
                    if friendPanel?.pinID == pin.id { friendPanel = nil }
                } else if case SupabaseError.apiError(404, _) = error {
                    if friendPanel?.pinID == pin.id { friendPanel = nil }
                    if showingFriendAlert { source.clear() }
                    else if friendsMapActive || friendsTabActive { await source.refresh() }
                } else if showingFriendAlert || friendPanel?.pinID == pin.id || friendsTabActive {
                    saveError = copy("Couldn’t save. Try again.", "無法收藏，請重試。", "无法收藏，请重试。", "保存できませんでした。再試行してください。", "저장하지 못했어요. 다시 시도해 주세요.")
                }
            }
        }
    }

    private func save(_ pin: LiveMapPlace) {
        guard sessionIsCurrent, savingPinID == nil,
              let candidate = pin.confirmationCandidate else { return }
        savingPinID = pin.id; saveError = nil
        saveOperation = Task { @MainActor in
            defer { savingPinID = nil; saveOperation = nil }
            do {
                try Task.checkCancellation()
                guard sessionIsCurrent else { throw ReviewCandidateError.signInRequired }
                let place = try await LiveMapConfirmation.save(candidate, using: mapVM,
                    ownerSubject: ownerSubject, sessionGeneration: sessionGeneration)
                guard !Task.isCancelled, sessionIsCurrent, selected?.id == pin.id else { return }
                searchPin = nil
                var projection = LiveMapPlace.saved(place)
                projection?.nativeMapItem = pin.nativeMapItem
                selected = projection
                SaveHaptics.stamp()
            } catch {
                guard !Task.isCancelled, sessionIsCurrent, selected?.id == pin.id else { return }
                if case ReviewCandidateError.alreadySavedMapStamp = error,
                   let existing = pin.existingSavedProjection(in: mapVM.places) {
                    searchPin = nil
                    selected = existing
                    SaveHaptics.select()
                } else {
                    SaveHaptics.warning()
                    saveError = copy("Couldn’t save this place right now. Try again.", "暫時無法收藏此地點，請再試一次。", "暂时无法收藏此地点，请再试一次。", "この場所を保存できませんでした。もう一度お試しください。", "이 장소를 저장하지 못했어요. 다시 시도해 주세요.")
                }
            }
        }
    }

    private func finishPlaceDismissal() {
        if flushPendingProPaywallIfReady() { return }
        if let target = pendingGuideDestination {
            pendingGuideDestination = nil
            guard sessionIsCurrent, scenePhase == .active else { return }
            destination = .map
            switch target {
            case .list(let id): guideListToOpen = id
            case .manageLists: teamPresented = true
            }
            let wasRefreshingOuting = shouldRefreshOuting
            exploreState.openTripList()
            if wasRefreshingOuting, let id = guideListToOpen {
                guideListToOpen = nil
                performOutingAction { await outing.selectList(id) }
            }
            return
        }
    }

    private var teamSheet: some View {
        NavigationStack {
            teamForm
                .scrollContentBackground(.hidden)
                .background(EditsPalette.canvas)
                .toolbarBackground(.hidden, for: .navigationBar)
                .navigationTitle(copy("Plan together", "一起出遊", "一起出游", "一緒に計画", "함께 계획하기")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(copy("Done", "完成", "完成", "完了", "완료")) { teamPresented = false } } }
        }
        .preferredColorScheme(.light)
        .tint(EditsPalette.ink)
        .foregroundStyle(EditsPalette.ink)
    }

    @ViewBuilder
    private var teamForm: some View {
        if outing.isConfigured && !outing.sharedReadNeedsConnection {
            Form {
                Section(copy("Shared lists", "共同清單", "共享清单", "共有リスト", "공유 리스트")) {
                    ForEach(outing.lists) { list in
                        Button {
                            SaveHaptics.tap()
                            teamPresented = false
                            openTripListOnMap(list.id)
                        } label: {
                            HStack {
                                Text(list.title)
                                Spacer()
                                Text(copy("\(list.itemCount) \(list.itemCount == 1 ? "place" : "places")", "\(list.itemCount) 個地點", "\(list.itemCount) 个地点", "\(list.itemCount) 件", "장소 \(list.itemCount)곳"))
                                    .monospacedDigit()
                                    .foregroundStyle(EditsPalette.muted)
                            }
                        }
                    }
                    if outing.isLoading { ProgressView() }
                    if outing.error != nil {
                        Label(copy("Couldn’t complete this outing action. Try again.", "無法完成此次出遊操作，請重試。", "无法完成此次出游操作，请重试。", "この操作を完了できませんでした。もう一度お試しください。", "이 작업을 완료하지 못했어요. 다시 시도해 주세요."), systemImage: "exclamationmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.saveError)
                    }
                    if outing.notice != nil {
                        Text(copy("Your change was submitted. Reload the shared list to confirm it.", "你的變更已提交，請重新讀取共同清單以確認。", "你的更改已提交，请重新加载共享清单以确认。", "変更を送信しました。共有リストを再読み込みして確認してください。", "변경 사항이 제출되었어요. 공유 리스트를 새로고침해 확인하세요."))
                            .foregroundStyle(EditsPalette.muted)
                    }
                    if outing.error != nil || outing.notice != nil {
                        Button(copy("Reload shared list", "重新讀取共同清單", "重新加载共享清单", "共有リストを再読み込み", "공유 리스트 새로고침")) {
                            SaveHaptics.tap()
                            performOutingAction { await outing.refresh() }
                        }
                        .disabled(outing.isLoading || outing.isWorking)
                    }
                }.listRowBackground(EditsPalette.card)
                if let selectedListID = outing.selectedListID {
                    Section(copy("Active list places", "目前清單地點", "当前清单地点", "選択中リストの場所", "선택한 리스트 장소")) {
                        if sortedOutingItems.isEmpty {
                            Text(copy("No places in this shared list yet.", "這份共同清單還沒有地點。", "这份共享清单还没有地点。", "この共有リストにはまだ場所がありません。", "이 공유 리스트에 아직 장소가 없어요."))
                                .font(.caption)
                                .foregroundStyle(EditsPalette.muted)
                        } else {
                            ForEach(sortedOutingItems) { item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(EditsPalette.ink)
                                                .lineLimit(1)
                                            if item.isOverlapping || item.overlapCount >= 2 {
                                                collaborativeOverlapBadge(count: item.overlapCount)
                                            }
                                        }
                                        if !item.subtitle.isEmpty {
                                            Text(item.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(EditsPalette.muted)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    collaborativeHeartVoteButton(for: item)
                                    if outing.canDelete(item) {
                                        Button(role: .destructive) {
                                            SaveHaptics.tap()
                                            performOutingAction { await outing.deleteItem(itemID: item.id) }
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(EditsPalette.muted)
                                                .frame(width: 44, height: 44)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(copy("Remove place", "移除地點", "移除地点", "場所を削除", "장소 삭제"))
                                        .accessibilityIdentifier("live.team.item.delete.\(item.id.uuidString)")
                                    }
                                }
                                .accessibilityIdentifier("live.team.item.\(item.id.uuidString)")
                            }
                        }

                        Button {
                            SaveHaptics.tap()
                            Task { await cloneCollaborativeListToMyMap(listID: selectedListID) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "map.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(isCloningCollaborativeList
                                     ? copy("Saving to my map…", "正在收進我的地圖…", "正在收进我的地图…", "マイマップに保存中…", "내 지도에 저장 중…")
                                     : copy("Save to my map", "收進我的地圖", "收进我的地图", "マイマップに保存", "내 지도에 저장"))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(EditsPalette.ink)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .disabled(isCloningCollaborativeList || sortedOutingItems.isEmpty)
                        .accessibilityIdentifier("live.team.cloneToMyMap")

                        if let collaborativeCloneFeedback {
                            Text(collaborativeCloneFeedback)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(EditsPalette.muted)
                                .accessibilityIdentifier("live.team.cloneFeedback")
                        }

                        Button {
                            SaveHaptics.tap()
                            collaborativeCloneFeedback = nil
                            exploreState.select(.saved)
                            performOutingAction { await outing.selectList(nil) }
                        } label: {
                            Text(copy("Return to personal map", "返回個人地圖", "返回个人地图", "個人マップに戻る", "개인 지도로 돌아가기"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("live.team.clearActiveList")
                    }.listRowBackground(EditsPalette.card)

                    Section(copy("Members", "已加入成員", "已加入成员", "メンバー", "멤버")) {
                        ForEach(outing.members) { member in
                            Label(member.displayName, systemImage: member.role == .owner ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                        }
                        if outing.canInviteSelected {
                            Button(copy("Create an invite", "產生共同加店邀請", "生成邀请链接", "招待を作成", "초대 만들기")) {
                                SaveHaptics.tap()
                                performOutingAction { await outing.makeInvite() }
                            }.disabled(outing.isWorking)
                        }
                        if let url = outing.shareURL { ShareLink(copy("Share invite link", "分享邀請連結", "分享邀请链接", "招待リンクを共有", "초대 링크 공유"), item: url) }
                    }.listRowBackground(EditsPalette.card)
                }
                Section(copy("Create a shared list", "建立新的出遊清單", "创建新的出游清单", "共有リストを作成", "새 공유 리스트 만들기")) {
                    TextField(copy("For example: Saturday afternoon", "例如：週六下午", "例如：周六下午", "例：土曜日の午後", "예: 토요일 오후"), text: $newListTitle)
                    Button(copy("Create list", "建立清單", "创建清单", "リストを作成", "리스트 만들기")) {
                        SaveHaptics.tap()
                        performOutingAction { await outing.createList(title: newListTitle) }
                    }
                    .disabled(newListTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || outing.isWorking)
                }.listRowBackground(EditsPalette.card)
                Section(copy("Join with an invite code", "用朋友給的邀請碼加入", "用朋友给的邀请码加入", "招待コードで参加", "초대 코드로 참여")) {
                    TextField(copy("Invite code", "邀請碼", "邀请码", "招待コード", "초대 코드"), text: $joinCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(copy("Join list", "加入清單", "加入清单", "リストに参加", "리스트 참여")) {
                        SaveHaptics.tap()
                        performOutingAction { await outing.join(code: joinCode) }
                    }
                    .disabled(joinCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || outing.isWorking)
                }.listRowBackground(EditsPalette.card)
                Text(copy("Tap the heart to vote on shared spots. Places saved by 2+ people highlight automatically.", "點擊愛心可幫地點投票；雙方都存的地點會自動標示重疊徽章。", "点击爱心可为地点投票；双方都存的地点会自动标出重叠徽章。", "ハートをタップして投票できます。2人以上が保存した場所は自動でハイライトされます。", "하트를 눌러 장소에 투표할 수 있어요. 2명 이상 저장한 장소는 자동으로 강조돼요."))
                    .font(.caption).foregroundStyle(EditsPalette.muted)
            }
        } else {
            Form {
                Section {
                    Label(copy("Shared lists unavailable", "目前無法使用共同清單", "当前无法使用共享清单", "共有リストは利用できません", "공유 리스트를 사용할 수 없어요"), systemImage: "person.2")
                        .font(.headline)
                    Text(copy("Your personal saves are still available.", "你仍可查看自己的收藏。", "你仍可查看自己的收藏。", "自分の保存済みの場所は引き続き閲覧できます。", "내가 저장한 장소는 계속 볼 수 있어요."))
                    if outing.sharedReadNeedsConnection && outing.isConfigured {
                        Button(copy("Check connection and retry", "檢查連線後重試", "检查连接后重试", "接続を確認して再試行", "연결 확인 후 재시도")) {
                            performOutingAction { await outing.refresh() }
                        }
                        .accessibilityIdentifier("live.team.retryRead")
                    }
                    Button(copy("View my saves", "查看我的收藏", "查看我的收藏", "保存済みを見る", "내 저장 장소 보기")) {
                        teamPresented = false
                        navigate(to: .saved)
                    }
                    .accessibilityIdentifier("live.team.viewSaved")
                }.listRowBackground(EditsPalette.card)
            }
        }
    }

    private func collaborativeOverlapBadge(count: Int) -> some View {
        let label = count > 2
            ? copy("\(count) saved", "\(count) 人都存", "\(count) 人都存", "\(count)人が保存", "\(count)명 저장")
            : copy("Both saved", "雙方都存", "双方都存", "どちらも保存", "둘 다 저장")
        return HStack(spacing: 4) {
            Circle()
                .fill(EditsPalette.accent)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(EditsPalette.ink)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(EditsPalette.canvas, in: Capsule())
        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
        .accessibilityIdentifier("live.team.overlapBadge")
    }

    private func collaborativeHeartVoteButton(for item: SaveListItem) -> some View {
        Button {
            SaveHaptics.select()
            performOutingAction { await outing.toggleVote(itemID: item.id) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: item.viewerVoted ? "heart.fill" : "heart")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(item.viewerVoted ? EditsPalette.accent : EditsPalette.muted)
                Text("\(item.voteCount)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(EditsPalette.ink)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(EditsPalette.canvas, in: Capsule())
            .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(outing.pendingVoteItemIDs.contains(item.id))
        .accessibilityLabel(
            item.viewerVoted
                ? copy("Remove heart vote, \(item.voteCount) votes", "取消愛心投票，目前 \(item.voteCount) 票", "取消爱心投票，当前 \(item.voteCount) 票", "ハート投票を取り消す、現在 \(item.voteCount) 票", "하트 투표 취소, 현재 \(item.voteCount)표")
                : copy("Vote with heart, \(item.voteCount) votes", "愛心投票，目前 \(item.voteCount) 票", "爱心投票，当前 \(item.voteCount) 票", "ハートで投票、現在 \(item.voteCount) 票", "하트로 투표, 현재 \(item.voteCount)표")
        )
        .accessibilityIdentifier("live.team.vote.\(item.id.uuidString)")
    }

    private func collaborativeVenueRow(item: SaveListItem) -> some View {
        let symbol = (item.category ?? .food).iconName
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 42, height: 42)
                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    if item.isOverlapping || item.overlapCount >= 2 {
                        collaborativeOverlapBadge(count: item.overlapCount)
                    }
                }
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(2)
                Text(item.addedByDisplayName)
                    .font(.caption2)
                    .foregroundStyle(EditsPalette.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .padding(10)
        .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
    }

    @MainActor
    private func cloneCollaborativeListToMyMap(listID: UUID) async {
        guard !isCloningCollaborativeList, sessionIsCurrent else { return }
        isCloningCollaborativeList = true
        collaborativeCloneFeedback = nil
        defer { isCloningCollaborativeList = false }
        do {
            let result = try await mapVM.cloneCollaborativeListToMyMap(listID: listID)
            if result.overCap > 0 {
                SaveHaptics.warning()
                let capLimit = result.limit ?? SAVEProAccessPolicy.freeSavedPlaceLimit
                collaborativeCloneFeedback = copy(
                    "Saved \(result.newlySaved) spots (\(result.alreadySaved) already saved). \(result.overCap) exceeded the \(capLimit)-place free cap.",
                    "已收進 \(result.newlySaved) 個地點（\(result.alreadySaved) 個已在你的地圖），另有 \(result.overCap) 個超過免費 \(capLimit) 點上限。",
                    "已收进 \(result.newlySaved) 个地点（\(result.alreadySaved) 个已在你的地图），另有 \(result.overCap) 个超过免费 \(capLimit) 点上限。",
                    "\(result.newlySaved) 件を保存しました（\(result.alreadySaved) 件は保存済み）。\(result.overCap) 件は無料上限 \(capLimit) 件を超えています。",
                    "\(result.newlySaved)곳 저장 완료(\(result.alreadySaved)곳 이미 저장됨). \(result.overCap)곳은 무료 \(capLimit)곳 한도를 초과했어요."
                )
            } else if result.newlySaved > 0 {
                SaveHaptics.select()
                collaborativeCloneFeedback = copy(
                    "Saved \(result.newlySaved) \(result.newlySaved == 1 ? "spot" : "spots") to your map.",
                    "已將 \(result.newlySaved) 個地點收進你的地圖。",
                    "已将 \(result.newlySaved) 个地点收进你的地图。",
                    "\(result.newlySaved) 件をマイマップに保存しました。",
                    "\(result.newlySaved)곳을 내 지도에 저장했어요."
                )
            } else {
                collaborativeCloneFeedback = copy(
                    "All spots in this list are already on your map.",
                    "這份清單的地點都已經在你的地圖裡了。",
                    "这份清单的地点都已经在你的地图里了。",
                    "このリストの場所はすべてマイマップに保存済みです。",
                    "이 리스트의 장소는 모두 내 지도에 이미 저장되어 있어요."
                )
            }
        } catch {
            SaveHaptics.warning()
            collaborativeCloneFeedback = copy(
                "Couldn’t save this list to your map right now. Try again.",
                "暫時無法收進我的地圖，請稍後再試。",
                "暂时无法收进我的地图，请稍后再试。",
                "現在マイマップに保存できませんでした。もう一度お試しください。",
                "지금은 내 지도에 저장할 수 없어요. 다시 시도해 주세요."
            )
        }
    }

    private func venueRow(name: String, address: String, symbol: String, suffix: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 42, height: 42)
                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(EditsPalette.ink).lineLimit(1)
                Text(address).font(.caption).foregroundStyle(EditsPalette.muted).lineLimit(2)
                Text(suffix).font(.caption2).foregroundStyle(EditsPalette.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .padding(10)
        .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private func toggleStop(_ id: String) {
        guard !plan.started, !plan.isLoading else { return }
        if selectedStops.contains(id) { selectedStops.removeAll { $0 == id } }
        else if selectedStops.count < 6 { selectedStops.append(id) }
    }

}

@MainActor
struct LiveGuidePanel: View {
    let title: String
    @ObservedObject var plan: LiveRoutePlan
    let onManage: () -> Void
    let onSelect: (LiveMapPlace) -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Button(action: onManage) {
                    Image(systemName: "person.2").frame(width: 44, height: 44)
                }.savvyPressFeedback()
                    .accessibilityLabel(language.localized(english: "Shared lists and members", traditionalChinese: "共同清單與成員", simplifiedChinese: "共享清单与成员", japanese: "共有リストとメンバー", korean: "공유 리스트 및 멤버"))
                    .accessibilityIdentifier("live.team")
            }
            LiveGuideTimeline(plan: plan, onSelect: onSelect)
        }
    }
}

@MainActor
struct LiveGuideTimeline: View {
    @ObservedObject var plan: LiveRoutePlan
    let onSelect: (LiveMapPlace) -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(copy("SAVVY ROUTE", "SAVVY 順路指南", "SAVVY 顺路指南", "SAVVY ルート", "SAVVY 경로"))
                    .font(.caption.weight(.bold))
                    .tracking(1)
                Spacer()
                if !plan.started {
                    DatePicker(copy("Departure", "出發", "出发", "出発", "출발"), selection: $plan.beginsAt, displayedComponents: .hourAndMinute)
                        .labelsHidden().accessibilityLabel(copy("Departure time", "出發時間", "出发时间", "出発時刻", "출발 시간"))
                    Button(copy("Replan", "重排", "重排", "組み直す", "다시 계획")) {
                        SaveHaptics.tap()
                        plan.cancel()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(minHeight: 44)
                } else {
                    Text(copy("\(min(plan.currentIndex + 1, plan.stops.count)) of \(plan.stops.count)", "第 \(min(plan.currentIndex + 1, plan.stops.count))／\(plan.stops.count) 站", "第 \(min(plan.currentIndex + 1, plan.stops.count))/\(plan.stops.count) 站", "\(min(plan.currentIndex + 1, plan.stops.count)) / \(plan.stops.count) か所目", "\(min(plan.currentIndex + 1, plan.stops.count)) / \(plan.stops.count)번째"))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.ink)
                }
            }
            Text(copy("Walking routes · \(plan.dwellMinutes) min at each place · budget unconfirmed", "步行路線 · 每站預留 \(plan.dwellMinutes) 分 · 預算待確認", "步行路线 · 每站预留 \(plan.dwellMinutes) 分钟 · 预算待确认", "徒歩ルート・各場所 \(plan.dwellMinutes) 分滞在・予算未確認", "도보 경로 · 장소당 \(plan.dwellMinutes)분 체류 · 예산 미확인"))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(EditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(plan.stops.enumerated()), id: \.element.id) { index, pin in
                        let isCurrent = plan.started && index == plan.currentIndex
                        Button {
                            SaveHaptics.tap()
                            onSelect(pin)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(spacing: 6) {
                                    Text(plan.arrival(at: index), style: .time)
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                    ZStack {
                                        Circle().fill(isCurrent ? EditsPalette.ink : EditsPalette.card)
                                        if plan.started && index < plan.currentIndex { Image(systemName: "checkmark") }
                                        else { Text("\(index + 1)").monospacedDigit() }
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(isCurrent ? Color.white : EditsPalette.ink)
                                    .frame(width: 28, height: 28)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pin.place.name).font(.subheadline.weight(.semibold)).foregroundStyle(EditsPalette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(LivePlaceAddress.display(pin.place.address)).font(.caption).foregroundStyle(EditsPalette.muted).lineLimit(2)
                                    if index > 0, plan.routes.indices.contains(index - 1) {
                                        Label(copy("About \(Int(ceil(plan.routes[index - 1].expectedTravelTime / 60))) min walk", "步行約 \(Int(ceil(plan.routes[index - 1].expectedTravelTime / 60))) 分鐘", "步行约 \(Int(ceil(plan.routes[index - 1].expectedTravelTime / 60))) 分钟", "徒歩約 \(Int(ceil(plan.routes[index - 1].expectedTravelTime / 60))) 分", "도보 약 \(Int(ceil(plan.routes[index - 1].expectedTravelTime / 60)))분"), systemImage: "figure.walk")
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(EditsPalette.muted)
                                    }
                                    if isCurrent {
                                        Text(copy("Current stop", "目前這站", "当前这一站", "現在のスポット", "현재 장소"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(EditsPalette.ink)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(EditsPalette.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(isCurrent ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isCurrent ? 1.25 : 0.75)
                            )
                            .contentShape(Rectangle())
                        }.savvyPressFeedback().disabled(!plan.isAccessValidated)
                    }
                }
            }.scrollIndicators(.hidden)
            if !plan.started {
                routePrimaryButton(title: copy("Start this outing", "開始照行程走", "开始按行程出发", "お出かけを開始", "나들이 시작"), enabled: plan.isAccessValidated) {
                    SaveHaptics.tap()
                    plan.start()
                }
            } else if plan.stops.indices.contains(plan.currentIndex) {
                routePrimaryButton(title: copy("Finish stop · \(plan.stops[plan.currentIndex].place.name)", "完成這站 · \(plan.stops[plan.currentIndex].place.name)", "完成这站 · \(plan.stops[plan.currentIndex].place.name)", "このスポットを完了 · \(plan.stops[plan.currentIndex].place.name)", "이 장소 완료 · \(plan.stops[plan.currentIndex].place.name)"), enabled: plan.isAccessValidated) {
                    SaveHaptics.select()
                    plan.advance()
                }
            } else {
                Label(copy("Outing complete", "這次行程已走完", "这次行程已走完", "お出かけ完了", "나들이 완료"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
            }
            Text(copy("Progress is manual. Your visited places stay unchanged.", "手動記錄這次進度，不會更改地點的去過紀錄。", "进度由你手动记录，不会更改地点的去过状态。", "進捗は手動記録です。訪問済みの場所には反映されません。", "진행 상태는 수동으로 기록되며 방문한 장소 기록은 변경되지 않습니다."))
                .font(.caption).foregroundStyle(EditsPalette.muted).fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(EditsPalette.ink)
    }

    private func routePrimaryButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 50)
                .padding(.horizontal, 14)
                .foregroundStyle(enabled ? Color.white : EditsPalette.muted)
                .background(enabled ? EditsPalette.ink : EditsPalette.card, in: Capsule())
                .overlay(Capsule().stroke(enabled ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
        }
        .savvyPressFeedback(prominent: true)
        .disabled(!enabled)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

/// In-memory only: owned by the current account root, never persisted or shared.
@MainActor
final class LiveMapSearchModel: ObservableObject {
    enum Failure { case empty, unavailable }
    @Published var query = ""
    @Published private(set) var values: [LiveMapPlace] = []
    @Published private(set) var searching = false
    @Published private(set) var failure: Failure?
    @Published private(set) var recent: [String] = []
    private var requestedQuery: String?
    private var generation = 0
    private var request: MKLocalSearch?
    private var operation: Task<Void, Never>?
    private let lookup: ((String, MKCoordinateRegion) async throws -> [LiveMapPlace])?

    init(lookup: ((String, MKCoordinateRegion) async throws -> [LiveMapPlace])? = nil) {
        self.lookup = lookup
    }

    func queryChanged(region: MKCoordinateRegion) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != requestedQuery else { return }
        cancel()
        values = []; failure = nil
        requestedQuery = text
        guard text.count >= 2 else { return }
        search(text, region: region, debounce: true)
    }

    func submit(_ text: String? = nil, region: MKCoordinateRegion) {
        if let text { query = text }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { queryChanged(region: region); return }
        remember(text)
        search(text, region: region, debounce: false)
    }

    func rememberSelection() { remember(query) }
    func clearRecent() { recent = [] }
    func reset() {
        cancel(); query = ""; values = []; failure = nil; recent = []; requestedQuery = nil
    }
    func cancel() {
        generation &+= 1
        operation?.cancel(); request?.cancel()
        operation = nil; request = nil; searching = false
    }
    func suspend() {
        let wasSearching = searching
        cancel()
        if wasSearching { requestedQuery = nil }
    }
    func resume(region: MKCoordinateRegion) {
        if requestedQuery == nil { queryChanged(region: region) }
    }
    private func remember(_ value: String) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        recent.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        recent.insert(value, at: 0)
        recent = Array(recent.prefix(6))
    }
    private func search(_ text: String, region: MKCoordinateRegion, debounce: Bool) {
        cancel(); values = []; failure = nil; searching = true; requestedQuery = text
        let ticket = generation
        operation = Task { [weak self] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(350)) }
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                let results: [LiveMapPlace]
                if let lookup = self.lookup {
                    results = try await lookup(text, region)
                } else {
                    let input = MKLocalSearch.Request()
                    input.naturalLanguageQuery = text; input.region = region
                    let request = MKLocalSearch(request: input)
                    self.request = request
                    results = try await request.start().mapItems.compactMap(LiveMapPlace.search)
                }
                guard !Task.isCancelled, self.generation == ticket else { return }
                self.values = results
                self.failure = results.isEmpty ? .empty : nil
                self.searching = false; self.request = nil; self.operation = nil
            } catch {
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                self.failure = .unavailable
                self.searching = false; self.request = nil; self.operation = nil
            }
        }
    }
}

@MainActor
struct LiveMapSearch: View {
    @ObservedObject var model: LiveMapSearchModel
    let region: MKCoordinateRegion
    @Binding var detent: PresentationDetent
    let onPick: (LiveMapPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    private var isEmpty: Bool { model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                if isEmpty { initialContent }
                else if model.searching {
                    HStack(spacing: 12) {
                        SavvyLoadingCloud().frame(width: 56, height: 38)
                        Text(copy("Searching…", "搜尋中…", "搜索中…", "検索中…", "검색 중…"))
                            .foregroundStyle(EditsPalette.ink)
                    }.listRowBackground(EditsPalette.card)
                        .accessibilityIdentifier("live.map.search.loading")
                } else if let failure = model.failure {
                    VStack(alignment: .leading, spacing: 12) {
                        if failure == .empty {
                            Text(copy("No matching places. Try another name or address.", "沒有找到對應地點，可換個店名或地址。", "未找到匹配地点，可换个店名或地址。", "一致する場所が見つかりません。別の名前や住所をお試しください。", "일치하는 장소를 찾지 못했어요. 다른 이름이나 주소를 입력해 보세요."))
                                .foregroundStyle(EditsPalette.muted)
                        } else {
                            Label(copy("Search is unavailable right now. Try again.", "目前無法完成搜尋，請稍後重試。", "暂时无法完成搜索，请稍后重试。", "現在検索できません。もう一度お試しください。", "지금은 검색할 수 없어요. 다시 시도해 주세요."), systemImage: "exclamationmark.circle.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.saveError)
                            Button {
                                SaveHaptics.tap()
                                submit()
                            } label: {
                                Text(copy("Try again", "重試", "重试", "再試行", "다시 시도"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .background(EditsPalette.ink, in: Capsule())
                            }
                            .savvyPressFeedback(prominent: true)
                            .accessibilityIdentifier("live.map.search.retry")
                        }
                    }.listRowBackground(EditsPalette.card)
                        .accessibilityIdentifier("live.map.search.message")
                } else if model.values.isEmpty {
                    Text(copy("Keep typing, or press Search.", "繼續輸入，或按搜尋。", "继续输入，或点击搜索。", "入力を続けるか、検索を押してください。", "계속 입력하거나 검색을 눌러 주세요."))
                        .foregroundStyle(EditsPalette.muted).listRowBackground(Color.clear)
                }
                ForEach(model.values) { pin in
                    Button {
                        SaveHaptics.tap()
                        model.rememberSelection(); onPick(pin); dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(EditsPalette.ink)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(pin.place.name).font(.headline).foregroundStyle(EditsPalette.ink)
                                Text(LivePlaceAddress.display(pin.place.address)).font(.caption).foregroundStyle(EditsPalette.muted)
                                Text(copy("View on map", "在地圖查看", "在地图查看", "マップで見る", "지도에서 보기")).font(.caption2).foregroundStyle(EditsPalette.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(EditsPalette.muted)
                        }.padding(.vertical, 7).contentShape(Rectangle())
                    }.savvyPressFeedback().listRowBackground(EditsPalette.card)
                        .accessibilityIdentifier("live.map.search.result." + pin.id)
                }
            }
            .scrollContentBackground(.hidden)
            .background(EditsPalette.canvas)
            .scrollDismissesKeyboard(.interactively)
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: copy("Search places or addresses", "搜尋地點或地址", "搜索地点或地址", "場所や住所を検索", "장소 또는 주소 검색"))
            .modifier(LiveSearchToolbarVisibility())
            .onChange(of: model.query) { _, _ in model.queryChanged(region: region) }
            .onSubmit(of: .search) { submit() }
            .navigationTitle(copy("Search map", "搜尋地圖", "搜索地图", "マップを検索", "지도 검색")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(copy("Done", "完成", "完成", "完了", "완료")) { dismiss() }.accessibilityIdentifier("live.map.search.close")
            } }
        }
        .preferredColorScheme(.light)
        .tint(EditsPalette.ink)
        .foregroundStyle(EditsPalette.ink)
        .savvyInputFeedback()
        .onAppear { model.resume(region: region) }
        .onDisappear { model.suspend() }
    }

    @ViewBuilder private var initialContent: some View {
        Section {
            HStack(spacing: 12) {
                nearby("Food", "美食", "美食", "グルメ", "맛집", symbol: "fork.knife", id: "food")
                nearby("Coffee", "咖啡", "咖啡", "カフェ", "카페", symbol: "cup.and.saucer", id: "coffee")
                nearby("Sights", "景點", "景点", "観光", "명소", symbol: "binoculars", id: "sights")
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        } header: { Text(copy("Search this map area", "搜尋這個區域", "搜索该区域", "このエリアを検索", "이 지도 영역 검색")) }
        if !model.recent.isEmpty {
            Section {
                ForEach(model.recent, id: \.self) { text in
                    Button {
                        SaveHaptics.tap()
                        submit(text)
                    } label: {
                        Label(text, systemImage: "clock").frame(minHeight: 44)
                    }.listRowBackground(EditsPalette.card)
                        .accessibilityIdentifier("live.map.search.recent." + text)
                }
            } header: {
                HStack {
                    Text(copy("Recent searches", "最近搜尋", "最近搜索", "最近の検索", "최근 검색"))
                    Spacer()
                    Button(copy("Clear", "清除", "清除", "クリア", "지우기")) {
                        SaveHaptics.tap()
                        model.clearRecent()
                    }
                    .frame(minHeight: 44).accessibilityIdentifier("live.map.search.clearRecent")
                }
            }
        }
    }
    private func nearby(_ en: String, _ zhHant: String, _ zhHans: String, _ ja: String, _ ko: String, symbol: String, id: String) -> some View {
        let label = copy(en, zhHant, zhHans, ja, ko)
        return Button {
            SaveHaptics.tap()
            submit(label)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3)
                Text(label).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
            .padding(.vertical, 8)
            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
            )
        }
        .savvyPressFeedback()
        .foregroundStyle(EditsPalette.ink)
        .accessibilityIdentifier("live.map.search.nearby." + id)
    }
    private func submit(_ text: String? = nil) {
        detent = .large
        model.submit(text, region: region)
    }
    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}
private struct LiveSearchToolbarVisibility: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 17.1, *) {
            content.searchPresentationToolbarBehavior(.avoidHidingContent)
        } else { content }
    }
}

/// One material entry for floating chrome; reading content keeps its opaque surfaces.
/// Leave system sheets on their native Liquid Glass on iOS 26; older
/// systems use an adaptive native material with an opaque accessible fallback.
private struct LivePlaceSheetMaterial: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency { content.presentationBackground(EditsPalette.canvas) }
        else if #available(iOS 26.0, *) { content }
        else { content.presentationBackground(.regularMaterial) }
    }
}

private struct LiveMapWeatherCard: View {
    let area: PocketCityForecast.Area?
    let forecast: PocketCityForecast.Result?
    @Environment(\.appLanguageSettings) private var language
    @State private var showsForecast = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let reading = forecast?.current(at: context.date)
            Button {
                SaveHaptics.tap()
                showsForecast = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: reading.map(symbol) ?? "cloud")
                    Text(reading?.celsius.map(degrees) ?? "—")
                        .monospacedDigit()
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(EditsPalette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .frame(minWidth: 34, minHeight: 34)
                .background(Color.white.opacity(0.94), in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .savvyPressFeedback()
            .disabled(reading?.celsius == nil)
            .accessibilityLabel(copy("Weather", "天氣", "天气", "天気", "날씨"))
            .accessibilityValue(reading?.celsius.map(degrees) ?? copy("Unavailable", "暫無資料", "暂无数据", "データなし", "정보 없음"))
            .accessibilityHint(copy("Shows the hourly forecast", "查看逐小時預報", "查看逐小时预报", "1時間ごとの予報を表示", "시간별 예보 보기"))
            .accessibilityIdentifier("live.map.weather")
            .popover(isPresented: $showsForecast, arrowEdge: .top) {
                hourlyForecast(at: context.date)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private func hourlyForecast(at now: Date) -> some View {
        let taipeiZone = area.flatMap { value in
            (249...253).contains(value.latitudeTenths) && (1213...1218).contains(value.longitudeTenths)
                ? TimeZone(identifier: "Asia/Taipei") : nil
        }
        let format = Date.FormatStyle(locale: language.locale, timeZone: taipeiZone ?? .autoupdatingCurrent)
            .hour().minute()
        return VStack(alignment: .leading, spacing: 8) {
            Text(copy("Hourly forecast", "逐小時預報", "逐小时预报", "1時間ごとの予報", "시간별 예보")).font(.headline)
            Text(taipeiZone == nil ? copy("Device time", "裝置時間", "设备时间", "端末の時刻", "기기 시간") : copy("Taipei time", "台北時間", "台北时间", "台北時間", "타이베이 시간"))
                .font(.caption).foregroundStyle(EditsPalette.muted)
            ForEach(forecast?.upcoming(at: now) ?? []) { hour in
                HStack {
                    Text(hour.time.formatted(format))
                    Spacer()
                    Image(systemName: symbol(hour))
                    Text(hour.celsius.map(degrees) ?? "—").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            Link(copy("Data from MET Norway", "資料來源 MET Norway", "数据来源 MET Norway", "データ提供：MET Norway", "데이터 제공: MET Norway"),
                 destination: URL(string: "https://docs.api.met.no/doc/locationforecast/")!)
                .font(.caption)
        }
        .frame(idealWidth: 220)
        .padding(16)
    }

    private func symbol(_ reading: PocketCityForecast.Reading) -> String {
        if reading.symbol.contains("thunder") { return "cloud.bolt.rain.fill" }
        if reading.symbol.contains("snow") || reading.symbol.contains("sleet") { return "cloud.snow.fill" }
        if reading.symbol.contains("fog") { return "cloud.fog.fill" }
        if reading.symbol.hasPrefix("partlycloudy") {
            return reading.isNight ? "cloud.moon.fill" : "cloud.sun.fill"
        }
        switch PocketCityForecast.weather(for: reading.symbol) {
        case .day: return reading.isNight ? "moon.stars.fill" : "sun.max.fill"
        case .rain: return "cloud.rain.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .cloudy: return "cloud.fill"
        default: return "cloud"
        }
    }

    private func degrees(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0))))°"
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

private struct LiveMapPanelGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if reduceTransparency { shape.fill(EditsPalette.canvas) }
        else if #available(iOS 26.0, *) { Color.clear.glassEffect(.regular, in: shape) }
        else { shape.fill(.regularMaterial) }
    }
}

private struct LiveFloatingGlass<GlassShape: Shape>: ViewModifier {
    let shape: GlassShape
    let tint: Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(
                .regular.tint(tint).interactive(!reduceMotion),
                in: shape)
        } else {
            content
                .background(tint ?? EditsPalette.card, in: shape)
                .overlay(shape.stroke(EditsPalette.hairline, lineWidth: 1))
        }
    }
}

extension View {
    func liveFloatingGlass<GlassShape: Shape>(in shape: GlassShape, prominent: Bool = false) -> some View {
        modifier(LiveFloatingGlass(shape: shape, tint: prominent ? EditsPalette.ink : nil))
    }
}

/// Local clusters stay separate at rest: the merge threshold is below their 12pt gap.
struct LiveFloatingGlassGroup<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *), !reduceTransparency, !reduceMotion {
            GlassEffectContainer(spacing: 6) { content }
        } else {
            content
        }
    }
}

// MARK: - Build 236 Multi-Turn Conversational Search + Savvy AI Thread

/// Pure, deterministic modal/sheet/selection state-machine gate for `LivePlanningMapRoot` (`INV-F2`).
/// Ensures map selection, bottom overlays, and `.fullScreenCover` Pro Paywall never collide with
/// sibling `.sheet` presentations or leave the canvas locked by an expanded Settings Ear.
enum LivePlanningModalStateGate {
    enum PaywallPresentationAction: Equatable {
        case presentImmediately
        case dismissSiblingSheetsThenPresent
    }

    static func canSelectMapPin(
        isMounted: Bool,
        scenePhaseActive: Bool,
        isMapDestination: Bool,
        searchPresented: Bool,
        teamPresented: Bool,
        reviewInboxPresented: Bool,
        assistantPresented: Bool,
        hasSelectedPlace: Bool,
        unifiedAISheetPresented: Bool,
        proPaywallPresented: Bool
    ) -> Bool {
        isMounted
            && scenePhaseActive
            && isMapDestination
            && !searchPresented
            && !teamPresented
            && !reviewInboxPresented
            && !assistantPresented
            && !hasSelectedPlace
            && !unifiedAISheetPresented
            && !proPaywallPresented
    }

    static func isBottomOverlayBlocked(
        assistantPresented: Bool,
        moseyShowCheckInSheet: Bool,
        hasSelectedPlace: Bool,
        reviewInboxPresented: Bool,
        teamPresented: Bool,
        hasTripsLaunchPlan: Bool,
        unifiedAISheetPresented: Bool,
        proPaywallPresented: Bool
    ) -> Bool {
        assistantPresented
            || moseyShowCheckInSheet
            || hasSelectedPlace
            || reviewInboxPresented
            || teamPresented
            || hasTripsLaunchPlan
            || unifiedAISheetPresented
            || proPaywallPresented
    }

    static func shouldDismissUnifiedAISheetOnBottomOverlayBlock(
        bottomOverlayBlocked: Bool,
        unifiedAISheetPresented: Bool
    ) -> Bool {
        bottomOverlayBlocked && !unifiedAISheetPresented
    }

    static func hasActiveSiblingSheet(
        hasSelectedPlace: Bool,
        searchPresented: Bool,
        teamPresented: Bool,
        reviewInboxPresented: Bool,
        unifiedAISheetPresented: Bool,
        assistantPresented: Bool,
        hasTripsLaunchPlan: Bool
    ) -> Bool {
        hasSelectedPlace
            || searchPresented
            || teamPresented
            || reviewInboxPresented
            || unifiedAISheetPresented
            || assistantPresented
            || hasTripsLaunchPlan
    }

    static func paywallPresentationAction(hasActiveSiblingSheet: Bool) -> PaywallPresentationAction {
        hasActiveSiblingSheet ? .dismissSiblingSheetsThenPresent : .presentImmediately
    }
}

/// One message turn in the unified Bottom Search + Savvy AI multi-turn conversation thread.
struct LiveUnifiedSearchChatTurn: Identifiable, Equatable {
    enum Role: String, Equatable, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    let text: String
    let matchedPlaceIDs: [UUID]
    let groundingPlaces: [LiveAssistantGroundingPlace]
    let taxiCard: LiveGroundedTaxiCard?
    let detectedURL: String?
    let isError: Bool
    let retryQuery: String?
    let isDailyAILimitReached: Bool
    let dailyAILimit: Int?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        matchedPlaceIDs: [UUID] = [],
        groundingPlaces: [LiveAssistantGroundingPlace] = [],
        taxiCard: LiveGroundedTaxiCard? = nil,
        detectedURL: String? = nil,
        isError: Bool = false,
        retryQuery: String? = nil,
        isDailyAILimitReached: Bool = false,
        dailyAILimit: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.matchedPlaceIDs = matchedPlaceIDs
        self.groundingPlaces = groundingPlaces
        self.taxiCard = taxiCard
        self.detectedURL = detectedURL
        self.isError = isError
        self.retryQuery = retryQuery
        self.isDailyAILimitReached = isDailyAILimitReached
        self.dailyAILimit = dailyAILimit
    }

    func toHistoryRecord() -> SavvyAIChatTurnRecord {
        SavvyAIChatTurnRecord(
            id: id,
            role: role == .user ? .user : .assistant,
            text: text,
            matchedPlaceIDs: matchedPlaceIDs,
            groundingPlaces: groundingPlaces.map {
                SavvyAIChatGroundingPlaceRecord(
                    title: $0.title,
                    uri: $0.uri,
                    placeId: $0.placeId
                )
            },
            taxiCard: taxiCard.map {
                SavvyAIChatTaxiCardRecord(
                    placeID: $0.place.id,
                    localName: $0.localName,
                    localAddress: $0.localAddress
                )
            },
            detectedURL: detectedURL,
            isError: isError,
            retryQuery: retryQuery,
            isDailyAILimitReached: isDailyAILimitReached,
            dailyAILimit: dailyAILimit
        )
    }

    init(record: SavvyAIChatTurnRecord, placesByID: [UUID: Place]) {
        self.id = record.id
        self.role = record.role == .user ? .user : .assistant
        self.text = record.text
        self.matchedPlaceIDs = record.matchedPlaceIDs
        self.groundingPlaces = record.groundingPlaces.map {
            LiveAssistantGroundingPlace(
                title: $0.title,
                uri: $0.uri,
                placeId: $0.placeId
            )
        }
        if let taxi = record.taxiCard, let place = placesByID[taxi.placeID] {
            self.taxiCard = LiveGroundedTaxiCard(
                place: place,
                localName: taxi.localName,
                localAddress: taxi.localAddress
            )
        } else {
            self.taxiCard = nil
        }
        self.detectedURL = record.detectedURL
        self.isError = record.isError
        self.retryQuery = record.retryQuery
        self.isDailyAILimitReached = record.isDailyAILimitReached
        self.dailyAILimit = record.dailyAILimit
    }
}

/// Pure, testable multi-turn request builder & response sanitizer for the unified Search + Savvy AI drawer.
/// Sends sanitized multi-turn `history` (`LiveCityDayPlannerAI.sanitizeHistory`) plus real `latitude`, `longitude`,
/// and `openingHours` (`LiveCityDayPlannerAI.extractOpeningHours`) on every saved place.
enum LiveUnifiedSearchConversation {
    static func refinementChips(language: AppLanguage) -> [String] {
        switch language {
        case .english:
            return ["Less rushed", "Add walking & browsing", "Swap in cafes", "Keep in one area"]
        case .traditionalChinese:
            return ["不要太趕", "多加散步/逛街", "換成咖啡廳", "集中在同一區"]
        case .simplifiedChinese:
            return ["不要太赶", "多加散步/逛街", "换成咖啡厅", "集中在同一区"]
        case .japanese:
            return ["もう少しゆったり", "散歩・街歩きを追加", "カフェに変更", "同じエリアにまとめる"]
        case .korean:
            return ["여유롭게 조정", "산책·구경 추가", "카페로 변경", "한 구역에 모으기"]
        }
    }

    static func historyPayload(from turns: [LiveUnifiedSearchChatTurn]) -> [SaveAssistantHistoryTurn]? {
        let raw = turns
            .filter { !$0.isError }
            .map { SaveAssistantHistoryTurn(role: $0.role.rawValue, text: $0.text) }
        return LiveCityDayPlannerAI.sanitizeHistory(raw)
    }

    static func inferCity(
        query: String,
        activeCity: LiveCityFilter,
        turns: [LiveUnifiedSearchChatTurn]
    ) -> LiveCityFilter {
        if let mentioned = detectMentionedCity(in: query) {
            return mentioned
        }
        if activeCity != .all {
            return activeCity
        }
        for turn in turns.reversed() where turn.role == .user && !turn.isError {
            if let mentioned = detectMentionedCity(in: turn.text) {
                return mentioned
            }
        }
        return .all
    }

    private static func detectMentionedCity(in text: String) -> LiveCityFilter? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "臺", with: "台")
        guard !normalized.isEmpty else { return nil }
        return LiveCityFilter.allCases.first { candidate in
            guard candidate != .all else { return false }
            return AppLanguage.allCases.contains { lang in
                let name = candidate.displayName(language: lang).replacingOccurrences(of: "臺", with: "台")
                return !name.isEmpty && normalized.localizedStandardContains(name)
            }
        }
    }

    /// Expands concise trip-planning quick prompt chips (e.g. `"台北 2 天順路行程"`, `"上海一日散步行程"`)
    /// into the realistic anti-all-eating human-paced itinerary prompt while keeping the user's chat bubble crisp.
    static func resolvedPromptQuery(
        for rawQuery: String,
        city: LiveCityFilter,
        language: AppLanguage
    ) -> String {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard city != .all else { return trimmed }
        switch trimmed {
        case "台北 2 天順路行程", "台北 2 天顺路行程", "Taipei 2-day route plan", "台北 2日間おすすめルート", "타이베이 2일 동선 코스":
            return LiveCityDayPlannerAI.buildPrompt(city: .taipei, dayCount: 2, language: language)
        case "上海一日散步行程", "Shanghai 1-day walking route", "上海 1日お散歩コース", "상하이 하루 산책 코스":
            return LiveCityDayPlannerAI.buildPrompt(city: .shanghai, dayCount: 1, language: language)
        default:
            return trimmed
        }
    }

    static func buildAssistantRequest(
        query: String,
        places: [Place],
        language: AppLanguage,
        activeCity: LiveCityFilter = .all,
        turns: [LiveUnifiedSearchChatTurn]
    ) -> SaveAssistantQueryRequest? {
        let resolvedCity = inferCity(query: query, activeCity: activeCity, turns: turns)
        let history = historyPayload(from: turns)
        let effectiveQuery = resolvedPromptQuery(for: query, city: resolvedCity, language: language)
        return LiveGroundedAssistantClient.buildRequest(
            query: effectiveQuery,
            places: places,
            language: language,
            activeCity: resolvedCity,
            history: history
        )
    }

    static func sanitizeResponse(
        _ response: SaveAssistantQueryResponse,
        query: String,
        places: [Place],
        language: AppLanguage
    ) -> LiveGroundedAssistantReply {
        let fallback = LiveGroundedPlaceAssistant.evaluate(query: query, in: places)
        return LiveGroundedAssistantClient.sanitize(
            response: response,
            against: places,
            language: language,
            fallback: fallback
        )
    }

    static func makeThreadRecord(
        id: UUID,
        existingCreatedAt: Date?,
        turns: [LiveUnifiedSearchChatTurn],
        city: LiveCityFilter,
        now: Date = Date()
    ) -> SavvyAIChatThreadRecord {
        let turnRecords = turns.map { $0.toHistoryRecord() }
        return SavvyAIChatThreadRecord(
            id: id,
            title: SavvyAIChatThreadRecord.derivedTitle(from: turnRecords),
            cityRawValue: city.rawValue,
            createdAt: existingCreatedAt ?? now,
            updatedAt: now,
            turns: turnRecords
        )
    }

    static func restoreTurns(
        from thread: SavvyAIChatThreadRecord,
        places: [Place]
    ) -> [LiveUnifiedSearchChatTurn] {
        let placesByID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        return thread.turns.map { LiveUnifiedSearchChatTurn(record: $0, placesByID: placesByID) }
    }

    static func restoreCity(from thread: SavvyAIChatThreadRecord) -> LiveCityFilter {
        LiveCityFilter(rawValue: thread.cityRawValue) ?? .all
    }
}

/// Pure Edits Monochrome Light large full-height scrollable multi-turn conversation sheet
/// expanding from below the top safe area down to the bottom input pill + refinement chip bar.
/// Uses ONE clean vertical `ScrollView` with `.scrollDismissesKeyboard(.interactively)` and
/// ZERO competing drag gestures on the scroll container so multi-turn history scrolls smoothly.
@MainActor
struct LiveUnifiedSearchAIConversationSheet: View {
    let turns: [LiveUnifiedSearchChatTurn]
    let places: [Place]
    let aiState: LiveUnifiedSearchAIState
    var activeCity: LiveCityFilter = .all
    var isKeyboardFocused: Bool = false
    let onSendFollowUp: (String) -> Void
    let onStopAI: () -> Void
    let onNewChat: () -> Void
    var onSwitchToSearch: (() -> Void)? = nil
    var onDismissKeyboard: (() -> Void)? = nil
    var onUpgradeToPro: ((Int) -> Void)? = nil
    let onOpenPlace: (Place) -> Void
    let onCaptureURL: (String) -> Void
    var onDismiss: (() -> Void)? = nil
    var composerQuery: Binding<String>? = nil
    var composerFocusBinding: FocusState<Bool>.Binding? = nil
    var onComposerClear: (() -> Void)? = nil
    var onComposerAskSavvy: (() -> Void)? = nil
    var isFullScreenSheet: Bool = false
    var savedHistoryCount: Int = 0
    var onOpenHistory: (() -> Void)? = nil
    var avatarSpace: Namespace.ID?
    var onReviewRoute: (([Place]) -> Void)?

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var copiedTaxiTurnID: UUID? = nil

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var headerSubtitle: String {
        if activeCity != .all {
            let cityName = activeCity.displayName(language: language.language)
            if turns.count > 1 {
                return copy("Trip chat · \(cityName) · \(turns.count) msgs", "多輪行程討論 · \(cityName) · \(turns.count) 則", "多轮行程讨论 · \(cityName) · \(turns.count) 条", "旅行チャット · \(cityName) · \(turns.count) 件", "여행 채팅 · \(cityName) · \(turns.count)개")
            }
            return copy("Trip & place chat · \(cityName)", "多輪行程討論 · \(cityName)", "多轮行程讨论 · \(cityName)", "旅行・スポット相談 · \(cityName)", "여행·장소 채팅 · \(cityName)")
        }
        if turns.count > 1 {
            return copy("Trip planner · \(turns.count) msgs", "行程規劃討論 · \(turns.count) 則", "行程规划讨论 · \(turns.count) 条", "旅行プランナー · \(turns.count) 件", "여행 플래너 · \(turns.count)개")
        }
        return copy("Trip planner & saved spots", "行程規劃與收藏夥伴", "行程规划与收藏伙伴", "旅行プラン＆保存スポット", "여행 플래너 및 저장 장소")
    }

    private var showsRefinementChips: Bool {
        guard !aiState.isThinking, let last = turns.last else { return false }
        return last.role == .assistant && !last.isError
    }

    private var headerAvatarMood: SavvyCompanionMood {
        if aiState.isThinking { return .thinking }
        if let draft = composerQuery?.wrappedValue, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .searching
        }
        if aiState.isFailed { return .confused }
        if let last = turns.last {
            if last.isDailyAILimitReached || last.isError { return .confused }
            if last.role == .assistant { return .happy }
        }
        return .listening
    }

    // Keep the avatar anchored when the keyboard adds a fifth action on iPhone.
    private func headerControl(_ symbol: String, title: String? = nil) -> some View {
        let visibleTitle = horizontalSizeClass == .regular ? title : nil
        return HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
            if let visibleTitle {
                Text(visibleTitle)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(EditsPalette.ink)
        .padding(.horizontal, visibleTitle == nil ? 0 : 10)
        .frame(minWidth: 30, minHeight: 30)
        .background(EditsPalette.card, in: Capsule())
        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .fixedSize()
    }

    var body: some View {
        let placesByID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })

        let sheetBody = VStack(spacing: 0) {
            // Fixed top header bar (in legacy overlay mode includes grabber + drag-to-dismiss;
            // in native full-screen `.sheet` uses native `.presentationDragIndicator(.visible)`)
            VStack(spacing: 8) {
                if !isFullScreenSheet {
                    Capsule()
                        .fill(EditsPalette.hairline)
                        .frame(width: 36, height: 4)
                        .padding(.top, 8)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 6) {
                    SavvyAIAvatar(
                        size: SavvyAIAvatar.headerSize,
                        mood: headerAvatarMood,
                        interactive: true
                    )
                    .modifier(SavvyAIAnchor(space: avatarSpace))
                    .accessibilityLabel(copy("Savvy trip planner companion", "Savvy 行程規劃夥伴", "Savvy 行程规划伙伴", "Savvy 旅行プランナー", "Savvy 여행 플래너"))
                    .accessibilityIdentifier("live.searchAI.headerAvatar")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Savvy AI")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        ViewThatFits(in: .horizontal) {
                            Text(headerSubtitle)
                            Text(activeCity == .all
                                ? copy("Trip planner", "行程規劃", "行程规划", "旅行プランナー", "여행 플래너")
                                : activeCity.displayName(language: language.language))
                        }
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(1)
                        .accessibilityLabel(headerSubtitle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 2) {
                        if isKeyboardFocused, let onDismissKeyboard {
                            Button {
                                SaveHaptics.tap()
                                onDismissKeyboard()
                            } label: {
                                headerControl("keyboard.chevron.compact.down")
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("Hide keyboard", "收起鍵盤", "收起键盘", "キーボードを閉じる", "키보드 숨기기"))
                            .accessibilityIdentifier("live.searchAI.dismissKeyboard")
                        }

                        if savedHistoryCount > 0, let onOpenHistory {
                            Button {
                                SaveHaptics.tap()
                                onOpenHistory()
                            } label: {
                                headerControl("clock.arrow.circlepath")
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("Chat history (\(savedHistoryCount))", "歷史對話紀錄（\(savedHistoryCount)）", "历史对话记录（\(savedHistoryCount)）", "チャット履歴（\(savedHistoryCount)）", "채팅 기록 (\(savedHistoryCount))"))
                            .accessibilityIdentifier("live.searchAI.history")
                        }

                        if let onSwitchToSearch {
                            Button {
                                SaveHaptics.tap()
                                onSwitchToSearch()
                            } label: {
                                headerControl("magnifyingglass", title: copy("Search", "搜尋", "搜索", "検索", "검색"))
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("Search saved places", "搜尋收藏", "搜索收藏", "保存した場所を検索", "저장한 장소 검색"))
                            .accessibilityIdentifier("live.searchAI.switchToSearch")
                        }

                        if !turns.isEmpty {
                            Button {
                                SaveHaptics.tap()
                                onNewChat()
                            } label: {
                                headerControl("square.and.pencil", title: copy("New", "新對話", "新对话", "新規", "새 채팅"))
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("New chat", "新對話", "新对话", "新規チャット", "새 채팅"))
                            .accessibilityIdentifier("live.searchAI.newChat")
                        }

                        if let onDismiss {
                            Button {
                                SaveHaptics.tap()
                                onDismiss()
                            } label: {
                                headerControl("xmark")
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("Close chat", "關閉對話", "关闭对话", "チャットを閉じる", "채팅 닫기"))
                            .accessibilityIdentifier("live.searchAI.collapse")
                        }
                    }
                }
                .padding(.leading, isFullScreenSheet ? 12 : 10)
                .padding(.trailing, isFullScreenSheet ? 16 : 14)
                .padding(.top, isFullScreenSheet ? 14 : 0)
                .padding(.bottom, isFullScreenSheet ? 12 : 10)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: isFullScreenSheet ? 10_000 : 24)
                    .onEnded { value in
                        guard !isFullScreenSheet else { return }
                        if value.translation.height > 44,
                           abs(value.translation.height) > abs(value.translation.width) * 1.3 {
                            onDismiss?()
                        }
                    }
            )

            if !isFullScreenSheet { Divider().overlay(EditsPalette.hairline) }

            // Full-height scrollable conversation history (zero competing gestures)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(turns) { turn in
                            if turn.role == .user {
                                userBubble(turn)
                                    .id(turn.id)
                            } else {
                                assistantTurnView(turn, placesByID: placesByID)
                                    .id(turn.id)
                            }
                        }

                        if case .thinking(_, let phase) = aiState {
                            thinkingRow(phase: phase)
                                .id("live.searchAI.thinkingRow")
                        }

                        Color.clear
                            .frame(height: 6)
                            .id("live.searchAI.bottomAnchor")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: turns.last?.id) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: aiState.isThinking) { _, isThinking in
                    if isThinking {
                        scrollToBottom(proxy)
                    }
                }
                .onAppear {
                    scrollToBottom(proxy)
                }
            }

            // Pinned quick 1-tap follow-up refinement chips bar directly above the bottom input pill
            if showsRefinementChips {
                Divider()
                    .overlay(EditsPalette.hairline)

                let chips = LiveUnifiedSearchConversation.refinementChips(language: language.language)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { idx, chip in
                            Button {
                                SaveHaptics.tap()
                                onSendFollowUp(chip)
                            } label: {
                                Text(chip)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .background(EditsPalette.canvas, in: Capsule())
                                    .overlay(
                                        Capsule().stroke(EditsPalette.ink.opacity(0.22), lineWidth: 1)
                                    )
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.searchAI.chip.\(idx)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live.searchAI.refinementChips")
            }

            if !isFullScreenSheet, let composerQuery {
                Rectangle()
                    .fill(EditsPalette.hairline)
                    .frame(height: 1)

                LiveUnifiedBottomSearchBar(
                    query: composerQuery,
                    aiState: aiState,
                    focusBinding: composerFocusBinding,
                    isEmbeddedInUnifiedSheet: true,
                    onClear: onComposerClear ?? {},
                    onAskSavvy: onComposerAskSavvy ?? { onSendFollowUp(composerQuery.wrappedValue) },
                    onStopAI: onStopAI,
                    onDismiss: onDismiss
                )
            }
        }

        Group {
            if isFullScreenSheet {
                sheetBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                sheetBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        EditsPalette.canvas.opacity(0.98),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(EditsPalette.hairline, lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(0.10), radius: 18, x: 0, y: 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.sheet")
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("live.searchAI.bottomAnchor", anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo("live.searchAI.bottomAnchor", anchor: .bottom)
            }
        }
    }

    private func userBubble(_ turn: LiveUnifiedSearchChatTurn) -> some View {
        HStack {
            Spacer(minLength: 42)
            Text(turn.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("live.searchAI.turn.user")
    }

    private func assistantTurnView(
        _ turn: LiveUnifiedSearchChatTurn,
        placesByID: [UUID: Place]
    ) -> some View {
        let matchedPlaces = SavvyAIDayRoute.matches(turn, in: placesByID)
        let validGrounding: [(place: LiveAssistantGroundingPlace, url: URL)] = turn.groundingPlaces.compactMap { item in
            guard let url = LiveGroundedAssistantClient.validatedPublicHTTPSURL(item.uri) else { return nil }
            return (item, url)
        }

        return VStack(alignment: .leading, spacing: 9) {
            // Pure Edits monochrome answer card (or daily AI quota upgrade card)
            if turn.isDailyAILimitReached {
                let effectiveLimit = turn.dailyAILimit ?? SAVEProAccessPolicy.freeDailyAILimit
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        Text(copy("Daily free Savvy AI limit (\(effectiveLimit)/day)", "今日免費 Savvy AI 已達上限（每日 \(effectiveLimit) 次）", "今日免费 Savvy AI 已达上限（每日 \(effectiveLimit) 次）", "1日の無料 Savvy AI 上限（\(effectiveLimit)回/日）", "일일 무료 Savvy AI 한도 (\(effectiveLimit)회/일)"))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.ink)
                    }

                    Text(turn.text)
                        .font(.subheadline)
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        SaveHaptics.tap()
                        onUpgradeToPro?(effectiveLimit)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.bold))
                            Text(copy("Upgrade to Savvy Pro", "升級 Savvy Pro", "升级 Savvy Pro", "Savvy Pro にアップグレード", "Savvy Pro로 업그레이드"))
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("live.searchAI.upgradePro")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(EditsPalette.ink, lineWidth: 1.25)
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live.searchAI.dailyLimitBanner")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if turn.isError {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Color.saveError)
                            Text(LiveAssistantMarkdownRenderer.attributedText(from: turn.text))
                                .font(.subheadline)
                                .foregroundStyle(Color.saveError)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(LiveAssistantMarkdownRenderer.attributedText(from: turn.text))
                            .font(.body.weight(.medium))
                            .foregroundStyle(EditsPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if turn.isError, let retryQuery = turn.retryQuery {
                        Button {
                            SaveHaptics.tap()
                            onSendFollowUp(retryQuery)
                        } label: {
                            Text(copy("Retry", "重試", "重试", "再試行", "다시 시도"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 16)
                                .frame(height: 34)
                                .background(EditsPalette.ink, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback(prominent: true)
                        .accessibilityIdentifier("live.searchAI.retry")
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !matchedPlaces.isEmpty {
                if isFullScreenSheet {
                    SavvyAIPhotoFan(places: matchedPlaces, onOpen: onOpenPlace)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(matchedPlaces) { place in
                            Button {
                                SaveHaptics.tap()
                                onOpenPlace(place)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: place.category.iconName)
                                        .font(.caption2.weight(.semibold))
                                    Text(place.name)
                                        .font(.caption.weight(.bold))
                                        .lineLimit(1)
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.bold))
                                        .opacity(0.75)
                                }
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 11)
                                .frame(height: 34)
                                .background(EditsPalette.ink, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .savvyPressFeedback(prominent: true)
                        }
                    }
                }
                if let onReviewRoute, (2...100).contains(matchedPlaces.count) {
                    Button {
                        onReviewRoute(matchedPlaces)
                    } label: {
                        Label(copy("Review day trip", "預覽一日行程", "预览一日行程", "日帰りプランを見る", "당일 코스 보기"),
                              systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                    .accessibilityIdentifier("live.searchAI.reviewRoute")
                }
            }

            // Grounded Driver / Taxi Card when present
            if let taxiCard = turn.taxiCard {
                driverTaxiCard(taxiCard, turnID: turn.id)
            }

            // Verified Google Maps Grounding links
            if !validGrounding.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("From Google Maps", "Google Maps 參考地點", "Google Maps 参考地点", "Google マップ参照スポット", "Google 지도 참고 장소"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(validGrounding.prefix(3), id: \.place.id) { row in
                        HStack(spacing: 6) {
                            Link(destination: row.url) {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .frame(width: 26, height: 26)
                                        .background(EditsPalette.card, in: Circle())
                                    Text(verbatim: row.place.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(EditsPalette.muted)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            Button {
                                SaveHaptics.tap()
                                onCaptureURL(row.place.uri)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .frame(width: 28, height: 28)
                                    .background(EditsPalette.ink, in: Circle())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .savvyPressFeedback(prominent: true)
                            .accessibilityLabel(copy("Save \(row.place.title)", "收藏 \(row.place.title)", "收藏 \(row.place.title)", "\(row.place.title)を保存", "\(row.place.title) 저장"))
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 2)
                        .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(EditsPalette.hairline, lineWidth: 0.75)
                        )
                    }
                }
            }

            // Validated link handoff CTA
            if let detectedURL = turn.detectedURL, !detectedURL.isEmpty {
                Button {
                    SaveHaptics.tap()
                    onCaptureURL(detectedURL)
                } label: {
                    Label(copy("Extract places from link", "解析此連結中的地點線索", "解析此链接中的地点线索", "リンクから場所の手がかりを抽出", "링크에서 장소 단서 추출"), systemImage: "link.badge.plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.turn.assistant")
    }

    private func driverTaxiCard(_ card: LiveGroundedTaxiCard, turnID: UUID) -> some View {
        let isCopied = copiedTaxiTurnID == turnID
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "car.fill")
                    .font(.caption2.weight(.bold))
                Text(copy("TAXI / DRIVER CARD", "司機地址卡", "司机地址卡", "タクシー・運転手カード", "택시 / 기사님 카드"))
                    .font(.caption2.weight(.bold))
                    .tracking(0.5)
                Spacer()
            }
            .foregroundStyle(EditsPalette.muted)

            Text(card.localName)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(card.localAddress)
                .font(.caption.weight(.medium))
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    SaveHaptics.select()
                    UIPasteboard.general.string = card.localAddress
                    copiedTaxiTurnID = turnID
                } label: {
                    Label(
                        isCopied ? copy("Copied", "已複製地址", "已复制地址", "コピー済み", "복사됨") : copy("Copy address", "複製地址", "复制地址", "住所をコピー", "주소 복사"),
                        systemImage: isCopied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.white)
                    .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.searchAI.taxiCard.copy")

                Button {
                    SaveHaptics.tap()
                    onOpenPlace(card.place)
                } label: {
                    Text(copy("Open", "查看", "查看", "開く", "열기"))
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .foregroundStyle(EditsPalette.ink)
                        .background(EditsPalette.card, in: Capsule())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("live.searchAI.taxiCard.open")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(EditsPalette.ink, lineWidth: 1.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.taxiCard")
    }

    private func thinkingRow(phase: Int) -> some View {
        let bubbleText = phase % 2 == 0
            ? copy("Planning around your saves…", "正在整理收藏與路線…", "正在整理收藏与路线…", "保存した場所をもとに計画中…", "저장한 장소로 일정 짜는 중…")
            : copy("Checking neighborhoods & hours…", "比對區域動線與營業時間…", "比对区域动线与营业时间…", "エリアと営業時間を確認中…", "지역 동선과 영업시간 확인 중…")
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                Text(bubbleText)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: phase)
                UnifiedChatThinkingDots()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(EditsPalette.ink, lineWidth: 1.25)
            )
            Spacer(minLength: 4)
            Button {
                SaveHaptics.tap()
                onStopAI()
            } label: {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
                    .frame(width: 30, height: 30)
                    .background(Color.saveError, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityLabel(copy("Stop Savvy AI", "停止 Savvy AI", "停止 Savvy AI", "Savvy AI を停止", "Savvy AI 중지"))
            .accessibilityIdentifier("live.searchAI.thinkingStop")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.thinking")
    }
}

@MainActor
private struct UnifiedChatThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeDot = 0

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<3, id: \.self) { index in
                let isElevated = !reduceMotion && activeDot == index
                Circle()
                    .fill(EditsPalette.ink)
                    .frame(width: 4.5, height: 4.5)
                    .opacity(reduceMotion ? 0.65 : (isElevated ? 1.0 : 0.30))
                    .scaleEffect(isElevated ? 1.2 : 0.92)
                    .offset(y: isElevated ? -2.0 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.68),
                        value: activeDot
                    )
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled else { break }
                activeDot = (activeDot + 1) % 3
            }
        }
        .accessibilityHidden(true)
    }
}

/// Native full-screen `.sheet` container for Unified Search + Savvy AI Trip Planner (Build 248).
/// Owns its own `@FocusState` so the bottom composer rides cleanly with the iOS keyboard with ZERO
/// presentation jump or flash, while keeping the underlying bottom dock completely untouched.
@MainActor
struct LiveUnifiedFullScreenAISheetContainer: View {
    @Binding var query: String
    let turns: [LiveUnifiedSearchChatTurn]
    let places: [Place]
    let aiState: LiveUnifiedSearchAIState
    let activeCity: LiveCityFilter
    let prefersTripPrompts: Bool
    @Binding var isChatExpanded: Bool
    let onSendFollowUp: (String) -> Void
    let onStopAI: () -> Void
    let onNewChat: () -> Void
    let onClearQuery: () -> Void
    let onUpgradeToPro: (Int) -> Void
    let onOpenPlace: (Place) -> Void
    let onOpenCityPlanner: (LiveCityFilter) -> Void
    let onCaptureURL: (String) -> Void
    let onDismiss: () -> Void
    var savedThreads: [SavvyAIChatThreadRecord] = []
    var activeThreadID: UUID? = nil
    var isShowingHistory: Binding<Bool> = .constant(false)
    var onSelectHistoryThread: ((SavvyAIChatThreadRecord) -> Void)? = nil
    var onDeleteHistoryThread: ((SavvyAIChatThreadRecord) -> Void)? = nil
    var onPickOpenNearby: (() -> Void)? = nil
    var onPlanMicroRoute: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tripStore: TripPackStore?
    var canSave: ([UUID]) -> Bool = { _ in false }

    @Environment(\.appLanguageSettings) private var language
    @Namespace private var avatarSpace
    @State private var mode: SavvyAIMode?
    @State private var showTools = false
    @State private var route: SavvyAIDayRoute?
    @State private var showTrips = false
    @State private var isWelcomeRailPresented = true
    @State private var closeRetractTask: Task<Void, Never>?
    @FocusState private var composerFocused: Bool

    private var selectedMode: SavvyAIMode { mode ?? (prefersTripPrompts ? .planner : .explore) }
    private var welcome: Bool { !showsConversation && !showTools && query.isEmpty && turns.isEmpty }

    private func send(_ text: String) {
        isWelcomeRailPresented = false
        composerFocused = false
        onSendFollowUp(text)
    }

    private func dismissWithEarRetract() {
        let wasFocused = composerFocused
        composerFocused = false
        guard welcome, !reduceMotion, !wasFocused, isWelcomeRailPresented else {
            onDismiss()
            return
        }
        isWelcomeRailPresented = false
        closeRetractTask?.cancel()
        closeRetractTask = Task { @MainActor in
            try? await Task.sleep(for: SavvyAIWelcome.closeRetractDuration)
            guard !Task.isCancelled else { return }
            closeRetractTask = nil
            onDismiss()
        }
    }

    private func newChat() {
        composerFocused = false
        showTools = false
        isWelcomeRailPresented = true
        onNewChat()
    }

    private var sheetTransitionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86)
    }

    private var showsConversation: Bool {
        isChatExpanded || aiState.isThinking
    }

    var body: some View {
        ZStack {
            if isShowingHistory.wrappedValue {
                LiveUnifiedChatHistoryView(
                    threads: savedThreads,
                    activeThreadID: activeThreadID,
                    onBack: {
                        withAnimation(sheetTransitionAnimation) {
                            isShowingHistory.wrappedValue = false
                        }
                    },
                    onNewChat: {
                        withAnimation(sheetTransitionAnimation) {
                            isShowingHistory.wrappedValue = false
                        }
                        newChat()
                    },
                    onSelectThread: { thread in
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        withAnimation(sheetTransitionAnimation) {
                            isShowingHistory.wrappedValue = false
                        }
                        onSelectHistoryThread?(thread)
                    },
                    onDeleteThread: { thread in
                        onDeleteHistoryThread?(thread)
                    },
                    onDismiss: onDismiss
                )
                .transition(.opacity)
            } else if showsConversation {
                LiveUnifiedSearchAIConversationSheet(
                    turns: turns,
                    places: places,
                    aiState: aiState,
                    activeCity: activeCity,
                    isKeyboardFocused: composerFocused,
                    onSendFollowUp: { followUp in
                        composerFocused = false
                        onSendFollowUp(followUp)
                    },
                    onStopAI: onStopAI,
                    onNewChat: {
                        newChat()
                    },
                    onSwitchToSearch: {
                        showTools = true
                        withAnimation(sheetTransitionAnimation) {
                            isChatExpanded = false
                        }
                        Task {
                            try? await Task.sleep(for: .milliseconds(120))
                            composerFocused = true
                        }
                    },
                    onDismissKeyboard: {
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    },
                    onUpgradeToPro: onUpgradeToPro,
                    onOpenPlace: onOpenPlace,
                    onCaptureURL: onCaptureURL,
                    onDismiss: onDismiss,
                    composerQuery: $query,
                    composerFocusBinding: $composerFocused,
                    onComposerClear: onClearQuery,
                    onComposerAskSavvy: {
                        composerFocused = false
                        onSendFollowUp(query)
                    },
                    isFullScreenSheet: true,
                    savedHistoryCount: savedThreads.count,
                    onOpenHistory: {
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        withAnimation(sheetTransitionAnimation) {
                            isShowingHistory.wrappedValue = true
                        }
                    },
                    avatarSpace: reduceMotion ? nil : avatarSpace,
                    onReviewRoute: tripStore == nil ? nil : { matches in
                        composerFocused = false
                        route = SavvyAIDayRoute(places: matches)
                    }
                )
                .transition(.opacity)
            } else if welcome {
                SavvyAIWelcome(
                    mode: Binding(get: { selectedMode }, set: { mode = $0 }),
                    prompt: selectedMode.prompt(language.language, hasPlaces: !places.isEmpty),
                    namespace: avatarSpace,
                    onAsk: { send(selectedMode.prompt(language.language, hasPlaces: !places.isEmpty)) },
                    onClose: dismissWithEarRetract,
                    onHistory: savedThreads.isEmpty ? nil : {
                        isWelcomeRailPresented = false
                        composerFocused = false
                        isShowingHistory.wrappedValue = true
                    },
                    isComposerFocused: composerFocused,
                    isRailPresented: isWelcomeRailPresented
                )
                .transition(.opacity)
            } else {
                LiveUnifiedSearchAIUpwardSheet(
                    query: query,
                    places: places,
                    aiState: .idle,
                    prefersTripPrompts: prefersTripPrompts,
                    resumableChatTurnCount: turns.count,
                    onResumeChat: {
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        withAnimation(sheetTransitionAnimation) {
                            isChatExpanded = true
                        }
                    },
                    onSelectPrompt: { prompt in
                        composerFocused = false
                        onSendFollowUp(prompt)
                    },
                    onAskSavvy: { prompt in
                        composerFocused = false
                        onSendFollowUp(prompt)
                    },
                    onStopAI: onStopAI,
                    onResetToSearch: onNewChat,
                    onOpenPlace: onOpenPlace,
                    onOpenCityPlanner: onOpenCityPlanner,
                    onCaptureURL: onCaptureURL,
                    onDismiss: onDismiss,
                    composerQuery: $query,
                    composerFocusBinding: $composerFocused,
                    onComposerClear: onClearQuery,
                    onComposerAskSavvy: {
                        composerFocused = false
                        onSendFollowUp(query)
                    },
                    isFullScreenSheet: true,
                    savedThreads: savedThreads,
                    onOpenHistory: {
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        withAnimation(sheetTransitionAnimation) {
                            isShowingHistory.wrappedValue = true
                        }
                    },
                    onSelectHistoryThread: { thread in
                        composerFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        onSelectHistoryThread?(thread)
                    },
                    onPickOpenNearby: onPickOpenNearby.map { handler in
                        {
                            composerFocused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            handler()
                        }
                    },
                    onPlanMicroRoute: onPlanMicroRoute.map { handler in
                        {
                            composerFocused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            handler()
                        }
                    },
                    avatarSpace: reduceMotion ? nil : avatarSpace
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isShowingHistory.wrappedValue {
                LiveUnifiedBottomSearchBar(
                    query: $query,
                    aiState: aiState,
                    focusBinding: $composerFocused,
                    isEmbeddedInUnifiedSheet: true,
                    onClear: onClearQuery,
                    onAskSavvy: { send(query) },
                    onStopAI: onStopAI,
                    onDismiss: onDismiss,
                    onTools: showsConversation || !turns.isEmpty ? nil : {
                        isWelcomeRailPresented = false
                        composerFocused = false
                        showTools.toggle()
                    },
                    onTrips: tripStore == nil ? nil : {
                        isWelcomeRailPresented = false
                        composerFocused = false
                        showTrips = true
                    },
                    suggestedPrompt: welcome ? selectedMode.prompt(language.language, hasPlaces: !places.isEmpty) : nil
                )
                .background(.white, in: .rect(cornerRadius: 26))
                .shadow(color: .black.opacity(0.09), radius: 12, y: 4)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .background(SavvyAISky(mode: selectedMode, compact: !welcome))
        .animation(sheetTransitionAnimation, value: welcome)
        .animation(sheetTransitionAnimation, value: showsConversation)
        .onChange(of: welcome) { _, isWelcome in
            isWelcomeRailPresented = isWelcome
        }
        .onChange(of: isShowingHistory.wrappedValue) { _, showing in
            if !showing && welcome {
                isWelcomeRailPresented = true
            }
        }
        .onChange(of: showTrips) { _, showing in
            if !showing && welcome {
                isWelcomeRailPresented = true
            }
        }
        .onDisappear {
            closeRetractTask?.cancel()
            closeRetractTask = nil
        }
        .sheet(item: $route) { selection in
            if let tripStore {
                SavvyAITripReview(route: selection, mode: selectedMode, store: tripStore, canSave: canSave)
                    .environment(\.appLanguageSettings, language)
            }
        }
        .sheet(isPresented: $showTrips) {
            if let tripStore {
                SavvyAITrips(store: tripStore)
                    .environment(\.appLanguageSettings, language)
            }
        }
    }
}

nonisolated private struct LiveHorizontalPageClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: 0, y: -320, width: rect.width, height: rect.height + 640))
    }
}

#endif
