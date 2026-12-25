import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Primary navigation: Home | Map | + | Friends | Passport.
/// Capture opens a cover without changing the selected destination.
/// Saves, Trips and Plan remain child routes; their state stays owned here.
enum SaveRootTab: Hashable, CaseIterable, Identifiable {
    case home
    case map
    case capture
    case friends
    case profile

    var id: Self { self }

    /// `capture` is a control, not a destination. Anything that switches on the
    /// *displayed* surface should use this instead of `allCases`.
    static var destinations: [SaveRootTab] {
        allCases.filter { !$0.isCaptureControl }
    }

    var isCaptureControl: Bool { self == .capture }

    var atlasTitle: String {
        switch self {
        case .home: "Home"
        case .map: "Map"
        case .capture: "Save"
        case .friends: "Friends"
        case .profile: "Passport"
        }
    }

    /// Tab bar glyphs. This is the only icon set — the parallel `systemImage`
    /// property was dead code (nothing read it) and was deleted rather than
    /// left to drift.
    ///
    /// Quiet line icons (2026-10-14 tab-bar bible): Home house, Map folded
    /// map, coral + capture, Friends people, Passport booklet. Coral is the
    /// selected-tab color, not a filled-glyph swap.
    var atlasIcon: String {
        switch self {
        case .home: "house"
        case .map: "map"
        case .capture: "plus"
        case .friends: "person.2"
        case .profile: "book.closed"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .home:
            return language.localized(
                english: "Home",
                traditionalChinese: "首頁",
                simplifiedChinese: "首页",
                japanese: "ホーム",
                korean: "홈"
            )
        case .map:
            return language.localized(
                english: "Map",
                traditionalChinese: "地圖",
                simplifiedChinese: "地图",
                japanese: "マップ",
                korean: "지도"
            )
        case .capture:
            return language.localized(
                english: "Save",
                traditionalChinese: "收藏",
                simplifiedChinese: "收藏",
                japanese: "保存",
                korean: "저장"
            )
        case .friends:
            return language.localized(
                english: "Friends",
                traditionalChinese: "朋友",
                simplifiedChinese: "朋友",
                japanese: "友達",
                korean: "친구"
            )
        case .profile:
            return language.localized(
                english: "Passport",
                traditionalChinese: "護照",
                simplifiedChinese: "护照",
                japanese: "パスポート",
                korean: "패스포트"
            )
        }
    }
}

enum SaveRootRoute: Hashable {
    case plan
    case captureResults([UUID])
    case trip(UUID)
    /// The old Saves tab, now a child screen.
    ///
    /// W2 removed the Saves *slot* from the root bar but did not merge its
    /// content into Home — that is still open work. Leaving Home's "Review
    /// clues" control pointing at nothing would have been a silent regression,
    /// so the same `SaveLibraryView` is pushed instead. When Home genuinely
    /// absorbs the pocket, this route and `SaveLibraryView` go away together.
    case saves
    /// The old Trips tab, now a child screen for the same reason.
    ///
    /// Trips is low-frequency and lost its permanent slot, but the surface
    /// still exists and is still reachable — from Home's "plan from stamps"
    /// priority and from a place. Demoting a tab must not delete a feature.
    case trips
}

private enum SaveFullScreenRoute: Identifiable {
    case capture(initialMode: SaveCaptureInitialMode = .standard)
    case placeDetail(MapDetailDrawerItem)

    var id: String {
        switch self {
        case .capture:
            return "capture"
        case .placeDetail(let item):
            switch item {
            case .savedPlace(let place):
                return "saved-\(place.id.uuidString)"
            case .reviewCandidate(let candidate):
                return "review-\(candidate.id.uuidString)"
            case .unsavedCandidate(let candidate):
                return "map-\(candidate.id)"
            case .socialPlace(let place):
                return "social-\(place.id.uuidString)"
            }
        }
    }
}

private enum PendingChromePresentation {
    case rootSheet
    case passport
    case savedPlaceLimitPaywall
    case cover(SaveFullScreenRoute)
    case mapDrawer(DrawerLaunchRequest)
    case plan

    var exclusiveChrome: SaveChromeExclusive {
        switch self {
        case .rootSheet:
            return .rootSheet
        case .passport:
            return .passport
        case .savedPlaceLimitPaywall:
            return .savedPlaceLimitPaywall
        case .cover:
            return .cover
        case .mapDrawer, .plan:
            return .none
        }
    }
}

#if DEBUG
private struct DebugQARefreshToken: Equatable {
    let rootTab: String
    let fullScreenKind: String?
    let isRootSheetPresented: Bool
    let isMapPanelExpanded: Bool
    let rootPathDepth: Int
    let savedPlaceCount: Int
    let reviewCandidateCount: Int
    let mapCandidateCount: Int
    let hasIncomingReceipt: Bool
}
#endif

enum ContentStorageScope: Equatable {
    case production
    case reviewerDemo
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
    case livePlanningReviewFixture
#endif

    @MainActor
    func makeMapViewModel() -> MapViewModel {
        switch self {
        case .production:
            return MapViewModel()
        case .reviewerDemo:
            return ReviewDemoStorage.makeMapViewModel()
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        case .livePlanningReviewFixture:
            return LivePlanningReviewFixture.shared.mapViewModel
#endif
        }
    }

    @MainActor
    func makeTripPackStore() -> TripPackStore {
        switch self {
        case .production:
            return TripPackStore(
                userID: PrivyAuthService.shared.currentUserId ?? "unavailable",
                persistence: SupabaseService.shared
            )
        case .reviewerDemo:
            return .reviewerDemo()
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        case .livePlanningReviewFixture:
            return .reviewerDemo()
#endif
        }
    }
}

struct ContentView: View {
    @StateObject private var mapVM: MapViewModel
    @StateObject private var tripStore: TripPackStore
    @StateObject private var drawerVM = AIDrawerViewModel()
    @Binding private var incomingPlaceReceipt: SharedPlaceReceiptDestination?
    @Binding private var requiresShareConfirmation: Bool
    @Binding private var requiresListConfirmation: Bool
    @Binding private var pendingClipListSave: SaveCollaborativeList?
    @Binding private var pendingOnboardingClue: String
    private let storageScope: ContentStorageScope
#if SAVVY_MAIN_APP
    private let rootOwner: String?
    private let rootAuthGeneration: Int
#endif
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRootSheetPresented: Bool
    @State private var isPassportPresented = false
    @State private var passportCollectionMode: SavePassportCollectionMode = .collection
    @State private var drawerDetent: PresentationDetent
    @State private var mapDetailDrawerItem: MapDetailDrawerItem?
    @State private var pendingReceiptMapDetail: MapDetailDrawerItem?
    @State private var pendingCaptureTripID: UUID?
    @State private var activeTripID: UUID?
    @State private var drawerLaunchRequest: DrawerLaunchRequest
    @State private var selectedRootTab: SaveRootTab
    @State private var requestsSocialConnections = false
    @State private var rootPath: [SaveRootRoute]
#if SAVVY_MAIN_APP
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var liveExactSearchReturnRequest: DrawerLaunchRequest?
    @State private var liveCaptureSession: LiveCaptureSession?
#endif
    @State private var fullScreenRoute: SaveFullScreenRoute?
    @State private var savedDockReview = false
    @State private var fullScreenCandidateActionID: UUID?
    @State private var fullScreenMapCandidateActionID: String?
    @State private var fullScreenActionError: String?
    @State private var fullScreenSourceAlreadyReviewed = false
    @State private var fullScreenAlreadySavedPlace: Place?
    @State private var fullScreenAlreadySavedName: String?
    @State private var isMapPanelExpanded = false
    @State private var suppressPendingOnboardingCaptureResume = false
    @State private var exactSearchRequestID: UUID?
    @State private var isExactSearchSessionActive = false
    /// Survives a search-panel reopen that would otherwise drop
    /// `exactSearchResolution` before the saved-stamp tap.
    @State private var exactSearchClueID: UUID?
    @State private var exactSearchPresentationID = UUID()
    @State private var pendingOriginPlanCandidateID: UUID?
    /// True while chrome is swapping one exclusive presentation for another.
    /// Dismiss handlers must not resume capture or re-present a sheet mid-swap.
    @State private var suppressChromeDismissSideEffects = false
    @State private var pendingChromePresentation: PendingChromePresentation? = nil
    @State private var handoffToastText: String?
    @State private var listHandoffAttempt = ClipListHandoffAttempt()
    @State private var showSavedPlaceLimitPaywall = false
#if DEBUG
    @State private var showAIQuotaNotice = false
    @State private var didApplyUnplacedCandidateFixture = false
#endif
    @State private var presentsClipListConfirmation = false
    @State private var assistantCaptureLink: String? = nil
    @State private var savedAddDrafts = SaveCaptureDraftState()

    init(
        incomingPlaceReceipt: Binding<SharedPlaceReceiptDestination?> = .constant(nil),
        requiresShareConfirmation: Binding<Bool> = .constant(false),
        requiresListConfirmation: Binding<Bool> = .constant(false),
        pendingClipListSave: Binding<SaveCollaborativeList?> = .constant(nil),
        pendingOnboardingClue: Binding<String> = .constant(""),
        storageScope: ContentStorageScope = .production
    ) {
        _mapVM = StateObject(wrappedValue: storageScope.makeMapViewModel())
        _tripStore = StateObject(wrappedValue: storageScope.makeTripPackStore())
        _incomingPlaceReceipt = incomingPlaceReceipt
        _requiresShareConfirmation = requiresShareConfirmation
        _requiresListConfirmation = requiresListConfirmation
        _pendingClipListSave = pendingClipListSave
        _pendingOnboardingClue = pendingOnboardingClue
        self.storageScope = storageScope
#if SAVVY_MAIN_APP
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if storageScope == .livePlanningReviewFixture {
            rootOwner = LivePlanningReviewFixture.shared.ownerSubject
            rootAuthGeneration = LivePlanningReviewFixture.shared.sessionGeneration
        } else {
            rootOwner = PrivyAuthService.shared.currentUserId
            rootAuthGeneration = PrivyAuthService.shared.sessionGeneration
        }
#else
        rootOwner = PrivyAuthService.shared.currentUserId
        rootAuthGeneration = PrivyAuthService.shared.sessionGeneration
#endif
#endif
        let hasInitialReceipt = incomingPlaceReceipt.wrappedValue != nil
        _isRootSheetPresented = State(initialValue: hasInitialReceipt)
        _drawerDetent = State(initialValue: .large)
        _drawerLaunchRequest = State(initialValue: DrawerLaunchRequest(target: .review))
        _selectedRootTab = State(initialValue: .home)
        _rootPath = State(initialValue: [])
        let onboardingClue = pendingOnboardingClue.wrappedValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        _fullScreenRoute = State(initialValue: onboardingClue.isEmpty || hasInitialReceipt ? nil : .capture())
        _fullScreenCandidateActionID = State(initialValue: nil)
        _fullScreenMapCandidateActionID = State(initialValue: nil)
        _fullScreenActionError = State(initialValue: nil)
    }

    private var handoffOverlays: some View {
        Group {
            if requiresListConfirmation, let pendingList = pendingClipListSave, handoffToastText == nil {
                Button(languageSettings.localized(
                    english: "Review \(pendingList.items.count) pending places",
                    traditionalChinese: "確認 \(pendingList.items.count) 個待收藏地點",
                    simplifiedChinese: "确认 \(pendingList.items.count) 个待收藏地点",
                    japanese: "保存待ちの場所 \(pendingList.items.count) 件を確認",
                    korean: "저장 대기 장소 \(pendingList.items.count)곳 확인"
                )) { presentsClipListConfirmation = true }
                .buttonStyle(.borderedProminent)
                .padding(.bottom, 88)
                .accessibilityIdentifier("app.handoff.reviewList")
                .zIndex(2)
            }
            if let handoffToastText {
                VStack(spacing: 4) {
                    Text(handoffToastText)
                    if listHandoffAttempt.canRetry, requiresListConfirmation, pendingClipListSave != nil {
                        Button(languageSettings.localized(
                            english: "Retry",
                            traditionalChinese: "重試",
                            simplifiedChinese: "重试",
                            japanese: "再試行",
                            korean: "다시 시도"
                        )) {
                            presentsClipListConfirmation = true
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("app.handoff.retry")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(hex: "111111"))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 320)
                .background(Color.white, in: Capsule())
                .overlay {
                    Capsule().stroke(Color(hex: "E5E5EA"), lineWidth: 0.75)
                }
                .padding(.bottom, 88)
                .accessibilityIdentifier("app.handoff.saved")
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(2)
            }
        }
    }

    @ViewBuilder
    private var currentMapScaffold: some View {
        if usesLivePlanningPreview, let owner = rootOwner {
            let capturedOwner = owner
            let capturedGeneration = rootAuthGeneration
            let capturedMapVM = mapVM
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
            let isFixture = usesLiveReviewFixture
#endif
            ZStack(alignment: .bottom) {
                LivePlanningMapRoot(
                    mapVM: mapVM, ownerSubject: owner, sessionGeneration: rootAuthGeneration,
                    onOpenAccount: {
                        openPassport()
                    },
                    onSignOut: usesLiveReviewFixture ? nil : {
                        Task { await PrivyAuthService.shared.signOut() }
                    },
                    onCapture: {
                        openDrawer(.addLink, tripID: nil)
                    },
                    onSavedAdd: {
                        openDrawer(.addLink, tripID: nil, captureMode: .savedAdd)
                    },
                    savedAddDock: savedDockRoute.map { AnyView(fullScreenContent(for: $0)) },
                    onDismissSavedAdd: {
                        guard savedDockRoute != nil else { return }
                        suppressPendingOnboardingCaptureResume = true
                        liveCaptureSession = nil
                        fullScreenRoute = nil
                    },
                    onCaptureLink: { link in
                        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            assistantCaptureLink = trimmed
                        }
                        openDrawer(.addLink, tripID: nil)
                    },
                    onCapturePhoto: {
                        assistantCaptureLink = nil
                        openDrawer(.addLink, tripID: nil, captureMode: .photoPicker)
                    },
                    onCaptureEmptyPaste: {
                        assistantCaptureLink = nil
                        openDrawer(.addLink, tripID: nil, captureMode: .emptyClipboardFeedback)
                    },
                    tripStore: tripStore,
                    dependencies: livePlanningDependencies
                )
                handoffOverlays
            }
            .environment(\.liveReviewBulkActions, LiveReviewBulkActions(
                saveCandidate: { candidate in
                    try await capturedMapVM.saveReviewCandidateAsPlace(candidate)
                },
                rejectCandidate: { candidate in
                    try await capturedMapVM.rejectReviewCandidate(candidate)
                },
                sessionIsCurrent: {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
                    if isFixture { return LivePlanningReviewFixture.shared.isCurrent }
#endif
                    let auth = PrivyAuthService.shared
                    guard case .authenticated = auth.authState else { return false }
                    return auth.currentUserId == capturedOwner && auth.sessionGeneration == capturedGeneration
                }
            ))
            .onChange(of: rootOwner) { _, _ in
                liveCaptureSession = nil
                assistantCaptureLink = nil
                savedAddDrafts.clearAll()
            }
            .onChange(of: rootAuthGeneration) { _, _ in
                liveCaptureSession = nil
                assistantCaptureLink = nil
                savedAddDrafts.clearAll()
            }
            .onChange(of: savedDockRoute != nil) { wasOpen, isOpen in
                guard wasOpen && !isOpen else { return }
                savedDockReview = false
                // Inline content has no UIKit presentation dismissal callback.
                handleFullScreenDismiss()
            }
            .onChange(of: fullScreenRoute?.id) { _, routeID in
                if routeID != nil {
#if SAVVY_MAIN_APP
                    if liveExactSearchReturnRequest != nil,
                       case .placeDetail(.unsavedCandidate) = fullScreenRoute {
                        return
                    }
#endif
                    invalidateExactSearchRequest()
                }
            }
#if DEBUG
            .onAppear { syncDebugQAState() }
            .onChange(of: debugQARefreshToken) { _, _ in syncDebugQAState() }
#endif
            .environment(\.appLanguageSettings, languageSettings)
#if DEBUG
            .alert(
                languageSettings.localized(
                    english: "Couldn’t finish that action",
                    traditionalChinese: "無法完成這個動作",
                    simplifiedChinese: "无法完成这个操作",
                    japanese: "操作を完了できませんでした",
                    korean: "작업을 완료하지 못했어요"
                ),
                isPresented: $showAIQuotaNotice
            ) {
                Button(languageSettings.text(.ok)) { showAIQuotaNotice = false }
            } message: {
                Text(ShareAnalysisError.usageLimit.errorDescription ?? "")
            }
            .task {
                if DebugLegacyMigrator.isRequested {
                    await DebugLegacyMigrator.run()
                }
                await applyFreeCapE4UITestFixturesWhenSignedIn()
            }
#endif
        } else {
            AuthLoadingView()
        }
    }

    private var usesLiveReviewFixture: Bool {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        storageScope == .livePlanningReviewFixture
#else
        false
#endif
    }

    private var usesLivePlanningPreview: Bool {
        (storageScope == .production || storageScope == .reviewerDemo || usesLiveReviewFixture) && rootOwner != nil
    }

    private var livePlanningDependencies: LivePlanningDependencies? {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if usesLiveReviewFixture { return LivePlanningReviewFixture.shared.dependencies }
#endif
        return nil
    }

    private var isLivePreviewSessionCurrent: Bool {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if usesLiveReviewFixture { return LivePlanningReviewFixture.shared.isCurrent }
#endif
        let auth = PrivyAuthService.shared
        guard case .authenticated = auth.authState else { return false }
        return usesLivePlanningPreview && auth.currentUserId == rootOwner
            && auth.sessionGeneration == rootAuthGeneration
    }

    private func showCaptureResults(_ ids: [UUID]) {
#if SAVVY_MAIN_APP
        if isLivePreviewSessionCurrent {
            liveCaptureSession = LiveCaptureSession(candidateIDs: ids)
            rootPath.removeAll()
            if let candidate = currentLiveCaptureCandidates.first {
                openReviewCandidate(candidate, tripID: pendingCaptureTripID)
            } else {
                liveCaptureSession = nil
                fullScreenRoute = nil
            }
            return
        }
#endif
        rootPath = [.captureResults(ids)]
    }

    var body: some View {
        // Split from the alert/sheet chain: one flat modifier expression here
        // pushes the type checker past its time budget.
        currentMapScaffold
        .alert(
            languageSettings.localized(
                english: "Saved on this phone only",
                traditionalChinese: "只存在這支手機上",
                simplifiedChinese: "仅保存在此手机上",
                japanese: "この iPhone のみに保存されました",
                korean: "이 기기에만 저장됨"
            ),
            isPresented: Binding(
                get: { mapVM.syncFailedPlaceName != nil },
                set: { if !$0 { mapVM.syncFailedPlaceName = nil } }
            )
        ) {
            Button(languageSettings.text(.ok)) { mapVM.syncFailedPlaceName = nil }
        } message: {
            Text(languageSettings.localized(
                english: "\"\(mapVM.syncFailedPlaceName ?? "")\" couldn't sync to your account — check your connection. It stays saved locally.",
                traditionalChinese: "「\(mapVM.syncFailedPlaceName ?? "")」沒能同步到你的帳號——請檢查網路。它仍保存在本機。",
                simplifiedChinese: "“\(mapVM.syncFailedPlaceName ?? "")”未能同步到你的账号——请检查网络。它仍保存在本地。",
                japanese: "「\(mapVM.syncFailedPlaceName ?? "")」をアカウントに同期できませんでした。通信状況をご確認ください。端末内には保存されています。",
                korean: "‘\(mapVM.syncFailedPlaceName ?? "")’을(를) 계정에 동기화하지 못했어요. 네트워크 연결을 확인해 주세요. 기기에는 그대로 저장되어 있습니다."
            ))
        }
        .sheet(isPresented: $isRootSheetPresented, onDismiss: handleRootSheetDismiss) {
            rootSheetContent
        }
        .sheet(item: capturePresentation, onDismiss: handleFullScreenDismiss) { route in
            fullScreenContent(for: route)
        }
        .fullScreenCover(item: detailPresentation, onDismiss: handleFullScreenDismiss) { route in
            fullScreenContent(for: route)
        }
        .sheet(isPresented: $isPassportPresented, onDismiss: handleExclusiveChromeDismiss) {
            if usesLiveReviewFixture {
                Text("Account actions are unavailable in this isolated UI fixture.")
                    .padding().accessibilityIdentifier("live.fixture.accountUnavailable")
            } else {
                ProfileView(savedPlaces: mapVM.places,
                            onUpdatePlaceVisibility: { place, visibility in
                                try await mapVM.updatePlaceVisibility(place, visibility: visibility)
                            },
                            currentUserID: rootOwner,
                            opensAccountSettings: true, compactAccountOnly: true,
                            requestsConnections: .constant(false))
                    .environment(\.appLanguageSettings, languageSettings)
            }
        }
        .sheet(isPresented: $showSavedPlaceLimitPaywall, onDismiss: {
#if SAVVY_MAIN_APP
            guard !usesLiveReviewFixture else { return }
#endif
            mapVM.acknowledgeSavedPlaceLimitPaywall()
            handleExclusiveChromeDismiss()
        }) {
            SavvyPaywallView(trigger: .savedPlaceLimit(currentCount: mapVM.places.count))
                .environment(\.appLanguageSettings, languageSettings)
        }
        .onChange(of: drawerVM.mapAction) { _, action in
            if let action { mapVM.apply(action) }
        }
        .sheet(isPresented: $presentsClipListConfirmation, onDismiss: notifyPresentationChromeDidClearIfIdle) {
            clipListConfirmation
        }
        .onAppear {
            if incomingPlaceReceipt != nil { presentExclusiveRootSheet() }
            if requiresListConfirmation, pendingClipListSave != nil {
                presentsClipListConfirmation = true
            }
        }
        .onChange(of: pendingClipListSave?.id) { _, listID in
            guard listID != nil, requiresListConfirmation else { return }
            presentsClipListConfirmation = true
        }
        .onChange(of: incomingPlaceReceipt?.id) { _, receiptID in
            guard receiptID != nil else { return }
            invalidateExactSearchRequest()
            fullScreenRoute = nil
            pendingReceiptMapDetail = nil
            mapDetailDrawerItem = nil
            mapVM.clearSelectedMapObject()
            drawerVM.returnToCommands()
            withAnimation(reduceMotion ? nil : SaveTheme.Motion.standardSpring) {
                drawerDetent = .large
            }
            presentExclusiveRootSheet()
        }
        .onChange(of: mapVM.selectedPlace) { _, place in
            guard let place else { return }
            // A save/import only aims the camera; opening the detail again
            // would stack a drawer on top of a flow the user just finished.
            guard !mapVM.consumeCameraOnlySelection() else { return }
            guard selectedRootTab != .map else { return }
            openMapDetail(.savedPlace(place))
        }
        .onChange(of: mapVM.selectedReviewCandidate) { _, candidate in
            guard let candidate else { return }
            guard !mapVM.consumeReviewFocusOnlySelection() else { return }
            openMapDetail(.reviewCandidate(candidate))
        }
        .onChange(of: mapVM.selectedMapCandidate) { _, candidate in
            guard let candidate else { return }
            openMapDetail(.unsavedCandidate(candidate))
        }
        .onChange(of: mapVM.selectedSocialPlace) { _, place in
            guard let place else { return }
            openMapDetail(.socialPlace(place))
        }
        .onChange(of: mapVM.places) { _, places in
            drawerVM.places = places
            refreshSelectedMapDetailPlace(from: places)
            syncNearbyWakeupPlacesIfNeeded(places)
            consumePendingNearbyWakeupPlaceIfReady()
        }
        .onChange(of: mapVM.mapCandidates) { _, candidates in
            drawerVM.mapCandidates = candidates
        }
        .onReceive(NotificationCenter.default.publisher(for: SaveCollaborativeListNotification.didJoin)) { _ in
            mapVM.reloadCollaborativeLists()
        }
        .onReceive(NotificationCenter.default.publisher(for: SaveReviewJobNotification.didReceiveCandidates)) { _ in
            Task { await mapVM.handleSceneDidBecomeActive() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .saveMemoryPreferencesDidChange)) { _ in
#if SAVVY_MAIN_APP
            guard !usesLiveReviewFixture else { return }
#endif
            Task { await drawerVM.loadMemoryPreferences() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SavePlaceLimitHandoff.paywallRequestedNotification)) { _ in
            presentSavedPlaceLimitPaywall()
        }
        .onReceive(NotificationCenter.default.publisher(for: SaveNearbyWakeupNotification.didTapPlace)) { _ in
            consumePendingNearbyWakeupPlaceIfReady()
        }
        .modifier(NearbyWakeupProactivePromptModifier(
            isProductionScope: isProductionNearbyWakeupScope,
            ownerID: nearbyWakeupOwnerID,
            authGeneration: nearbyWakeupAuthGeneration,
            placesProvider: { mapVM.places },
            language: languageSettings.language,
            syncFailedPlaceName: mapVM.syncFailedPlaceName,
            canPresentChrome: canPresentNearbyWakeupPromptChrome
        ))
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            presentSavedPlaceLimitPaywallIfNeeded()
            Task { await mapVM.handleSceneDidBecomeActive() }
        }
        .onChange(of: mapVM.shouldPresentSavedPlaceLimitPaywall) { _, shouldPresent in
            guard shouldPresent else { return }
            presentSavedPlaceLimitPaywall()
        }
        .task {
            await loadInitialContent()
            presentSavedPlaceLimitPaywallIfNeeded()
        }
#if DEBUG
        // Same outermost fullScreenCover as production Passport. A cover on
        // `rootScaffold` leaves AtlasTabBar in the tree (`root.tab.home`).
        .fullScreenCover(isPresented: .constant(
            ProcessInfo.processInfo.arguments.contains("--uitest-show-paywall")
                || ProcessInfo.processInfo.arguments.contains("--uitest-show-paywall-cap")
        )) {
            SaveProPaywallView(
                trigger: ProcessInfo.processInfo.arguments.contains("--uitest-show-paywall-cap")
                    ? .savedPlacesCap
                    : .settings
            )
                .environment(\.appLanguageSettings, languageSettings)
        }
#endif
    }

    @MainActor
    private func loadInitialContent() async {
        drawerVM.places = mapVM.places
        drawerVM.mapCandidates = mapVM.mapCandidates
        if storageScope == .production || !ReviewDemo.isOfflineUITestMode {
            await drawerVM.loadMemoryPreferences()
        }
        await mapVM.loadPlaces()
        syncNearbyWakeupPlacesIfNeeded(mapVM.places)
        consumePendingNearbyWakeupPlaceIfReady()
        await tripStore.load()
        if storageScope == .reviewerDemo {
            await tripStore.seedReviewerDemoIfNeeded(confirmedPlaces: mapVM.places)
        }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-origin-food") {
            mapVM.socialPlaces = Place.socialPreviewSeeds(
                referrerDisplayName: "Savvy Food Club",
                referralCode: "origin-ui-test"
            )
        }
#endif
        openPostcardDrawerUITestFixtureIfNeeded()
        runRapidChromeTransitionUITestFixtureIfNeeded()
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-show-saved-place-limit-paywall") {
            presentSavedPlaceLimitPaywall()
        }
#endif
    }

    private func presentSavedPlaceLimitPaywall() {
#if SAVVY_MAIN_APP
        guard !usesLiveReviewFixture else { return }
#endif
        guard !showSavedPlaceLimitPaywall else { return }
        presentAfterClearingExclusiveChrome(.savedPlaceLimitPaywall)
    }

    private func presentSavedPlaceLimitPaywallIfNeeded() {
#if SAVVY_MAIN_APP
        guard !usesLiveReviewFixture else { return }
#endif
        if mapVM.consumePendingSavedPlaceLimitPaywall() {
            presentSavedPlaceLimitPaywall()
        }
    }

    private var isProductionNearbyWakeupScope: Bool {
        guard storageScope == .production else { return false }
#if SAVVY_MAIN_APP
        return !usesLiveReviewFixture
#else
        return true
#endif
    }

    private var nearbyWakeupOwnerID: String? {
#if SAVVY_MAIN_APP
        rootOwner
#else
        nil
#endif
    }

    private var nearbyWakeupAuthGeneration: Int? {
#if SAVVY_MAIN_APP
        rootAuthGeneration
#else
        nil
#endif
    }

    private func canPresentNearbyWakeupPromptChrome() -> Bool {
        let hasPendingOnboardingCapture = !suppressPendingOnboardingCaptureResume
            && !pendingOnboardingClue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !suppressChromeDismissSideEffects
            && occupyingExclusiveChrome == .none
            && !presentsClipListConfirmation
            && !showSavedPlaceLimitPaywall
            && mapVM.syncFailedPlaceName == nil
            && !hasPendingOnboardingCapture
    }

    private func syncNearbyWakeupPlacesIfNeeded(_ places: [Place]) {
        guard isProductionNearbyWakeupScope else { return }
        SaveNearbyWakeupManager.shared.syncMonitoredPlaces(places, ownerID: nearbyWakeupOwnerID)
    }

    private func consumePendingNearbyWakeupPlaceIfReady() {
        guard let targetID = SaveNearbyWakeupManager.shared.pendingOpenedPlaceID,
              let place = mapVM.places.first(where: { $0.id == targetID || $0.savedIDs.contains(targetID) }) else {
            return
        }
        _ = SaveNearbyWakeupManager.shared.consumePendingOpenedPlaceID()
        openMapDetail(.savedPlace(place))
    }

    /// Passport. Reachable two ways since the five-tab restructure: as the
    /// Search, show-on-map, and list handoffs open Map without a Home filter.
    /// Review correction keeps the exact-search session.
    private func showMapTab() {
        selectedRootTab = .map
    }

    // Keep the existing capture and review session, but mount its content in
    // exactly one host. Other tabs and external shares still use their modal.
    private var savedDockRoute: SaveFullScreenRoute? {
        switch fullScreenRoute {
        case .capture(.savedAdd): return fullScreenRoute
        case .placeDetail(.reviewCandidate) where savedDockReview: return fullScreenRoute
        default: return nil
        }
    }

    private var capturePresentation: Binding<SaveFullScreenRoute?> {
        Binding(
            get: {
                guard savedDockRoute == nil, case .capture = fullScreenRoute else { return nil }
                return fullScreenRoute
            },
            set: { value in
                if savedDockRoute == nil, case .capture = fullScreenRoute { fullScreenRoute = value }
            }
        )
    }

    private var detailPresentation: Binding<SaveFullScreenRoute?> {
        Binding(
            get: {
                guard savedDockRoute == nil, case .placeDetail = fullScreenRoute else { return nil }
                return fullScreenRoute
            },
            set: { value in
                if savedDockRoute == nil, case .placeDetail = fullScreenRoute { fullScreenRoute = value }
            }
        )
    }


    private var mapDrawerPresentedActionError: String? {
        if let fullScreenActionError {
            return fullScreenActionError
        }
        guard let raw = mapVM.correctionDrawerError else { return nil }
        return ReviewCandidateError.localizedCorrectionMessage(
            from: raw,
            language: languageSettings.language
        ) ?? raw
    }

    private func clearMapDrawerActionError() {
        clearFullScreenActionAlert()
        mapVM.correctionDrawerError = nil
    }

    private func collapseMapPanel() {
        isMapPanelExpanded = false
        handleRootSheetDismiss()
    }

    /// `map.search.close` cancels Review correction. Collapse/reopen still
    /// keeps the session so a refine remount can finish; this explicit close
    /// drops it so a later pin or peek cannot silently confirm the canceled
    /// clue.
    private func endCanceledExactSearchCorrection() {
        invalidateExactSearchRequest()
        guard drawerLaunchRequest.preservesExactSearchClue else { return }
        drawerLaunchRequest = DrawerLaunchRequest(
            target: drawerLaunchRequest.target,
            initialQuery: drawerLaunchRequest.initialQuery,
            focusesSearch: drawerLaunchRequest.focusesSearch,
            preservesExactSearchClue: false
        )
    }

    @ViewBuilder
    private var rootSheetContent: some View {
        if let destination = incomingPlaceReceipt {
            let displayedGeneration = mapVM.sessionGeneration
            FriendShareReceiptView(destination: destination) { receipt in
                guard mapVM.sessionGeneration == displayedGeneration,
                      incomingPlaceReceipt?.id == destination.id else { throw CancellationError() }
                let journal = ClipPlaceHandoff.journalForConfirmation(
                    pending: PendingShareStore.load(), destination: destination
                )
                let generation = mapVM.sessionGeneration
                let outcome = try await mapVM.saveSharedPlaceReceipt(receipt, requiringAuthenticatedSession: requiresShareConfirmation,
                                                                    confirmedJournal: journal)
                guard mapVM.sessionGeneration == generation,
                      incomingPlaceReceipt?.id == destination.id else { throw CancellationError() }
                if requiresShareConfirmation, PendingShareStore.clear(ifUnchanged: journal) {
                    requiresShareConfirmation = false
                }
                pendingReceiptMapDetail = .savedPlace(outcome.place)
                return outcome
            }
            .id(destination.id)
            .environment(\.appLanguageSettings, languageSettings)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        } else {
#if SAVVY_MAIN_APP
            if usesLivePlanningPreview, drawerLaunchRequest.target == .ask, mapDetailDrawerItem == nil {
                livePlanningSearchSheet
            } else {
                presentedDrawerView
            }
#else
            presentedDrawerView
#endif
        }
    }

#if SAVVY_MAIN_APP
    private var livePlanningSearchSheet: some View {
        let initialQuery = drawerLaunchRequest.initialQuery ?? ""
        let preservesClue = isExactSearchSessionActive || exactSearchClueID != nil
        // The prefilled search starts immediately. At accessibility sizes,
        // leave room for its results until the user chooses to edit the query.
        let showsResultsFirst = dynamicTypeSize.isAccessibilitySize && preservesClue && !initialQuery.isEmpty
        return SaveMapSearchContent(
            mapViewModel: mapVM,
            initialQuery: initialQuery,
            focusesSearch: drawerLaunchRequest.focusesSearch && !showsResultsFirst,
            preservesExactSearchClue: preservesClue,
            onClose: {
                endCanceledExactSearchCorrection()
                liveCaptureSession = nil
                isRootSheetPresented = false
            },
            onOpenPlace: openSavedPlaceFromMapSearch,
            onOpenCandidate: { openMapDetail(.unsavedCandidate($0)) }
        )
        .id(drawerLaunchRequest.id)
        .environment(\.appLanguageSettings, languageSettings)
        .modifier(MapDrawerActionErrorAlert(
            title: languageSettings.localized(
                english: "Couldn’t finish that action",
                traditionalChinese: "無法完成這個動作",
                simplifiedChinese: "无法完成这个操作",
                japanese: "操作を完了できませんでした",
                korean: "작업을 완료하지 못했어요"
            ),
            okTitle: languageSettings.text(.ok),
            isEnabled: fullScreenRoute == nil,
            message: Binding(get: { mapDrawerPresentedActionError },
                             set: { if $0 == nil { clearMapDrawerActionError() } })
        ))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.white)
        .preferredColorScheme(.light)
        .accessibilityIdentifier("live.review.search")
    }
#endif

    private var savedAddDraftBinding: Binding<SaveCaptureDraftState> {
        Binding(
            get: {
                savedAddDrafts.withLinkDraft(assistantCaptureLink ?? pendingOnboardingClue)
            },
            set: { updated in
                SaveCaptureDraftState.syncExternalLinkDraft(
                    previousLink: assistantCaptureLink ?? pendingOnboardingClue,
                    nextLink: updated.text(for: .link),
                    assistantCaptureLink: &assistantCaptureLink,
                    pendingOnboardingClue: &pendingOnboardingClue
                )
                savedAddDrafts = updated
            }
        )
    }

    private func finishCaptureDraftDismissal() {
        suppressPendingOnboardingCaptureResume = true
#if SAVVY_MAIN_APP
        liveCaptureSession = nil
#endif
        fullScreenRoute = nil
    }

    @ViewBuilder
    private func fullScreenContent(for route: SaveFullScreenRoute) -> some View {
        switch route {
        case .capture(let initialMode):
            SaveCaptureFlowView(
                tripName: captureTripName,
                initialText: assistantCaptureLink ?? pendingOnboardingClue,
                existingPlaces: mapVM.places,
                onDraftChange: { draft in
                    SaveCaptureDraftState.syncExternalLinkDraft(
                        previousLink: assistantCaptureLink ?? pendingOnboardingClue,
                        nextLink: draft,
                        assistantCaptureLink: &assistantCaptureLink,
                        pendingOnboardingClue: &pendingOnboardingClue
                    )
                },
                onImport: { sharedText in
                    try await mapVM.importSharedTextAsReviewCandidates(sharedText)
                },
                onSaveGoogleTakeoutImport: { drafts in
                    try await mapVM.saveImportedPlaces(drafts)
                },
                onComplete: { candidateIDs in
                    suppressPendingOnboardingCaptureResume = true
                    selectedRootTab = .home
                    showCaptureResults(candidateIDs)
#if SAVVY_MAIN_APP
                    if usesLivePlanningPreview { return }
#endif
                    if candidateIDs.count == 1,
                       let candidate = mapVM.reviewCandidates.first(where: { $0.id == candidateIDs[0] }) {
                        // Let the existing chrome coordinator dismiss capture
                        // before presenting its one result.
                        openReviewCandidate(candidate, tripID: pendingCaptureTripID)
                    } else {
                        fullScreenRoute = nil
                    }
                },
                onCancel: {
                    // Closing is not consent to discard a private clue. Keep it
                    // for the next Add Link tap or app launch without trapping
                    // the user in an immediately re-presented cover.
                    suppressPendingOnboardingCaptureResume = true
                    fullScreenRoute = nil
                },
                onSearchNearby: {
                    suppressPendingOnboardingCaptureResume = true
                    openMapSearch()
                },
                resolveSingleCandidate: { candidateIDs in
                    guard pendingCaptureTripID == nil else { return nil }
                    return SaveCaptureQuickConfirmPolicy.eligibleCandidate(
                        importedIDs: candidateIDs,
                        candidates: mapVM.reviewCandidates
                    )
                },
                resolveBatchCandidates: { candidateIDs in
                    guard pendingCaptureTripID == nil else { return [] }
                    let idSet = Set(candidateIDs)
                    return mapVM.reviewCandidates.filter { idSet.contains($0.id) }
                },
                onConfirmSingleCandidate: { candidate in
                    try await mapVM.saveReviewCandidateAsPlace(candidate)
                },
                onSavedSinglePlace: { _ in finishCaptureDraftDismissal() },
                onSavedBatchPlaces: { _ in finishCaptureDraftDismissal() },
                onDeferSingleCandidate: { _ in finishCaptureDraftDismissal() },
                onDeferBatchCandidates: { _ in finishCaptureDraftDismissal() },
                initialMode: initialMode,
                savedAddDrafts: initialMode == .savedAdd ? savedAddDraftBinding : nil
            )
            .environment(\.appLanguageSettings, languageSettings)
#if SAVVY_MAIN_APP
            .onAppear { liveCaptureSession = nil }
#endif

        case .placeDetail(let item):
            MapDetailDrawerView(
                item: item,
                detent: .constant(.large),
                captureTripName: captureTripName,
                editableLists: mapVM.collaborativeLists.filter(\.canEdit),
                savedPlaces: mapVM.places,
                savedPlaceLookupIndex: mapVM.savedPlaceLookupIndex,
                isWorkingReviewCandidateID: fullScreenCandidateActionID,
                isWorkingMapCandidateID: fullScreenMapCandidateActionID,
                onClose: {
#if SAVVY_MAIN_APP
                    if case .reviewCandidate = item { liveCaptureSession = nil }
#endif
                    if case .reviewCandidate = item { mapVM.selectedReviewCandidate = nil }
                    fullScreenRoute = nil
                },
                onOpenSavedPlace: { place, reviewCandidate in
                    openExistingSavedPlaceFromFullScreen(place, retiringReviewCandidate: reviewCandidate)
                },
                onDeletePlace: { place in
                    try await mapVM.deletePlace(place)
                    fullScreenRoute = nil
                },
                onRecommendOrder: openFoodAnalysis,
                onPlanAroundPlace: openPlanAround,
                onFindExactPlaceCandidate: openExactSearch,
                onAddReviewClue: addClueToReviewCandidate,
                onFocusReviewCandidateOnMap: focusReviewCandidateOnMap,
                onShowPlaceOnMap: showSavedPlaceOnMap,
                onSaveCandidate: saveFullScreenCandidate,
                onRejectCandidate: rejectFullScreenCandidate,
                onSaveCandidateAsSourceOnly: keepFullScreenCandidateSourceOnly,
                onInvestigateCandidateMore: investigateFullScreenCandidate,
                onSaveMapCandidate: saveFullScreenMapCandidate,
                onSaveSocialPlace: saveFullScreenSocialPlace,
                onUpdatePlace: { place in
                    try await mapVM.updatePlace(place)
                },
                onFindRelatedSources: { place, forceRefresh in
                    try await mapVM.discoverRelatedSources(for: place, forceRefresh: forceRefresh)
                },
                onAddPlaceToTrip: requestTripAssignment,
                onCreateList: { title in
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return mapVM.createCollaborativeList(
                        title: trimmed.isEmpty
                            ? languageSettings.localized(
                                english: "New list",
                                traditionalChinese: "新清單",
                                simplifiedChinese: "新清单",
                                japanese: "新しいリスト",
                                korean: "새 리스트"
                            )
                            : trimmed,
                        note: nil
                    )
                },
                onAddPlaceToList: { place, listID in
                    try mapVM.addPlace(place, toListID: listID)
                }
            )
            .environment(\.appLanguageSettings, languageSettings)
#if SAVVY_MAIN_APP
            .environment(\.useSaveBrandDetailStyle, usesLivePlanningPreview)
#endif
            .background(Color.white.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) {
                if case .reviewCandidate(let candidate) = item {
                    if usesLivePlanningPreview {
                        liveCaptureNavigation(candidate)
                    }
                }
            }
            .alert(
                fullScreenActionAlertTitle,
                isPresented: Binding(
                    get: { fullScreenActionError != nil },
                    set: { if !$0 { clearFullScreenActionAlert() } }
                )
            ) {
                if let savedPlace = fullScreenAlreadySavedPlace {
                    Button(languageSettings.localized(
                        english: "View place",
                        traditionalChinese: "查看地點",
                        simplifiedChinese: "查看地点",
                        japanese: "場所を見る",
                        korean: "장소 보기"
                    )) {
                        clearFullScreenActionAlert()
                        openExistingSavedPlaceFromFullScreen(savedPlace, retiringReviewCandidate: nil)
                    }
                }
                Button(languageSettings.text(.ok)) {
                    let wasAlreadyReviewed = fullScreenSourceAlreadyReviewed
                    clearFullScreenActionAlert()
                    if wasAlreadyReviewed {
                        fullScreenRoute = nil
                    }
                }
            } message: {
                Text(fullScreenActionError ?? "")
            }

        }
    }

    /// Sheet-only presentation modifiers. The Map tab embeds `drawerView`
    /// in `SaveMapDrawerPanel`; putting detents on that in-tree copy has
    /// aborted SwiftUI presentation on device.
    @ViewBuilder
    private var presentedDrawerView: some View {
        drawerView
        .presentationDetents([.height(132), .medium, .large], selection: $drawerDetent)
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.resizes)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(.clear)
        .presentationCornerRadius(32)
    }

    private var drawerView: some View {
        AIDrawerView(
            viewModel: drawerVM,
            drawerDetent: $drawerDetent,
            mapDetailDrawerItem: $mapDetailDrawerItem,
            launchRequest: drawerLaunchRequest,
            captureTripName: captureTripName,
            reviewCandidates: mapVM.reviewCandidates,
            onSaveGoogleTakeoutImport: { drafts in
                try await mapVM.saveImportedPlaces(drafts)
            },
            onDeletePlace: { place in
                try await mapVM.deletePlace(place)
            },
            onSaveCandidate: { candidate, nameOverride in
                _ = try await mapVM.saveReviewCandidateAsPlace(candidate, nameOverride: nameOverride)
            },
            onRejectCandidate: { candidate in
                try await mapVM.rejectReviewCandidate(candidate)
            },
            onSaveCandidateAsSourceOnly: { candidate in
                try await mapVM.saveReviewCandidateAsSourceOnly(candidate)
            },
            onInvestigateCandidateMore: { candidate in
                try await mapVM.investigateReviewCandidateMore(candidate)
            },
            onSaveMapCandidate: { candidate in
                let resolvesOriginPlan = pendingOriginPlanCandidateID.map {
                    mapVM.mapCandidate(candidate, resolvesReviewCandidateID: $0)
                } ?? false
                let place = try await saveMapCandidateAndEndExactSearchIfNeeded(candidate)
                if resolvesOriginPlan {
                    pendingOriginPlanCandidateID = nil
                    requestTripAssignment(for: place)
                }
            },
            onUpdatePlace: { place in
                try await mapVM.updatePlace(place)
            },
            onFindRelatedSources: { place, forceRefresh in
                try await mapVM.discoverRelatedSources(for: place, forceRefresh: forceRefresh)
            },
            onImportSharedTextAsReviewCandidates: { sharedText in
                try await mapVM.importSharedTextAsReviewCandidates(sharedText)
            },
            onOpenReview: {
                isRootSheetPresented = false
                selectedRootTab = .home
                rootPath = SaveChromeNavigation.pathByOpening(.saves, currently: rootPath)
            },
            onAddPlaceToTrip: requestTripAssignment,
            onPlanAroundPlace: openPlanAround,
            onSaveTripPlan: { name, city, stops in
                await tripStore.createTrip(fromPlanNamed: name, city: city, stops: stops)
            },
            onPrepareMapSearch: { query in
                await mapVM.prepareMapCandidatesForDrawerQuery(
                    query,
                    preservesExactSearchClue: isExactSearchSessionActive
                        || exactSearchClueID != nil
                        || mapVM.hasActiveExactSearchResolution
                )
            },
            onBeginExactSearchResolution: { candidate in
                activateExactSearchSession(for: candidate)
            },
            onClearMapSearchResults: { endsExactSearch in
                if endsExactSearch {
                    exactSearchPresentationID = UUID()
                    isExactSearchSessionActive = false
                    exactSearchClueID = nil
                }
                guard exactSearchRequestID == nil else { return }
                // Launch/refine remounts wipe pins. Keep the live Review
                // correction so a saved-stamp tap still retires the clue.
                mapVM.clearMapSearchResults(
                    preservesExactSearchClue: !endsExactSearch
                        && (isExactSearchSessionActive
                            || exactSearchClueID != nil
                            || mapVM.hasActiveExactSearchResolution)
                )
            },
            collaborativeLists: mapVM.collaborativeLists,
            onCreateList: { title, note in
                mapVM.createCollaborativeList(title: title, note: note)
            },
            onAddPlaceToList: { place, listID in
                try mapVM.addPlace(place, toListID: listID)
            },
            onSaveSocialPlace: { place in
                _ = try await mapVM.saveSocialPlaceToMySave(place)
            },
            selectedCategories: mapVM.selectedCategories,
            onToggleCategory: { category in
                mapVM.toggleCategory(category)
            },
            selectedIntentFilters: mapVM.selectedIntentFilters,
            onToggleIntentFilter: { intent in
                mapVM.toggleIntentFilter(intent)
            },
            filteredPlaces: mapVM.filteredPlaces,
            savedPlaces: mapVM.places,
            savedPlaceLookupIndex: mapVM.savedPlaceLookupIndex,
            onOpenSavedPlace: { place, reviewCandidate in
                Task {
                    if let resolved = await mapVM.openExistingPlace(place, retiringReviewCandidate: reviewCandidate) {
                        mapDetailDrawerItem = .savedPlace(resolved)
                    }
                }
            },
            isRefreshingNearbyFilter: mapVM.isRefreshingNearbyFilter,
            nearbyFilterNeedsLocation: mapVM.selectedIntentFilters.contains(.nearby)
                && mapVM.nearbyFilterAnchor == nil
                && !mapVM.isRefreshingNearbyFilter,
            onOpenPassport: openPassport,
            onDismissMapDetailSheet: {
                isRootSheetPresented = false
                // Closing a place detail on the Map tab returns straight to
                // the map: leaving the panel expanded stranded the user on an
                // empty ask/search drawer as an extra step.
                if isMapPanelExpanded {
                    collapseMapPanel()
                }
            },
            onDismissMapDetail: {
                mapVM.clearSelectedMapObject()
            },
            onShowMapCandidatesOnMap: showMapCandidatesOnMap,
            onAddReviewClue: addClueToReviewCandidate,
            onFindReviewPlace: openExactSearch,
            onFocusReviewCandidateOnMap: focusReviewCandidateOnMap,
            onShowPlaceOnMap: showSavedPlaceOnMap
        )
        .environment(\.appLanguageSettings, languageSettings)
    }

    private func openMapDetail(_ item: MapDetailDrawerItem) {
        guard incomingPlaceReceipt == nil else { return }
#if SAVVY_MAIN_APP
        if usesLivePlanningPreview {
            guard isLivePreviewSessionCurrent else { return }
            if case .unsavedCandidate = item, isRootSheetPresented,
               isExactSearchSessionActive, drawerLaunchRequest.target == .ask {
                liveExactSearchReturnRequest = drawerLaunchRequest
            }
            presentExclusiveCover(.placeDetail(item))
            return
        }
#endif
        if pendingCaptureTripID == nil {
            pendingCaptureTripID = activeTripID
        }

        guard selectedRootTab == .map || !rootPath.isEmpty else {
            presentExclusiveCover(.placeDetail(item))
            return
        }

        drawerVM.returnToCommands()
        // One place, one surface: the detail panel replaces the Atlas place
        // card. Leaving the card selected kept both visible at once.
        mapVM.clearSelectedMapObject()
        mapDetailDrawerItem = item
        if selectedRootTab == .map, rootPath.isEmpty {
            // Root Map owns the single morphing drawer surface.
            drawerDetent = .large
            isMapPanelExpanded = true
        } else {
            // Trip surfaces keep the presented sheet: their close/return
            // semantics (and the UI tests encoding them) expect a modal.
            withAnimation(reduceMotion ? nil : SaveTheme.Motion.standardSpring) {
                drawerDetent = .medium
            }
            presentExclusiveRootSheet()
        }
    }

    private func openMapSearch(initialQuery: String? = nil, focusesSearch: Bool = true) {
        guard incomingPlaceReceipt == nil else { return }
        // Expanding or focusing the Map drawer must not drop an in-flight
        // Review correction. The previous invalidate made saved-stamp taps
        // open the stamp without retiring the clue.
        let preserveExactSearchClue = isExactSearchSessionActive
            || mapVM.hasActiveExactSearchResolution
            || exactSearchClueID != nil
        if !preserveExactSearchClue {
            invalidateExactSearchRequest()
        }
        mapDetailDrawerItem = nil
        mapVM.clearSelectedMapObject()
        drawerVM.returnToCommands()
        rootPath = SaveChromeNavigation.pathAfterSelectingRootTab()
        showMapTab()
        presentAfterClearingExclusiveChrome(.mapDrawer(
            DrawerLaunchRequest(
                target: .ask,
                initialQuery: initialQuery,
                focusesSearch: focusesSearch,
                preservesExactSearchClue: preserveExactSearchClue
            )
        ))
    }

    static func shouldResetMapDrawerOnOpen(
        target: DrawerLaunchTarget,
        captureMode: SaveCaptureInitialMode
    ) -> Bool {
        !(target == .addLink && captureMode == .savedAdd)
    }

    private func openDrawer(
        _ target: DrawerLaunchTarget,
        tripID: UUID?,
        initialQuery: String? = nil,
        focusesSearch: Bool = true,
        captureMode: SaveCaptureInitialMode = .standard
    ) {
        guard incomingPlaceReceipt == nil else { return }
        invalidateExactSearchRequest()
        if pendingCaptureTripID != tripID {
            pendingCaptureTripID = tripID
        }
        // Inline Saved Add mounts directly inside LivePlanningMapRoot's glass dock.
        // Skipping returnToCommands()/clearSelectedMapObject() here avoids writing
        // `drawerVM.mapAction = .resetPins` and triggering ~35 synchronous
        // Combine/AttributeGraph frames during inline dock mount.
        if Self.shouldResetMapDrawerOnOpen(target: target, captureMode: captureMode) {
            mapDetailDrawerItem = nil
            mapVM.clearSelectedMapObject()
            drawerVM.returnToCommands()
        }

        switch target {
        case .addLink:
            suppressPendingOnboardingCaptureResume = false
            presentExclusiveCover(.capture(initialMode: captureMode))
            return
        case .review, .saved:
            // Review and saved clues are the Saves pocket, now a child of Home.
            selectedRootTab = .home
            rootPath = SaveChromeNavigation.pathByOpening(.saves, currently: rootPath)
            return
        case .ask:
            rootPath = SaveChromeNavigation.pathByOpening(.plan, currently: rootPath)
        }

        drawerLaunchRequest = DrawerLaunchRequest(target: target, initialQuery: initialQuery, focusesSearch: focusesSearch)
        presentExclusiveRootSheet()
    }

    private func openPassport() {
#if SAVVY_MAIN_APP
        guard !usesLiveReviewFixture else { return }
#endif
        openPassport(collectionMode: .collection)
    }

    private func openPassport(collectionMode: SavePassportCollectionMode) {
        guard !isPassportPresented else { return }
        passportCollectionMode = collectionMode
        SaveHaptics.tap()

        if isMapPanelExpanded {
            // Collapse the overlay only. handleRootSheetDismiss can queue
            // capture resume, which would present a cover over this sheet.
            isMapPanelExpanded = false
        }
        presentAfterClearingExclusiveChrome(.passport)
    }

    private var occupyingExclusiveChrome: SaveChromeExclusive {
        SaveChromeNavigation.occupyingExclusive(
            hasCover: fullScreenRoute != nil,
            isTripComposerPresented: false,
            isPassportPresented: isPassportPresented,
            isRootSheetPresented: isRootSheetPresented,
            isSavedPlaceLimitPaywallPresented: showSavedPlaceLimitPaywall
        )
    }

    private func presentExclusiveCover(_ route: SaveFullScreenRoute) {
        if fullScreenRoute?.id == route.id { return }
        presentAfterClearingExclusiveChrome(.cover(route))
    }

    private func presentExclusiveRootSheet() {
        if isRootSheetPresented { return }
        presentAfterClearingExclusiveChrome(.rootSheet)
    }

    /// UIKit aborts when a second sheet or cover is presented over one that
    /// is still up. Queue the replacement until SwiftUI confirms dismissal.
    private func presentAfterClearingExclusiveChrome(_ presentation: PendingChromePresentation) {
        if suppressChromeDismissSideEffects {
            pendingChromePresentation = presentation
            return
        }

        switch SaveChromeNavigation.transition(
            from: occupyingExclusiveChrome,
            to: presentation.exclusiveChrome
        ) {
        case .presentNow:
            activateChromePresentation(presentation)
        case .dismissThenPresent:
            pendingChromePresentation = presentation
            suppressChromeDismissSideEffects = true
            isRootSheetPresented = false
            isPassportPresented = false
            showSavedPlaceLimitPaywall = false
            fullScreenRoute = nil
        }
    }

    private func activateChromePresentation(_ presentation: PendingChromePresentation) {
        switch presentation {
        case .rootSheet:
            isRootSheetPresented = true
        case .passport:
            isPassportPresented = true
        case .savedPlaceLimitPaywall:
            showSavedPlaceLimitPaywall = true
        case .cover(let route):
            fullScreenRoute = route
        case .plan:
            rootPath = SaveChromeNavigation.pathByOpening(.plan, currently: rootPath)
        case .mapDrawer(let request):
            drawerLaunchRequest = request
            drawerDetent = request.focusesSearch ? .large : .medium
#if SAVVY_MAIN_APP
            if usesLivePlanningPreview {
                guard isLivePreviewSessionCurrent else { return }
                liveExactSearchReturnRequest = nil
                isMapPanelExpanded = false
                isRootSheetPresented = true
                return
            }
#endif
            isMapPanelExpanded = true
        }
    }

    private func handleExclusiveChromeDismiss() {
        guard suppressChromeDismissSideEffects,
              occupyingExclusiveChrome == .none,
              let pendingChromePresentation
        else {
            notifyPresentationChromeDidClearIfIdle()
            return
        }

        self.pendingChromePresentation = nil
        Task { @MainActor in
            await Task.yield()
            suppressChromeDismissSideEffects = false
            activateChromePresentation(pendingChromePresentation)
        }
    }

    private func notifyPresentationChromeDidClearIfIdle() {
        let hasPendingOnboardingCapture = !suppressPendingOnboardingCaptureResume
            && !pendingOnboardingClue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !suppressChromeDismissSideEffects,
              occupyingExclusiveChrome == .none,
              !presentsClipListConfirmation,
              !hasPendingOnboardingCapture else { return }
        NotificationCenter.default.post(name: SaveFirstPlaceSavedNotification.chromeDidClear, object: nil)
    }

    private func openReviewCandidate(
        _ candidate: PlaceReviewCandidate,
        tripID: UUID?,
        offerTripAfterConfirmation: Bool = false
    ) {
        pendingCaptureTripID = tripID
        pendingOriginPlanCandidateID = offerTripAfterConfirmation ? candidate.id : nil
        if savedDockRoute != nil {
            savedDockReview = true
            withAnimation(.easeInOut(duration: 0.22)) {
                fullScreenRoute = .placeDetail(.reviewCandidate(candidate))
            }
        } else {
            presentExclusiveCover(.placeDetail(.reviewCandidate(candidate)))
        }
    }

#if SAVVY_MAIN_APP
    private var currentLiveCaptureCandidates: [PlaceReviewCandidate] {
        guard isLivePreviewSessionCurrent, let liveCaptureSession else { return [] }
        return LiveCaptureResultSelection.candidates(ids: liveCaptureSession.candidateIDs, from: mapVM.reviewCandidates)
    }

    private func advanceLiveCapture(after confirmedID: UUID?) {
        guard isLivePreviewSessionCurrent else { return }
        liveExactSearchReturnRequest = nil
        if let next = liveCaptureSession?.next(after: confirmedID, candidates: mapVM.reviewCandidates) {
            openReviewCandidate(next, tripID: pendingCaptureTripID)
        } else {
            liveCaptureSession = nil
            isRootSheetPresented = false
            fullScreenRoute = nil
        }
    }

    @ViewBuilder
    private func liveCaptureNavigation(_ candidate: PlaceReviewCandidate) -> some View {
        let candidates = currentLiveCaptureCandidates
        if candidates.count > 1, let index = candidates.firstIndex(where: { $0.id == candidate.id }) {
            HStack {
                Button {
                    openReviewCandidate(candidates[index - 1], tripID: pendingCaptureTripID)
                } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .disabled(index == 0 || fullScreenCandidateActionID != nil)
                    .accessibilityLabel(languageSettings.localized(
                        english: "Previous place",
                        traditionalChinese: "上一個地點",
                        simplifiedChinese: "上一个地点",
                        japanese: "前の場所",
                        korean: "이전 장소"
                    ))
                    .accessibilityIdentifier("capture.results.previous")
                Spacer()
                Text(languageSettings.localized(
                    english: "Place \(index + 1) of \(candidates.count)",
                    traditionalChinese: "第 \(index + 1) 個，共 \(candidates.count) 個地點",
                    simplifiedChinese: "第 \(index + 1) 个，共 \(candidates.count) 个地点",
                    japanese: "\(candidates.count) 件中 \(index + 1) 件目",
                    korean: "\(candidates.count)곳 중 \(index + 1)번째"
                ))
                    .font(.subheadline)
                    .accessibilityIdentifier("capture.results.position")
                Spacer()
                Button {
                    openReviewCandidate(candidates[index + 1], tripID: pendingCaptureTripID)
                } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(index == candidates.count - 1 || fullScreenCandidateActionID != nil)
                    .accessibilityLabel(languageSettings.localized(
                        english: "Next place",
                        traditionalChinese: "下一個地點",
                        simplifiedChinese: "下一个地点",
                        japanese: "次の場所",
                        korean: "다음 장소"
                    ))
                    .accessibilityIdentifier("capture.results.next")
            }
            .buttonStyle(.plain).foregroundStyle(SaveBrandUI.ink)
            .padding(.horizontal, 18).background(SaveBrandUI.canvas)
        }
    }
#endif

    private var fullScreenActionSession: (owner: String?, generation: Int) {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        if usesLiveReviewFixture { return (rootOwner, rootAuthGeneration) }
#endif
        let auth = PrivyAuthService.shared
        return (auth.currentUserId, auth.sessionGeneration)
    }

    private func saveFullScreenCandidate(_ candidate: PlaceReviewCandidate, nameOverride: String?) {
        guard fullScreenCandidateActionID == nil else { return }
        fullScreenCandidateActionID = candidate.id
        let actionSession = fullScreenActionSession
        let actionRouteID = fullScreenRoute?.id
#if SAVVY_MAIN_APP
        let actionCapture = liveCaptureSession
#endif
        Task {
            defer {
                if fullScreenActionSession == actionSession,
                   fullScreenCandidateActionID == candidate.id { fullScreenCandidateActionID = nil }
            }
            do {
                let place = try await mapVM.saveReviewCandidateAsPlace(candidate, nameOverride: nameOverride)
                guard fullScreenActionSession == actionSession,
                      actionRouteID == fullScreenRoute?.id else { return }
#if SAVVY_MAIN_APP
                if let actionCapture {
                    guard actionCapture.allowsCompletion(current: liveCaptureSession,
                        startedRouteID: actionRouteID, currentRouteID: fullScreenRoute?.id) else { return }
                }
#endif
                if pendingOriginPlanCandidateID == candidate.id {
                    pendingOriginPlanCandidateID = nil
                    requestTripAssignment(for: place)
                } else {
#if SAVVY_MAIN_APP
                    if usesLivePlanningPreview, actionCapture != nil { advanceLiveCapture(after: candidate.id) }
                    else { fullScreenRoute = nil }
#else
                    fullScreenRoute = nil
#endif
                }
            } catch {
                guard fullScreenActionSession == actionSession,
                      actionRouteID == fullScreenRoute?.id else { return }
#if SAVVY_MAIN_APP
                if let actionCapture, !actionCapture.allowsCompletion(current: liveCaptureSession,
                    startedRouteID: actionRouteID, currentRouteID: fullScreenRoute?.id) { return }
#endif
                presentFullScreenActionError(error)
            }
        }
    }

    private func rejectFullScreenCandidate(_ candidate: PlaceReviewCandidate) {
        performFullScreenCandidateAction(candidate) {
            try await mapVM.rejectReviewCandidate(candidate)
            fullScreenRoute = nil
        }
    }

    private func keepFullScreenCandidateSourceOnly(_ candidate: PlaceReviewCandidate) {
        performFullScreenCandidateAction(candidate) {
            try await mapVM.saveReviewCandidateAsSourceOnly(candidate)
            fullScreenRoute = nil
        }
    }

    private func investigateFullScreenCandidate(_ candidate: PlaceReviewCandidate) {
        performFullScreenCandidateAction(candidate) {
            if candidate.captureId != nil {
                let ids = try await mapVM.reanalyzeReviewSource(candidate)
                guard !ids.isEmpty else { throw ReviewCandidateError.sourceStillUnresolved }
                fullScreenRoute = nil
                showCaptureResults(ids)
            } else {
                try await mapVM.investigateReviewCandidateMore(candidate)
                openExactSearch(candidate)
            }
        }
    }

    private func performFullScreenCandidateAction(
        _ candidate: PlaceReviewCandidate,
        action: @escaping () async throws -> Void
    ) {
        fullScreenCandidateActionID = candidate.id
        fullScreenSourceAlreadyReviewed = false
        Task {
            defer { fullScreenCandidateActionID = nil }
            do {
                try await action()
            } catch ReviewCandidateError.sourceAlreadyReviewed {
                fullScreenAlreadySavedName = nil
                fullScreenAlreadySavedPlace = nil
                fullScreenSourceAlreadyReviewed = true
                fullScreenActionError = ReviewCandidateError.sourceAlreadyReviewed.localizedMessage(
                    language: languageSettings.language
                )
            } catch {
                presentFullScreenActionError(error)
            }
        }
    }

    private func saveFullScreenMapCandidate(_ candidate: SaveMapCandidate) {
        guard fullScreenMapCandidateActionID == nil else { return }
        restoreExactSearchResolutionIfNeeded()
        fullScreenMapCandidateActionID = candidate.id
        let actionSession = fullScreenActionSession
        let actionRouteID = fullScreenRoute?.id
#if SAVVY_MAIN_APP
        let actionCapture = liveCaptureSession
        let actionClueID = exactSearchClueID
#endif
        Task {
            defer {
                if fullScreenActionSession == actionSession,
                   fullScreenMapCandidateActionID == candidate.id { fullScreenMapCandidateActionID = nil }
            }
            do {
                let resolvesOriginPlan = pendingOriginPlanCandidateID.map {
                    mapVM.mapCandidate(candidate, resolvesReviewCandidateID: $0)
                } ?? false
                let place = try await saveMapCandidateAndEndExactSearchIfNeeded(candidate)
                guard fullScreenActionSession == actionSession,
                      actionRouteID == fullScreenRoute?.id else { return }
#if SAVVY_MAIN_APP
                if let actionCapture {
                    guard actionCapture.allowsCompletion(current: liveCaptureSession,
                        startedRouteID: actionRouteID, currentRouteID: fullScreenRoute?.id) else { return }
                }
#endif
                if resolvesOriginPlan {
                    pendingOriginPlanCandidateID = nil
                    requestTripAssignment(for: place)
                } else {
#if SAVVY_MAIN_APP
                    if usesLivePlanningPreview, actionCapture != nil { advanceLiveCapture(after: actionClueID) }
                    else { fullScreenRoute = nil }
#else
                    fullScreenRoute = nil
#endif
                }
            } catch {
                guard fullScreenActionSession == actionSession,
                      actionRouteID == fullScreenRoute?.id else { return }
#if SAVVY_MAIN_APP
                if let actionCapture, !actionCapture.allowsCompletion(current: liveCaptureSession,
                    startedRouteID: actionRouteID, currentRouteID: fullScreenRoute?.id) { return }
#endif
                presentFullScreenActionError(error, matchingCandidate: candidate)
            }
        }
    }

    private func presentFullScreenActionError(
        _ error: Error,
        matchingCandidate candidate: SaveMapCandidate? = nil
    ) {
        if case ReviewCandidateError.alreadySavedMapStamp(let name) = error {
            fullScreenSourceAlreadyReviewed = false
            fullScreenAlreadySavedName = name
            fullScreenAlreadySavedPlace = candidate.flatMap { mapVM.existingSavedPlace(matching: $0) }
                ?? mapVM.places.first(where: { $0.name == name })
            fullScreenActionError = ReviewCandidateError.alreadySavedMapStamp(name)
                .localizedMessage(language: languageSettings.language)
            return
        }
        fullScreenSourceAlreadyReviewed = false
        fullScreenAlreadySavedName = nil
        fullScreenAlreadySavedPlace = nil
        fullScreenActionError = friendlyFullScreenActionError(error)
    }

    private var fullScreenActionAlertTitle: String {
        if fullScreenSourceAlreadyReviewed {
            return languageSettings.localized(
                english: "Source already reviewed",
                traditionalChinese: "來源已處理",
                simplifiedChinese: "来源已处理",
                japanese: "この出典は確認済みです",
                korean: "이미 확인한 출처예요"
            )
        }
        if fullScreenAlreadySavedName != nil {
            return languageSettings.localized(
                english: "Already saved",
                traditionalChinese: "已在收藏中",
                simplifiedChinese: "已在收藏中",
                japanese: "保存済みです",
                korean: "이미 저장됨"
            )
        }
        return languageSettings.localized(
            english: "Couldn’t finish that action",
            traditionalChinese: "無法完成這個動作",
            simplifiedChinese: "无法完成这个操作",
            japanese: "操作を完了できませんでした",
            korean: "작업을 완료하지 못했어요"
        )
    }

    private func clearFullScreenActionAlert() {
        fullScreenActionError = nil
        fullScreenSourceAlreadyReviewed = false
        fullScreenAlreadySavedPlace = nil
        fullScreenAlreadySavedName = nil
    }

    private func openExistingSavedPlaceFromFullScreen(
        _ place: Place,
        retiringReviewCandidate reviewCandidate: PlaceReviewCandidate?
    ) {
        guard fullScreenCandidateActionID == nil else { return }
        let actionID = reviewCandidate?.id ?? place.id
        fullScreenCandidateActionID = actionID
        let actionSession = fullScreenActionSession
        let actionRouteID = fullScreenRoute?.id
        Task {
            defer {
                if fullScreenActionSession == actionSession,
                   fullScreenCandidateActionID == actionID {
                    fullScreenCandidateActionID = nil
                }
            }
            guard let resolved = await mapVM.openExistingPlace(place, retiringReviewCandidate: reviewCandidate) else {
                guard fullScreenActionSession == actionSession,
                      actionRouteID == fullScreenRoute?.id else { return }
                if let message = mapVM.correctionDrawerError, !message.isEmpty {
                    fullScreenSourceAlreadyReviewed = false
                    fullScreenAlreadySavedName = nil
                    fullScreenAlreadySavedPlace = nil
                    fullScreenActionError = message
                }
                return
            }
            guard fullScreenActionSession == actionSession,
                  actionRouteID == fullScreenRoute?.id else { return }
            fullScreenRoute = .placeDetail(.savedPlace(resolved))
        }
    }

    private func saveFullScreenSocialPlace(_ place: Place) {
        Task {
            do {
                _ = try await mapVM.saveSocialPlaceToMySave(place)
                fullScreenRoute = nil
            } catch {
                presentFullScreenActionError(error)
            }
        }
    }

    private func friendlyFullScreenActionError(_ error: Error) -> String {
        print("Savvy full-screen action failed: \(error.localizedDescription)")
        if let localized = ReviewCandidateError.localizedMessage(
            for: error,
            language: languageSettings.language
        ) {
            return localized
        }
        return languageSettings.localized(
            english: "Couldn’t finish that right now. Check your connection and try again.",
            traditionalChinese: "暫時無法完成這個動作，請檢查網路後再試一次。",
            simplifiedChinese: "暂时无法完成这个操作，请检查网络后再试一次。",
            japanese: "現在この操作を完了できませんでした。通信環境を確認してもう一度お試しください。",
            korean: "지금은 작업을 완료하지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요."
        )
    }

    /// Home / saved-place detail "View on map". Focuses that stamp on Map
    /// and shows Home's current Eat/Go + city. Not a mini-map handoff.
    private func showSavedPlaceOnMap(_ place: Place) {
        fullScreenRoute = nil
        isRootSheetPresented = false
        mapDetailDrawerItem = nil
        rootPath.removeAll()
        isMapPanelExpanded = false
        mapVM.showSavedPlaceOnMap(place)
        showMapTab()
    }

    /// "Find exact place" lands the user on the map with the candidate pins
    /// focused, instead of stranding them in a drawer list that covers the
    /// map. Any open drawer surface closes; tapping a pin opens its receipt.
    private func showMapCandidatesOnMap() {
        isRootSheetPresented = false
        isMapPanelExpanded = false
        rootPath.removeAll()
        showMapTab()
        drawerVM.returnToCommands()
    }

    /// A reliable Review map tap focuses that candidate. It does not search or save.
    private func focusReviewCandidateOnMap(_ candidate: PlaceReviewCandidate) {
        if mapVM.focusReviewCandidateOnMap(candidate) {
            fullScreenRoute = nil
            mapVM.selectedReviewCandidate = nil
            rootPath.removeAll()
            showMapCandidatesOnMap()
            return
        }
        openExactSearch(candidate)
    }

    /// Map-search refinement for an unresolved candidate. This does not
    /// persist a new caption, address, or map link onto the clue.
    private func addClueToReviewCandidate(_ candidate: PlaceReviewCandidate) {
        guard incomingPlaceReceipt == nil else { return }
        exactSearchRequestID = nil
        rootPath.removeAll()
        activateExactSearchSession(for: candidate)
        showMapTab()
        openExactSearchRefine(query: candidate.refinementQuery)
    }

    private func openExactSearch(_ candidate: PlaceReviewCandidate) {
        let query = candidate.refinementQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            fullScreenActionError = languageSettings.localized(
                english: "Add a city, address, or map link before searching for the exact place.",
                traditionalChinese: "請先補上城市、地址或地圖連結，再搜尋精確地點。",
                simplifiedChinese: "请先补充城市、地址或地图链接，再搜索精确地点。",
                japanese: "正確な場所を検索する前に、都市名、住所、または地図リンクを追加してください。",
                korean: "정확한 장소를 검색하기 전에 도시, 주소 또는 지도 링크를 먼저 입력해 주세요."
            )
            return
        }
#if SAVVY_MAIN_APP
        // A real modal search replaces this cover in the preview. Keep its
        // occupancy until the coordinator observes the dismissal callback.
        if !usesLivePlanningPreview { fullScreenRoute = nil }
#else
        fullScreenRoute = nil
#endif
        rootPath.removeAll()
        activateExactSearchSession(for: candidate)
        showMapTab()
        // The tile-town canvas shows saved stamps, not unconfirmed search pins.
        // Let the existing search panel perform one query and keep its results
        // actionable while retaining the original clue-resolution session.
        openExactSearchRefine(query: query)
    }

    /// Open the map search panel without ending the clue-resolution session.
    private func openExactSearchRefine(query: String) {
        guard incomingPlaceReceipt == nil else { return }
        mapDetailDrawerItem = nil
        presentAfterClearingExclusiveChrome(.mapDrawer(
            DrawerLaunchRequest(target: .ask, initialQuery: query, focusesSearch: true, preservesExactSearchClue: true)
        ))
    }

    /// Saved-row taps in ordinary map search just open the stamp. During
    /// Review correction they must also resolve the active clue onto it.
    /// Peek-card taps use this same path so a selected 64pt sticker cannot
    /// open the stamp while leaving the correction session unresolved.
    private func activateExactSearchSession(for candidate: PlaceReviewCandidate) {
        exactSearchPresentationID = UUID()
        exactSearchClueID = candidate.id
        isExactSearchSessionActive = true
        mapVM.beginExactSearchResolution(for: candidate)
    }

    private func restoreExactSearchResolutionIfNeeded() {
        guard !mapVM.hasActiveExactSearchResolution,
              let id = exactSearchClueID,
              let clue = mapVM.reviewCandidates.first(where: { $0.id == id })
        else { return }
        mapVM.beginExactSearchResolution(for: clue)
    }

    private func openSavedPlaceFromMapSearch(_ place: Place) {
        let presentationID = exactSearchPresentationID
#if SAVVY_MAIN_APP
        let actionCapture = liveCaptureSession
        let actionClueID = exactSearchClueID
#endif
        Task {
            // Stay on the Map search/correction surface. The embedded drawer
            // binds `mapVM.correctionDrawerError` so a failed decision does
            // not open the stamp as if it were already corrected.
            let outcome = await SaveDoodleMapPeekOpen.perform(
                place: place,
                mapViewModel: mapVM,
                isExactSearchSessionActive: isExactSearchSessionActive,
                exactSearchClueID: exactSearchClueID,
                restoreResolution: restoreExactSearchResolutionIfNeeded,
                isCurrentRequest: { exactSearchPresentationID == presentationID }
            )
            switch outcome {
            case .openStamp(let id):
                let opened = mapVM.places.first(where: { $0.id == id }) ?? place
                openMapDetail(.savedPlace(opened))
            case .resolvedStamp(let id):
#if SAVVY_MAIN_APP
                if usesLivePlanningPreview, let actionCapture {
                    guard actionCapture.id == liveCaptureSession?.id,
                          presentationID == exactSearchPresentationID, isLivePreviewSessionCurrent else { return }
                    clearResolvedExactSearchSession()
                    advanceLiveCapture(after: actionClueID)
                    return
                }
#endif
                clearResolvedExactSearchSession()
                let opened = mapVM.places.first(where: { $0.id == id }) ?? place
                openMapDetail(.savedPlace(opened))
            case .stayOnSearch:
                break
            }
        }
    }

    /// Saving an unsaved exact-search result retires the clue in MapViewModel
    /// but used to leave this session live, so a later pin tap hit
    /// `noActiveCorrectionSession` instead of opening the new stamp.
    private func saveMapCandidateAndEndExactSearchIfNeeded(
        _ candidate: SaveMapCandidate
    ) async throws -> Place {
        restoreExactSearchResolutionIfNeeded()
        var autoBoundInlineClue = false
        if !mapVM.hasActiveExactSearchResolution {
            let activeReviewClue: PlaceReviewCandidate? = {
                if case .placeDetail(.reviewCandidate(let clue)) = fullScreenRoute {
                    return mapVM.reviewCandidates.first(where: { $0.id == clue.id }) ?? clue
                }
                if case .reviewCandidate(let clue) = mapDetailDrawerItem {
                    return mapVM.reviewCandidates.first(where: { $0.id == clue.id }) ?? clue
                }
                return nil
            }()
            if let activeReviewClue {
                activateExactSearchSession(for: activeReviewClue)
                mapVM.attachExactSearchResults([candidate])
                autoBoundInlineClue = true
            }
        }
        let actionSession = fullScreenActionSession
        let actionPresentationID = exactSearchPresentationID
        let endsExactSearch = isExactSearchSessionActive
            && exactSearchClueID.map { mapVM.mapCandidate(candidate, resolvesReviewCandidateID: $0) } == true
        let place: Place
        do {
            place = try await mapVM.saveMapCandidateAsPlace(candidate)
        } catch {
            if autoBoundInlineClue,
               fullScreenActionSession == actionSession,
               exactSearchPresentationID == actionPresentationID,
               mapVM.exactSearchRollbackLockPlaceID == nil {
                mapVM.dropExactSearchResolutionUnlessLocked()
                clearResolvedExactSearchSession()
            }
            throw error
        }
        guard fullScreenActionSession == actionSession,
              exactSearchPresentationID == actionPresentationID else { return place }
        if endsExactSearch {
            clearResolvedExactSearchSession()
        }
        endExactSearchSessionAfterCandidateSave()
        return place
    }

    private func clearResolvedExactSearchSession() {
        exactSearchPresentationID = UUID()
        exactSearchClueID = nil
        isExactSearchSessionActive = false
        guard drawerLaunchRequest.preservesExactSearchClue else { return }
        drawerLaunchRequest = DrawerLaunchRequest(
            target: drawerLaunchRequest.target,
            initialQuery: drawerLaunchRequest.initialQuery,
            focusesSearch: drawerLaunchRequest.focusesSearch,
            preservesExactSearchClue: false
        )
    }

    /// Saving a new map candidate resolves the clue in MapViewModel but
    /// must also drop the ContentView session so the next saved-row tap
    /// opens the stamp instead of `chooseSavedStampFromExactSearch`.
    private func endExactSearchSessionAfterCandidateSave() {
        exactSearchPresentationID = UUID()
        exactSearchClueID = nil
        isExactSearchSessionActive = false
    }

    private func invalidateExactSearchRequest() {
        guard exactSearchRequestID != nil || isExactSearchSessionActive || exactSearchClueID != nil || mapVM.hasActiveExactSearchResolution else { return }
        exactSearchPresentationID = UUID()
        exactSearchRequestID = nil
        isExactSearchSessionActive = false
        exactSearchClueID = nil
        mapVM.clearMapSearchResults()
    }

#if DEBUG
    private var debugQARefreshToken: DebugQARefreshToken {
        let fullScreenKind: String? = switch fullScreenRoute {
        case .capture: "capture"
        case .placeDetail: "placeDetail"
        case nil: nil
        }
        return DebugQARefreshToken(
            rootTab: selectedRootTab.atlasTitle.lowercased(),
            fullScreenKind: fullScreenKind,
            isRootSheetPresented: isRootSheetPresented,
            isMapPanelExpanded: isMapPanelExpanded,
            rootPathDepth: rootPath.count,
            savedPlaceCount: mapVM.places.count,
            reviewCandidateCount: mapVM.reviewCandidates.count,
            mapCandidateCount: mapVM.mapCandidates.count,
            hasIncomingReceipt: incomingPlaceReceipt != nil
        )
    }

    private func syncDebugQAState() {
        let snapshot = debugQARefreshToken
        let state = DebugQAState.shared
        state.qaRootTab = snapshot.rootTab
        state.qaFullScreenKind = snapshot.fullScreenKind
        state.qaIsRootSheetPresented = snapshot.isRootSheetPresented
        state.qaIsMapPanelExpanded = snapshot.isMapPanelExpanded
        state.qaRootPathDepth = snapshot.rootPathDepth
        state.qaSavedPlaceCount = snapshot.savedPlaceCount
        state.qaReviewCandidateCount = snapshot.reviewCandidateCount
        state.qaMapCandidateCount = snapshot.mapCandidateCount
        state.qaHasIncomingReceipt = snapshot.hasIncomingReceipt
    }

    /// E4 fixtures. Park and present only after a signed-in account exists so
    /// Unplaced is owned by that session and the quota alert is not the
    /// sign-in card.
    private func applyFreeCapE4UITestFixturesWhenSignedIn() async {
        let arguments = ProcessInfo.processInfo.arguments
        let wantsUnplaced = arguments.contains("--uitest-show-unplaced-candidate")
        let wantsQuotaNotice = arguments.contains("--uitest-show-ai-quota-notice")
        guard wantsUnplaced || wantsQuotaNotice else { return }

        for _ in 0..<480 {
            if PrivyAuthService.shared.currentUserId != nil { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard PrivyAuthService.shared.currentUserId != nil else { return }

        if wantsUnplaced {
            applyUnplacedCandidateUITestFixtureIfNeeded()
        }
        if wantsQuotaNotice {
            showAIQuotaNotice = true
        }
    }

    private func applyUnplacedCandidateUITestFixtureIfNeeded() {
        guard !didApplyUnplacedCandidateFixture else { return }
        let name = "Unplaced Harbor Cafe"
        if mapVM.reviewCandidates.contains(where: { $0.name == name }) {
            didApplyUnplacedCandidateFixture = true
            return
        }
        let place = Place(
            id: UUID(uuidString: "e4000000-0000-4000-8000-000000000051")!,
            name: name,
            address: "Harbor Street",
            latitude: 25.1500,
            longitude: 121.7800,
            category: .cafe,
            status: .wantToGo,
            sourcePlatform: .other,
            createdAt: Date()
        )
        _ = try? mapVM.parkPlaceInUnplacedInbox(place, requestPaywall: false)
        // A leftover App Group handoff from the 51st-save launch, or from
        // park-with-paywall, would cover Home and swallow Saves taps.
        _ = mapVM.consumePendingSavedPlaceLimitPaywall()
        didApplyUnplacedCandidateFixture = true
    }
#endif

    private func openFoodAnalysis(_ place: Place) {
        transitionToPlanningDrawer {
            drawerVM.showFoodPlaceAnalysis(
                for: place,
                outputLanguage: languageSettings.language
            )
            drawerDetent = .large
        }
    }

    private func openPlanAround(_ place: Place) {
        stagePlaceInPlan(place, addingToTrip: false)
    }

    private var clipListConfirmation: some View {
        let displayedList = pendingClipListSave
        let displayedJournal = PendingShareStore.load()
        let displayedGeneration = mapVM.sessionGeneration
        return NavigationStack {
            List {
                Section {
                    Text(languageSettings.localized(
                        english: "These places are pending. Confirm to save them to the account you signed in to. Existing places count once; any over the free limit stay pending.",
                        traditionalChinese: "這些地點尚未收藏。確認後才會存入目前登入的帳號；已存地點不重複計算，超過免費上限的地點仍保留待辦。",
                        simplifiedChinese: "这些地点尚未收藏。确认后才会存入当前登录的账号；已存地点不重复计算，超过免费上限的地点仍保留待办。",
                        japanese: "これらの場所は保存待ちです。確認するとサインイン中のアカウントに保存されます。保存済みの場所は重複カウントされず、無料上限を超える分は保存待ちのまま残ります。",
                        korean: "이 장소들은 저장 대기 중이에요. 확인하면 로그인한 계정에 저장됩니다. 이미 저장된 장소는 중복 계산되지 않으며, 무료 한도를 초과한 장소는 대기 상태로 남습니다."
                    ))
                    ForEach(displayedList?.items ?? []) { item in
                        VStack(alignment: .leading) {
                            Text(item.title)
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let handoffToastText {
                    Text(handoffToastText).foregroundStyle(.secondary)
                        .accessibilityIdentifier("app.handoff.confirmationMessage")
                }
                Button(languageSettings.localized(
                    english: "Confirm save",
                    traditionalChinese: "確認收藏",
                    simplifiedChinese: "确认收藏",
                    japanese: "保存を確定",
                    korean: "저장 확인"
                )) {
                    guard let displayedList else { return }
                    Task { await performPendingListStampImport(confirmed: displayedList, journal: displayedJournal, generation: displayedGeneration) }
                }
                .disabled(listHandoffAttempt.isSaving)
                .accessibilityIdentifier("app.handoff.confirmList")
            }
            .navigationTitle(languageSettings.localized(
                english: "Pending places",
                traditionalChinese: "待收藏地點",
                simplifiedChinese: "待收藏地点",
                japanese: "保存待ちの場所",
                korean: "저장 대기 장소"
            ))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(languageSettings.localized(
                        english: "Later",
                        traditionalChinese: "稍後",
                        simplifiedChinese: "稍后",
                        japanese: "あとで",
                        korean: "나중에"
                    )) {
                        presentsClipListConfirmation = false
                    }.disabled(listHandoffAttempt.isSaving)
                }
            }
            .interactiveDismissDisabled(listHandoffAttempt.isSaving)
        }
    }

    private func performPendingListStampImport(
        confirmed: SaveCollaborativeList, journal: PendingSharePayload?, generation: Int
    ) async {
        guard mapVM.sessionGeneration == generation,
              requiresListConfirmation, pendingClipListSave == confirmed,
              PendingShareStore.load() == journal,
              ClipListHandoff.matchesPendingSelection(confirmed, pending: journal) else { return }
        await listHandoffAttempt.runConfirmed(
            pending: {
                requiresListConfirmation && pendingClipListSave == confirmed && PendingShareStore.load() == journal
                    ? confirmed : nil
            },
            save: { try await mapVM.saveClipListHandoff($0, requiringAuthenticatedSession: true) },
            succeeded: { list, counts in
                guard mapVM.sessionGeneration == generation,
                      PendingShareStore.load() == journal else { return }
                if counts.overCap == 0 {
                    PendingShareStore.clear(ifUnchanged: journal)
                    pendingClipListSave = nil
                    requiresListConfirmation = false
                }
                presentsClipListConfirmation = false
                handoffToastText = clipListHandoffToast(counts: counts, confirmedCount: list.items.count)
            },
            failed: { error in
                guard !(error is CancellationError) else { return }
                if error is SavePlaceLimitError { return }
                handoffToastText = languageSettings.localized(
                    english: "Couldn't save the list. Try again.",
                    traditionalChinese: "清單沒存好，請再試一次。",
                    simplifiedChinese: "清单没存好，请再试一次。",
                    japanese: "リストを保存できませんでした。もう一度お試しください。",
                    korean: "리스트를 저장하지 못했어요. 다시 시도해 주세요."
                )
            }
        )
        try? await Task.sleep(for: .seconds(3))
        if !listHandoffAttempt.isSaving, !listHandoffAttempt.canRetry, handoffToastText != nil {
            handoffToastText = nil
        }
    }

    private func clipListHandoffToast(counts: ClipListHandoffCounts, confirmedCount: Int) -> String {
        switch languageSettings.language {
        case .english:
            return ClipListHandoff.toastEnglish(counts: counts, confirmedCount: confirmedCount)
        case .traditionalChinese:
            return ClipListHandoff.toastTraditionalChinese(counts: counts, confirmedCount: confirmedCount)
        case .simplifiedChinese:
            if counts.newlySaved == 0, counts.alreadySaved > 0, counts.overCap == 0 {
                return "之前已收藏。"
            }
            if counts.overCap > 0 {
                return "已收藏 \(counts.newlySaved)／\(confirmedCount) 家，另有 \(counts.overCap) 家超过免费 \(counts.limit) 家上限。"
            }
            return "已从清单收藏 \(counts.newlySaved) 家。"
        case .japanese:
            if counts.newlySaved == 0, counts.alreadySaved > 0, counts.overCap == 0 {
                return "すでに保存済みです。"
            }
            if counts.overCap > 0 {
                return "\(confirmedCount) 件中 \(counts.newlySaved) 件を保存しました。\(counts.overCap) 件は無料上限（\(counts.limit) 件）を超えています。"
            }
            return "リストから \(counts.newlySaved) 件を保存しました。"
        case .korean:
            if counts.newlySaved == 0, counts.alreadySaved > 0, counts.overCap == 0 {
                return "이미 저장되어 있어요."
            }
            if counts.overCap > 0 {
                return "\(confirmedCount)곳 중 \(counts.newlySaved)곳을 저장했어요. \(counts.overCap)곳은 무료 한도(\(counts.limit)곳)를 초과했습니다."
            }
            return "리스트에서 \(counts.newlySaved)곳을 저장했어요."
        }
    }

    private func stagePlaceInPlan(_ place: Place, addingToTrip: Bool) {
        pendingReceiptMapDetail = nil
        incomingPlaceReceipt = nil
        mapDetailDrawerItem = nil
        isMapPanelExpanded = false
        pendingCaptureTripID = nil
        pendingOriginPlanCandidateID = nil
        presentAfterClearingExclusiveChrome(.plan)
    }

    private func transitionToPlanningDrawer(
        action: @escaping () async -> Void
    ) {
        fullScreenRoute = nil
        rootPath = SaveChromeNavigation.pathByOpening(.plan, currently: rootPath)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            openDrawer(.ask, tripID: nil)
            await Task.yield()
            await action()
        }
    }

    private func openPostcardDrawerUITestFixtureIfNeeded() {
#if DEBUG
        let arguments = ProcessInfo.processInfo.arguments

        if arguments.contains("--uitest-postcard-unsaved") {
            openMapDetail(.unsavedCandidate(SaveMapCandidate(
                id: "postcard-unsaved-fixture",
                title: "Tsukiji Outer Market",
                subtitle: "4 Chome-16-2 Tsukiji, Chuo City, Tokyo",
                latitude: 35.6655,
                longitude: 139.7707,
                category: .food,
                rating: 4.5,
                reviewCount: 18_420,
                sourceURL: "https://maps.apple.com/?q=Tsukiji+Outer+Market",
                sourcePlatform: .appleMaps,
                distanceMeters: 820,
                evidence: [
                    "Apple Maps POI",
                    "Search: Tokyo seafood market",
                    "Hours: 5:00 AM–2:00 PM",
                ]
            )))
            return
        }

        if arguments.contains("--uitest-postcard-social") {
            openMapDetail(.socialPlace(Place(
                id: UUID(uuidString: "7C4BFB3D-BA7C-4D62-B502-78222AD12E14")!,
                name: "Stereoscope Coffee",
                address: "4542 Beach Blvd, Buena Park, CA",
                latitude: 33.8937,
                longitude: -117.9992,
                category: .cafe,
                status: .wantToGo,
                rating: 4.7,
                note: "A calm coffee stop saved by people you follow.",
                sourcePlatform: .other,
                recommender: "Jerry's coffee list",
                googleRating: 4.6,
                createdAt: Date(timeIntervalSince1970: 1_721_865_600),
                visibility: .publicGuide,
                socialSignal: PlaceSocialSignal(
                    kind: .friendSaved,
                    lens: .friends,
                    friendNames: ["Jerry", "Mina"],
                    friendCount: 2,
                    saveCount: 42,
                    trendingRank: nil,
                    categoryRank: 3,
                    sourceLabel: "Jerry's team",
                    referrerId: "postcard-social-fixture",
                    referralCode: nil
                )
            )))
        }
#endif
    }

    private func runRapidChromeTransitionUITestFixtureIfNeeded() {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--uitest-rapid-chrome-transitions") else {
            return
        }

        presentExclusiveRootSheet()
        Task { @MainActor in
            // Give the first sheet one frame to begin presentation, then model
            // the rapid Passport -> Save taps that previously overlapped it.
            try? await Task.sleep(nanoseconds: 250_000_000)
            openPassport()
            try? await Task.sleep(nanoseconds: 20_000_000)
            presentExclusiveCover(.capture())
        }
#endif
    }

    private func handleRootSheetDismiss() {
        if suppressChromeDismissSideEffects {
            handleExclusiveChromeDismiss()
            return
        }
#if SAVVY_MAIN_APP
        if usesLivePlanningPreview, drawerLaunchRequest.target == .ask, mapDetailDrawerItem == nil {
            endCanceledExactSearchCorrection()
        }
#endif
        let pendingDetail = pendingReceiptMapDetail
        pendingReceiptMapDetail = nil
        incomingPlaceReceipt = nil
        pendingCaptureTripID = nil
        drawerVM.returnToCommands()
        guard let pendingDetail else {
            mapVM.clearSelectedMapObject()
            resumePendingOnboardingCaptureIfNeeded()
            notifyPresentationChromeDidClearIfIdle()
            return
        }

        guard selectedRootTab == .map, rootPath.isEmpty else {
            fullScreenRoute = .placeDetail(pendingDetail)
            return
        }

        mapDetailDrawerItem = pendingDetail

        Task { @MainActor in
            await Task.yield()
            drawerDetent = .medium
            isRootSheetPresented = true
        }
    }

    private func handleFullScreenDismiss() {
        if fullScreenRoute == nil {
            mapVM.selectedReviewCandidate = nil
        }
        if suppressChromeDismissSideEffects {
            handleExclusiveChromeDismiss()
            return
        }
#if SAVVY_MAIN_APP
        if let request = liveExactSearchReturnRequest {
            liveExactSearchReturnRequest = nil
            if isLivePreviewSessionCurrent, isExactSearchSessionActive,
               let clueID = exactSearchClueID,
               let clue = mapVM.reviewCandidates.first(where: { $0.id == clueID }),
               LiveLibraryReviewProjection.isPending(clue), incomingPlaceReceipt == nil {
                presentAfterClearingExclusiveChrome(.mapDrawer(request))
                return
            }
            if isLivePreviewSessionCurrent { endCanceledExactSearchCorrection() }
        }
#endif
        resumePendingOnboardingCaptureIfNeeded()
        notifyPresentationChromeDidClearIfIdle()
    }

    private func resumePendingOnboardingCaptureIfNeeded() {
        guard !suppressPendingOnboardingCaptureResume,
              !pendingOnboardingClue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              incomingPlaceReceipt == nil,
              fullScreenRoute == nil,
              !isRootSheetPresented
        else { return }

        Task { @MainActor in
            await Task.yield()
            guard !suppressPendingOnboardingCaptureResume,
                  !pendingOnboardingClue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  incomingPlaceReceipt == nil,
                  fullScreenRoute == nil,
                  !isRootSheetPresented
            else { return }
            fullScreenRoute = .capture()
        }
    }

    private var captureTripName: String? {
        guard let pendingCaptureTripID else { return nil }
        return tripStore.trips.first(where: { $0.id == pendingCaptureTripID })?.name
    }

    private func requestTripAssignment(for place: Place) {
        stagePlaceInPlan(place, addingToTrip: true)
    }

    private func refreshSelectedMapDetailPlace(from places: [Place]) {
        if case .savedPlace(let selectedPlace) = mapDetailDrawerItem,
           let updatedPlace = places.first(where: { $0.id == selectedPlace.id }),
           updatedPlace != selectedPlace {
            mapDetailDrawerItem = .savedPlace(updatedPlace)
        }

        if case .placeDetail(.savedPlace(let fullScreenPlace)) = fullScreenRoute,
           let updatedFullScreenPlace = places.first(where: { $0.id == fullScreenPlace.id }),
           updatedFullScreenPlace != fullScreenPlace {
            fullScreenRoute = .placeDetail(.savedPlace(updatedFullScreenPlace))
        }
    }
}

struct FriendShareReceiptView: View {
    private enum LoadState {
        case loading
        case loaded(SharedPlaceReceipt)
        case failed(SharedPlaceReceiptError)
    }

    private enum SaveState {
        case idle
        case saving
        case saved
        case alreadySaved
    }

    private enum ShareEdits {
        static let canvas = Color.white
        static let card = Color(hex: "F2F2F5")
        static let ink = Color(hex: "111111")
        static let muted = Color(hex: "6E6E73")
        static let hairline = Color(hex: "E5E5EA")
        static let errorInk = Color(hex: "FF4D6D")
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguageSettings) private var languageSettings
    let destination: SharedPlaceReceiptDestination
    let onSave: (SharedPlaceReceipt) async throws -> SharedPlaceSaveOutcome
    let initialReceiptForPreview: SharedPlaceReceipt?
    @State private var loadState: LoadState
    @State private var saveState: SaveState = .idle
    @State private var saveErrorMessage: String?
    @State private var retryCount = 0
    @State private var activeLoadID: UUID?
    @State private var activeSaveID: UUID?

    init(
        destination: SharedPlaceReceiptDestination,
        onSave: @escaping (SharedPlaceReceipt) async throws -> SharedPlaceSaveOutcome,
        initialReceiptForPreview: SharedPlaceReceipt? = nil
    ) {
        self.destination = destination
        self.onSave = onSave
        self.initialReceiptForPreview = initialReceiptForPreview
        if let initialReceiptForPreview {
            _loadState = State(initialValue: .loaded(initialReceiptForPreview))
        } else {
            _loadState = State(initialValue: .loading)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch loadState {
                case .loading:
                    loadingView
                case .loaded(let receipt):
                    receiptView(receipt)
                case .failed(let error):
                    errorView(error)
                }
            }
            .navigationTitle(localized(
                "Shared place",
                "好友分享",
                "好友分享",
                "共有された場所",
                "공유된 장소"
            ))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(ShareEdits.canvas, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(localized(
                        "Done",
                        "完成",
                        "完成",
                        "完了",
                        "완료"
                    )) { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShareEdits.ink)
                        .disabled(saveState == .saving)
                }
            }
        }
        .tint(ShareEdits.ink)
        .foregroundStyle(ShareEdits.ink)
        .preferredColorScheme(.light)
        .task(id: "\(destination.id):\(retryCount)") {
            guard initialReceiptForPreview == nil else { return }
            await loadReceipt()
        }
        .onDisappear {
            activeLoadID = nil
            activeSaveID = nil
        }
        .interactiveDismissDisabled(saveState == .saving)
    }

    private var loadingView: some View {
        VStack(spacing: 16) {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(ShareEdits.ink)
                Text(localized(
                    "Checking this Savvy link",
                    "正在檢查這個 Savvy 連結",
                    "正在检查这个 Savvy 链接",
                    "この Savvy リンクを確認中",
                    "Savvy 링크를 확인하는 중"
                ))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ShareEdits.ink)
                Text(
                    localized(
                        "Verifying the sender and place before showing a save action.",
                        "正在確認分享者與地點，再顯示儲存動作。",
                        "正在确认分享者和地点，再显示保存操作。",
                        "保存ボタンを表示する前に、送信者と場所を確認しています。",
                        "저장 버튼을 표시하기 전에 보낸 사람과 장소를 확인하고 있어요."
                    )
                )
                .font(.subheadline)
                .foregroundStyle(ShareEdits.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(ShareEdits.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(ShareEdits.hairline, lineWidth: 0.75)
            )
            .padding(.horizontal, 24)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("friendShareReceipt.loading")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShareEdits.canvas.ignoresSafeArea())
    }

    private func errorView(_ error: SharedPlaceReceiptError) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(ShareEdits.ink)
                .frame(width: 60, height: 60)
                .background(ShareEdits.card, in: Circle())
                .overlay(Circle().stroke(ShareEdits.hairline, lineWidth: 0.75))

            VStack(spacing: 6) {
                Text(localized(
                    "Could not open this place",
                    "無法打開這個地點",
                    "无法打开这个地点",
                    "この場所を開けませんでした",
                    "이 장소를 열 수 없습니다"
                ))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ShareEdits.ink)
                Text(errorMessage(error))
                    .font(.subheadline)
                    .foregroundStyle(ShareEdits.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)

            if case .shortLink = destination {
                Button {
                    retryCount += 1
                } label: {
                    Text(localized(
                        "Try Again",
                        "再試一次",
                        "再试一次",
                        "もう一度試す",
                        "다시 시도"
                    ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 46)
                        .background(ShareEdits.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShareEdits.canvas.ignoresSafeArea())
    }

    private func safeHeroPhotoURL(for receipt: SharedPlaceReceipt) -> URL? {
        for raw in receipt.payload.photoURLs {
            if let url = ShareRoutePayloadSanitizer.publicURL(from: raw),
               url.scheme?.lowercased() == "https" {
                return url
            }
        }
        return nil
    }

    private func receiptView(_ receipt: SharedPlaceReceipt) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Sender & Category badge row
                HStack(spacing: 8) {
                    if let sender = receipt.verifiedSenderLabel {
                        Label(localized(
                            "Shared by \(sender)",
                            "由 \(sender) 分享",
                            "由 \(sender) 分享",
                            "\(sender) さんが共有",
                            "\(sender)님이 공유함"
                        ), systemImage: "person.crop.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ShareEdits.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(ShareEdits.card, in: Capsule())
                            .overlay(Capsule().stroke(ShareEdits.hairline, lineWidth: 0.75))
                            .accessibilityIdentifier("friendShareReceipt.sender")
                    } else {
                        Label(localized(
                            "Shared place",
                            "分享的地點",
                            "分享的地点",
                            "共有された場所",
                            "공유된 장소"
                        ), systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ShareEdits.muted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(ShareEdits.card, in: Capsule())
                            .overlay(Capsule().stroke(ShareEdits.hairline, lineWidth: 0.75))
                    }

                    if !receipt.payload.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(receipt.payload.category)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ShareEdits.muted)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(ShareEdits.card, in: Capsule())
                            .overlay(Capsule().stroke(ShareEdits.hairline, lineWidth: 0.75))
                    }
                    Spacer(minLength: 0)
                }

                // Hero place photo when a safe HTTPS URL is present
                if let heroURL = safeHeroPhotoURL(for: receipt) {
                    AsyncImage(url: heroURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            ZStack {
                                ShareEdits.card
                                Image(systemName: "photo")
                                    .font(.title3)
                                    .foregroundStyle(ShareEdits.muted)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 196)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(ShareEdits.hairline, lineWidth: 0.75)
                    )
                    .accessibilityHidden(true)
                }

                // Place title & address
                VStack(alignment: .leading, spacing: 6) {
                    Text(receipt.payload.name)
                        .font(.system(size: 26, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(ShareEdits.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if !receipt.payload.address.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ShareEdits.muted)
                                .padding(.top, 2)
                                .accessibilityHidden(true)
                            Text(receipt.payload.address)
                                .font(.subheadline)
                                .foregroundStyle(ShareEdits.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let note = receipt.payload.note, !note.isEmpty {
                    receiptSection(
                        title: friendShareNoteTitle(receipt),
                        value: note,
                        icon: "quote.bubble"
                    )
                    .accessibilityIdentifier("friendShareReceipt.note")
                }

                VStack(alignment: .leading, spacing: 10) {
                    receiptSection(
                        title: localized(
                            "Original source",
                            "原始來源",
                            "原始来源",
                            "元の出典",
                            "원본 출처"
                        ),
                        value: receipt.payload.sourceLabel,
                        icon: "link"
                    )

                    if let sourceURL = receipt.payload.safeSourceURL {
                        Link(destination: sourceURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                Text(localized(
                                    "Open original source",
                                    "打開原始來源",
                                    "打开原始来源",
                                    "元の出典を開く",
                                    "원본 출처 열기"
                                ))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(ShareEdits.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(ShareEdits.card, in: Capsule())
                            .overlay(Capsule().stroke(ShareEdits.hairline, lineWidth: 0.75))
                        }
                    }
                }

                if receipt.verifiedSenderLabel != nil {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield")
                            .font(.caption.weight(.semibold))
                        Text(localized(
                            "Share record verified by Savvy. Saving stays private.",
                            "分享紀錄已由 Savvy 驗證；儲存後仍是私人記憶。",
                            "分享记录已由 Savvy 验证；保存后仍是私人记忆。",
                            "共有記録は Savvy で検証済みです。保存しても非公開のまま保たれます。",
                            "Savvy가 검증한 공유 기록이에요. 저장해도 나만 볼 수 있게 비공개로 유지됩니다."
                        ))
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(ShareEdits.muted)
                }

                VStack(spacing: 10) {
                    Button {
                        Task { await save(receipt) }
                    } label: {
                        HStack(spacing: 8) {
                            if saveState == .saving {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(Color.white)
                            } else {
                                Image(systemName: saveButtonIcon)
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(saveButtonTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(
                            saveState == .idle ? ShareEdits.ink : ShareEdits.ink.opacity(0.75),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .disabled(saveState != .idle)
                    .accessibilityIdentifier("friendShareReceipt.save")

                    if let saveErrorMessage {
                        Text(saveErrorMessage)
                            .font(.caption)
                            .foregroundStyle(ShareEdits.errorInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("friendShareReceipt.saveError")
                    }

                    if let mapsURL = receipt.payload.appleMapsURL {
                        Button {
                            openURL(mapsURL)
                        } label: {
                            Label(localized(
                                "Open in Maps",
                                "在地圖中打開",
                                "在地图中打开",
                                "マップで開く",
                                "지도에서 열기"
                            ), systemImage: "map")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ShareEdits.ink)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(ShareEdits.card, in: Capsule())
                                .overlay(Capsule().stroke(ShareEdits.hairline, lineWidth: 0.75))
                                .contentShape(Capsule())
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("friendShareReceipt.openMaps")
                    }
                }
                .padding(.top, 4)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background(ShareEdits.canvas.ignoresSafeArea())
    }

    private func receiptSection(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ShareEdits.muted)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(ShareEdits.ink)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(ShareEdits.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(ShareEdits.hairline, lineWidth: 0.75)
        )
    }

    private var saveButtonTitle: String {
        switch saveState {
        case .idle: return localized(
            "Save to my Savvy",
            "存到我的 Savvy",
            "存到我的 Savvy",
            "自分の Savvy に保存",
            "내 Savvy에 저장"
        )
        case .saving: return localized(
            "Saving…",
            "儲存中…",
            "保存中…",
            "保存中…",
            "저장 중…"
        )
        case .saved: return localized(
            "Saved privately",
            "已私人儲存",
            "已私人保存",
            "非公開で保存しました",
            "비공개로 저장됨"
        )
        case .alreadySaved: return localized(
            "Already saved",
            "已經存過",
            "已经存过",
            "保存済み",
            "이미 저장됨"
        )
        }
    }

    private var saveButtonIcon: String {
        switch saveState {
        case .idle: return "bookmark"
        case .saving: return "hourglass"
        case .saved: return "checkmark.circle.fill"
        case .alreadySaved: return "checkmark.circle"
        }
    }

    @MainActor
    private func loadReceipt() async {
        let loadID = UUID()
        let expectedDestination = destination
        activeLoadID = loadID
        activeSaveID = nil
        saveState = .idle
        saveErrorMessage = nil
        switch expectedDestination {
        case .embedded(let payload):
            guard activeLoadID == loadID else { return }
            loadState = .loaded(.embedded(payload))
        case .malformed:
            guard activeLoadID == loadID else { return }
            loadState = .failed(.malformedLink)
        case .shortLink(let url):
            loadState = .loading
            do {
                let receipt = try await SharedPlaceReceipt.resolve(from: url)
                guard !Task.isCancelled, activeLoadID == loadID else { return }
                loadState = .loaded(receipt)
                if let code = receipt.code {
                    guard !Task.isCancelled, activeLoadID == loadID else { return }
                    try? await SupabaseService.shared.recordFriendShareEvent(
                        code: code,
                        event: .receiptOpened,
                        failureReason: nil
                    )
                }
            } catch is CancellationError {
                return
            } catch let error as SharedPlaceReceiptError {
                guard !Task.isCancelled, activeLoadID == loadID else { return }
                loadState = .failed(error)
                if let code = SharedPlaceData.shortCode(from: url) {
                    guard !Task.isCancelled, activeLoadID == loadID else { return }
                    try? await SupabaseService.shared.recordFriendShareEvent(
                        code: code,
                        event: .openFailed,
                        failureReason: error.eventFailureReason
                    )
                }
            } catch {
                guard !Task.isCancelled, activeLoadID == loadID else { return }
                loadState = .failed(.invalidResponse)
                if let code = SharedPlaceData.shortCode(from: url) {
                    guard !Task.isCancelled, activeLoadID == loadID else { return }
                    try? await SupabaseService.shared.recordFriendShareEvent(
                        code: code,
                        event: .openFailed,
                        failureReason: .unknown
                    )
                }
            }
        }
    }

    @MainActor
    private func save(_ receipt: SharedPlaceReceipt) async {
        guard saveState == .idle,
              case .loaded(let currentReceipt) = loadState,
              currentReceipt.id == receipt.id
        else { return }
        let saveID = UUID()
        activeSaveID = saveID
        saveState = .saving
        saveErrorMessage = nil
        do {
            let outcome = try await onSave(receipt)
            guard !Task.isCancelled,
                  activeSaveID == saveID,
                  case .loaded(let currentReceipt) = loadState,
                  currentReceipt.id == receipt.id
            else { return }
            saveState = outcome.isDuplicate ? .alreadySaved : .saved
        } catch is SavePlaceLimitError {
            guard !Task.isCancelled,
                  activeSaveID == saveID,
                  case .loaded(let currentReceipt) = loadState,
                  currentReceipt.id == receipt.id
            else { return }
            saveState = .idle
            saveErrorMessage = nil
        } catch {
            guard !Task.isCancelled,
                  activeSaveID == saveID,
                  case .loaded(let currentReceipt) = loadState,
                  currentReceipt.id == receipt.id
            else { return }
            saveState = .idle
            saveErrorMessage = localized(
                "Couldn't save this verified share. It may have expired; refresh the receipt and try again.",
                "無法儲存這張已驗證的分享。連結可能已過期；請重新載入收據後再試。",
                "无法保存这张已验证的分享。链接可能已过期；请重新加载收据后再试。",
                "この検証済み共有を保存できませんでした。有効期限が切れている可能性があります。レシートを再読み込みしてもう一度お試しください。",
                "이 검증된 공유를 저장할 수 없어요. 만료되었을 수 있으니 영수증을 새로고침한 뒤 다시 시도해 주세요."
            )
        }
    }

    private func friendShareNoteTitle(_ receipt: SharedPlaceReceipt) -> String {
        let name = receipt.verifiedSenderLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copy = FriendShareNoteCopy.title(sender: receipt.verifiedSenderLabel)
        guard !name.isEmpty else {
            return localized(
                copy.english,
                copy.traditionalChinese,
                "分享备注",
                "共有メモ",
                "공유 메모"
            )
        }
        return localized(
            copy.english,
            copy.traditionalChinese,
            "\(name)的手写便条",
            "\(name)さんのメモ",
            "\(name)님의 메모"
        )
    }

    private func localized(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        languageSettings.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private func errorMessage(_ error: SharedPlaceReceiptError) -> String {
        let english = error.errorDescription ?? "The link is unavailable."
        switch error {
        case .malformedLink:
            return localized(
                english,
                "這個分享連結格式不正確。",
                "这个分享链接格式不正确。",
                "この共有リンクの形式が正しくありません。",
                "이 공유 링크 형식이 올바르지 않습니다."
            )
        case .missingAPIConfiguration:
            return localized(
                english,
                "Savvy 尚未設定好這個分享服務。",
                "Savvy 尚未配置好这个分享服务。",
                "Savvy の共有サービス設定が完了していません。",
                "Savvy의 공유 서비스 설정이 아직 완료되지 않았습니다."
            )
        case .networkUnavailable:
            return localized(
                english,
                "請檢查網路後再試一次。",
                "请检查网络后再试一次。",
                "ネットワーク接続を確認してもう一度お試しください。",
                "네트워크 연결을 확인한 후 다시 시도해 주세요."
            )
        case .missingOrExpired:
            return localized(
                english,
                "這個分享連結不存在或已過期。",
                "这个分享链接不存在或已过期。",
                "この共有リンクは存在しないか、有効期限が切れています。",
                "이 공유 링크가 존재하지 않거나 만료되었습니다."
            )
        case .serverUnavailable:
            return localized(
                english,
                "分享收據暫時無法使用。",
                "分享收据暂时无法使用。",
                "共有レシートは一時的に利用できません。",
                "공유 영수증을 일시적으로 사용할 수 없습니다."
            )
        case .invalidResponse:
            return localized(
                english,
                "Savvy 無法驗證這張分享收據。",
                "Savvy 无法验证这张分享收据。",
                "Savvy はこの共有レシートを検証できませんでした。",
                "Savvy에서 이 공유 영수증을 검증할 수 없습니다."
            )
        }
    }
}

struct NearbyReminderPermissionSheet: View {
    let language: AppLanguage
    let enable: () -> Void
    let decline: () -> Void

    var body: some View {
        SavvyPermissionSheet(
            title: SaveNearbyWakeupCopy.proactivePromptTitle(language: language),
            message: SaveNearbyWakeupCopy.proactivePromptMessage(language: language),
            primary: .init(title: SaveNearbyWakeupCopy.proactivePromptEnableButton(language: language),
                           id: "nearby.permission.enable", perform: enable),
            secondary: .init(title: SaveNearbyWakeupCopy.proactivePromptDismissButton(language: language),
                             id: "nearby.permission.decline", perform: decline)
        )
    }
}

/// One-time invitation after the user interactively saves their third place,
/// inviting them to enable on-device 200m nearby reminders without hunting in Profile.
private struct NearbyWakeupProactivePromptModifier: ViewModifier {
    let isProductionScope: Bool
    let ownerID: String?
    let authGeneration: Int?
    let placesProvider: () -> [Place]
    let language: AppLanguage
    let syncFailedPlaceName: String?
    let canPresentChrome: () -> Bool

    @ObservedObject private var nearbyWakeupManager = SaveNearbyWakeupManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var settleTask: Task<Void, Never>?

    private var canPresentNow: Bool {
        isProductionScope
            && scenePhase == .active
            && canPresentChrome()
            && !Self.hasActiveWindowModalPresentation
    }

    private static var hasActiveWindowModalPresentation: Bool {
#if canImport(UIKit)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .presentedViewController != nil
#else
        false
#endif
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: SaveFirstPlaceSavedNotification.didConfirmPlace)) { notification in
                guard isProductionScope,
                      let payload = SaveFirstPlaceSavedNotification.payload(from: notification) else {
                    return
                }
                if let authGeneration {
                    guard payload.ownerSubject == ownerID,
                          payload.sessionGeneration == authGeneration else {
                        return
                    }
                }
                let decision = nearbyWakeupManager.queueProactivePromptIfEligible(
                    savedPlacesCount: payload.savedPlaceCount,
                    isReviewerDemo: false
                )
                if decision == .eligible {
                    schedulePresentationAttempt(delayNanoseconds: 650_000_000)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: SaveFirstPlaceSavedNotification.chromeDidClear)) { _ in
                guard nearbyWakeupManager.hasPendingProactivePrompt else { return }
                schedulePresentationAttempt(delayNanoseconds: 450_000_000)
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, nearbyWakeupManager.hasPendingProactivePrompt else { return }
                schedulePresentationAttempt(delayNanoseconds: 450_000_000)
            }
            .onChange(of: syncFailedPlaceName) { _, newValue in
                guard newValue == nil, nearbyWakeupManager.hasPendingProactivePrompt else { return }
                schedulePresentationAttempt(delayNanoseconds: 450_000_000)
            }
            .onDisappear {
                settleTask?.cancel()
                settleTask = nil
            }
            .sheet(isPresented: Binding(
                get: { nearbyWakeupManager.isProactivePromptPresented },
                set: { if !$0 { nearbyWakeupManager.dismissProactivePrompt() } }
            )) {
                NearbyReminderPermissionSheet(language: language, enable: {
                    guard nearbyWakeupManager.isProactivePromptPresented else { return }
                    nearbyWakeupManager.dismissProactivePrompt()
                    SaveHaptics.tap()
                    let snapshotPlaces = placesProvider()
                    let snapshotOwnerID = ownerID
                    Task {
                        _ = await nearbyWakeupManager.acceptProactivePrompt(
                            places: snapshotPlaces,
                            ownerID: snapshotOwnerID,
                            currentLocation: LocationService.shared.currentLocation
                        )
                    }
                }, decline: nearbyWakeupManager.dismissProactivePrompt)
            }
    }

    private func schedulePresentationAttempt(delayNanoseconds: UInt64) {
        settleTask?.cancel()
        settleTask = Task { @MainActor in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            _ = await nearbyWakeupManager.presentPendingProactivePromptIfReady(
                savedPlacesCount: placesProvider().count,
                isReviewerDemo: false,
                canPresentNow: { canPresentNow }
            )
        }
    }
}

/// Map-search correction failures surface here instead of opening the stamp.
struct MapDrawerActionErrorAlert: ViewModifier {
    let title: String
    let okTitle: String
    let isEnabled: Bool
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(
            get: { isEnabled && message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button(okTitle) { message = nil }
        } message: {
            Text(message ?? "")
                .accessibilityIdentifier("map.drawer.actionError")
        }
    }
}

#Preview {
    ContentView()
        .environment(\.appLanguageSettings, AppLanguageSettings())
}
