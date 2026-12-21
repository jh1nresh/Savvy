import SwiftUI
import UIKit
import UserNotifications

#if DEBUG
import DebugBridgeCore
import DebugBridgeUI
#endif

/// Pure mapper converting a completed async share job into `PendingReviewCandidate`
/// rows for the existing `Plan to review` / `To review` confirmation flow.
/// Never creates confirmed `Place` records directly.
enum SaveAsyncJobReviewMapper {
    static func reviewCandidates(
        from job: ShareAsyncJobStatusResponse,
        ownerSubject: String?,
        now: Date = Date()
    ) -> [PendingReviewCandidate] {
        let sourceURL = job.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = job.caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = job.resolvedCandidates
        return candidates.compactMap { candidate -> PendingReviewCandidate? in
            let name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let quickFacts = candidate.quickFacts ?? (candidates.count == 1 ? job.quickFacts : nil)
            let joinedHours: String? = {
                if let weekday = quickFacts?.weekdayHours, !weekday.isEmpty {
                    return weekday.joined(separator: "\n")
                }
                return quickFacts?.hoursSummary
            }()
            let periods: [SavePlaceOpeningPeriod]? = quickFacts?.openingPeriods?.map {
                SavePlaceOpeningPeriod(day: $0.day, openMinutes: $0.openMinutes, closeMinutes: $0.closeMinutes)
            }
            var evidence = candidate.evidence
            let dishes = candidate.sanitizedDishes
            if !dishes.isEmpty {
                let dishLine = "Must-order dishes: \(dishes.joined(separator: ", "))"
                if !evidence.contains(dishLine) { evidence.append(dishLine) }
            }
            let refreshedAt: Date? = (joinedHours != nil || periods?.isEmpty == false || quickFacts?.reservable != nil || quickFacts?.bookingUrl != nil) ? now : nil
            return PendingReviewCandidate(
                ownerSubject: ownerSubject,
                candidateName: name,
                address: candidate.address,
                category: candidate.category,
                latitude: candidate.isVerified ? candidate.latitude : nil,
                longitude: candidate.isVerified ? candidate.longitude : nil,
                sourceURL: sourceURL?.isEmpty == false ? sourceURL : nil,
                sourceText: caption?.isEmpty == false ? caption : nil,
                evidence: evidence,
                confidence: candidate.confidence,
                missingInfo: candidate.missingInfo + ["User confirmation before saving as Map Stamp"],
                savedAt: now,
                isSourceOnly: false,
                reviewState: "unresolved_place_candidate",
                googlePlaceId: candidate.placeId,
                googleTypes: candidate.types ?? [],
                openingHours: joinedHours,
                weekdayHours: quickFacts?.weekdayHours,
                openingPeriods: periods,
                reservable: quickFacts?.reservable,
                bookingUrl: quickFacts?.bookingUrl,
                bookingProvider: quickFacts?.bookingProvider,
                hoursRefreshedAt: refreshedAt
            )
        }
    }
}

protocol SavePushTokenTransport {
    func registerDevicePushToken(_ deviceToken: String, platform: String, environment: String) async throws
    func unregisterDevicePushToken(_ deviceToken: String) async throws
}

extension SupabaseService: SavePushTokenTransport {}

/// Coordinates APNs device-token registration against `POST/DELETE /v0/devices/push-token`
/// while degrading cleanly on unsigned simulator builds when APNs registration fails.
@MainActor
final class SavePushTokenCoordinator {
    static let shared = SavePushTokenCoordinator()

    enum NotificationRegistrationAction: Equatable {
        case requestAuthorizationThenRegister
        case registerImmediately
        case skip
    }

    private(set) var lastDeviceTokenHex: String?
    private(set) var lastRegisteredPair: (userId: String, token: String)?
    private var inFlightRegistration: (id: UUID, userId: String, token: String, task: Task<Void, Never>)?
    private var unregisteringUserIds: Set<String> = []

    static var apnsEnvironment: String {
#if DEBUG
        return "sandbox"
#else
        return "production"
#endif
    }

    static func hexToken(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func registrationAction(
        for status: UNAuthorizationStatus,
        isAuthenticated: Bool,
        isReviewerDemo: Bool,
        isUITest: Bool
    ) -> NotificationRegistrationAction {
        guard isAuthenticated, !isReviewerDemo, !isUITest else { return .skip }
        switch status {
        case .notDetermined:
            return .requestAuthorizationThenRegister
        case .authorized, .provisional, .ephemeral:
            return .registerImmediately
        case .denied:
            return .skip
        @unknown default:
            return .skip
        }
    }

    func requestAuthorizationAndRegisterIfNeeded(
        notificationCenter: UNUserNotificationCenter = .current(),
        application: UIApplication = .shared,
        isUITest: Bool = ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--uitest") || $0 == "UI_TESTING" })
    ) async {
        let auth = PrivyAuthService.shared
        let isAuthenticated: Bool = {
            if case .authenticated = auth.authState { return auth.currentUserId != nil }
            return false
        }()
        let settings = await notificationCenter.notificationSettings()
        switch Self.registrationAction(
            for: settings.authorizationStatus,
            isAuthenticated: isAuthenticated,
            isReviewerDemo: auth.isReviewerDemo,
            isUITest: isUITest
        ) {
        case .requestAuthorizationThenRegister:
            do {
                let granted = try await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
                if granted {
                    application.registerForRemoteNotifications()
                }
            } catch {
                print("Savvy notification authorization failed: \(error.localizedDescription)")
            }
        case .registerImmediately:
            application.registerForRemoteNotifications()
        case .skip:
            break
        }
    }

    func didReceiveDeviceToken(_ tokenData: Data, triggerSync: Bool = true) {
        let hex = Self.hexToken(from: tokenData)
        guard !hex.isEmpty else { return }
        lastDeviceTokenHex = hex
        if triggerSync {
            Task { await syncIfAuthenticated() }
        }
    }

    func syncIfAuthenticated(
        userId overrideUserId: String? = nil,
        isAuthenticated overrideAuthenticated: Bool? = nil,
        isReviewerDemo overrideReviewerDemo: Bool? = nil,
        service: any SavePushTokenTransport = SupabaseService.shared
    ) async {
        let auth = PrivyAuthService.shared
        let authenticated: Bool = overrideAuthenticated ?? {
            if case .authenticated = auth.authState { return true }
            return false
        }()
        let reviewerDemo = overrideReviewerDemo ?? auth.isReviewerDemo
        let resolvedUserId = overrideUserId ?? auth.currentUserId
        guard authenticated,
              !reviewerDemo,
              let userId = resolvedUserId,
              !unregisteringUserIds.contains(userId),
              let token = lastDeviceTokenHex else {
            return
        }
        if let pending = inFlightRegistration {
            if pending.userId == userId, pending.token == token {
                await pending.task.value
                return
            }
            await pending.task.value
            guard !unregisteringUserIds.contains(userId), lastDeviceTokenHex == token else { return }
        }
        if let pair = lastRegisteredPair, pair.userId == userId, pair.token == token {
            return
        }
        let regID = UUID()
        let regTask = Task { @MainActor [weak self] in
            defer {
                if self?.inFlightRegistration?.id == regID {
                    self?.inFlightRegistration = nil
                }
            }
            do {
                try await service.registerDevicePushToken(token, platform: "ios", environment: Self.apnsEnvironment)
                self?.lastRegisteredPair = (userId: userId, token: token)
            } catch {
                print("Savvy APNs token registration skipped: \(error.localizedDescription)")
            }
        }
        inFlightRegistration = (id: regID, userId: userId, token: token, task: regTask)
        await regTask.value
    }

    func unregisterCurrentTokenIfNeeded(
        expectedUserId: String? = nil,
        service: any SavePushTokenTransport = SupabaseService.shared
    ) async {
        if let expectedUserId {
            unregisteringUserIds.insert(expectedUserId)
        }
        defer {
            if let expectedUserId {
                unregisteringUserIds.remove(expectedUserId)
            }
        }
        // Drain any in-flight registration POST for this account before evaluating
        // `lastRegisteredPair`, while the signing-out user's credentials are still valid.
        var drainedIDs: Set<UUID> = []
        while let pending = inFlightRegistration,
              !drainedIDs.contains(pending.id),
              expectedUserId == nil || pending.userId == expectedUserId {
            drainedIDs.insert(pending.id)
            await pending.task.value
        }
        guard let pair = lastRegisteredPair else { return }
        if let expectedUserId, pair.userId != expectedUserId { return }
        lastRegisteredPair = nil
        do {
            try await service.unregisterDevicePushToken(pair.token)
        } catch {
            print("Savvy APNs token unregistration skipped: \(error.localizedDescription)")
        }
    }

    func clearRegistrationIfMatches(userId: String) {
        if lastRegisteredPair?.userId == userId {
            lastRegisteredPair = nil
        }
    }

#if DEBUG
    func resetForTesting() {
        lastDeviceTokenHex = nil
        lastRegisteredPair = nil
        inFlightRegistration = nil
        unregisteringUserIds.removeAll()
    }
#endif
}

final class SaveAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var chainedNotificationDelegate: (any UNUserNotificationCenterDelegate)?

    enum NotificationTapRoute: Equatable {
        case asyncReviewJob(URL)
        case nearbyWakeup(UUID)
        case unhandled
    }

    /// Cold-launch buffer for APNs `share_async_job_ready` notification taps that arrive
    /// before SwiftUI attaches `.onReceive(SaveReviewJobNotification.didReceiveDeepLinkURL)`.
    @MainActor
    private(set) static var pendingReviewJobDeepLinkURL: URL?

    @MainActor
    static func bufferReviewJobDeepLink(_ url: URL) {
        pendingReviewJobDeepLinkURL = url
    }

    @MainActor
    static func consumePendingReviewJobDeepLinkURL() -> URL? {
        defer { pendingReviewJobDeepLinkURL = nil }
        return pendingReviewJobDeepLinkURL
    }

    static func presentationOptions(for userInfo: [AnyHashable: Any]) -> UNNotificationPresentationOptions? {
        if (userInfo["type"] as? String) == "share_async_job_ready" {
            return [.banner, .list, .sound]
        }
        if SaveNearbyWakeupPayload(userInfo: userInfo) != nil {
            return [.banner, .list, .sound]
        }
        return nil
    }

    static func resolveNotificationTapRoute(
        userInfo: [AnyHashable: Any],
        actionIdentifier: String
    ) -> NotificationTapRoute {
        guard actionIdentifier == UNNotificationDefaultActionIdentifier else {
            return .unhandled
        }
        if let raw = userInfo["deepLink"] as? String,
           let url = URL(string: raw),
           ShareAsyncJobDeepLink.jobID(from: url) != nil {
            return .asyncReviewJob(url)
        }
        if let jobID = userInfo["jobId"] as? String,
           let url = ShareAsyncJobDeepLink.url(for: jobID) {
            return .asyncReviewJob(url)
        }
        if let wakeupPayload = SaveNearbyWakeupPayload(userInfo: userInfo) {
            return .nearbyWakeup(wakeupPayload.placeID)
        }
        return .unhandled
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        if let existing = center.delegate, existing !== self {
            chainedNotificationDelegate = existing
        }
        center.delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            SavePushTokenCoordinator.shared.didReceiveDeviceToken(deviceToken)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Unsigned simulator builds and denied permissions land here cleanly without crashing.
        print("Savvy APNs registration unavailable: \(error.localizedDescription)")
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        if let options = Self.presentationOptions(for: userInfo) {
            completionHandler(options)
            return
        }
        if let chained = chainedNotificationDelegate,
           chained.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))) {
            chained.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
            return
        }
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        switch Self.resolveNotificationTapRoute(userInfo: userInfo, actionIdentifier: response.actionIdentifier) {
        case .asyncReviewJob(let deepLinkURL):
            Task { @MainActor in
                Self.bufferReviewJobDeepLink(deepLinkURL)
                NotificationCenter.default.post(
                    name: SaveReviewJobNotification.didReceiveDeepLinkURL,
                    object: deepLinkURL
                )
            }
            completionHandler()
            return
        case .nearbyWakeup:
            if let wakeupPayload = SaveNearbyWakeupPayload(userInfo: userInfo) {
                Task { @MainActor in
                    SaveNearbyWakeupManager.shared.handleNotificationTap(userInfo: wakeupPayload.userInfo)
                }
            }
            completionHandler()
            return
        case .unhandled:
            break
        }
        if let chained = chainedNotificationDelegate,
           chained.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))) {
            chained.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler)
            return
        }
        completionHandler()
    }
}

private struct DeferredAccountScopedLink: Equatable {
    let id: UUID
    let url: URL
    var ownerGeneration: Int?
}

#if DEBUG
/// UI-test appearance must be applied before first paint. `XCUIDevice.appearance`
/// is ignored on some CI simulators; `-AppleInterfaceStyle` plus this hook
/// force `overrideUserInterfaceStyle` and SwiftUI `preferredColorScheme`.
private struct UITestAppearanceOverride: ViewModifier {
    private let scheme: ColorScheme?
    private let style: UIUserInterfaceStyle

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--uitest-force-dark") || arguments.contains("--uitest-dark") {
            scheme = .dark
            style = .dark
        } else if arguments.contains("--uitest-force-light") {
            scheme = .light
            style = .light
        } else {
            scheme = nil
            style = .unspecified
        }
    }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(scheme)
            .background(UITestWindowAppearanceSetter(style: style))
    }
}

private struct UITestWindowAppearanceSetter: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        apply(from: uiView)
        DispatchQueue.main.async { apply(from: uiView) }
    }

    private func apply(from view: UIView) {
        guard style != .unspecified else { return }
        view.window?.overrideUserInterfaceStyle = style
        view.window?.rootViewController?.overrideUserInterfaceStyle = style
    }
}
#endif

/// Persists starter spots tapped during Onboarding Step 3 so the browse-first
/// app shell can carry over the user's first-save count into the sync prompt.
nonisolated enum SavvyOnboardingStarterStore {
    static let defaultsKey = "savvy.onboardingStarterSpotIDs"

    static func load(userDefaults: UserDefaults = .standard) -> [String] {
        userDefaults.stringArray(forKey: defaultsKey) ?? []
    }

    static func save(spotIDs: [String], userDefaults: UserDefaults = .standard) {
        let unique = Array(NSOrderedSet(array: spotIDs).compactMap { $0 as? String })
        if unique.isEmpty {
            userDefaults.removeObject(forKey: defaultsKey)
        } else {
            userDefaults.set(unique, forKey: defaultsKey)
        }
    }

    static func clear(userDefaults: UserDefaults = .standard) {
        userDefaults.removeObject(forKey: defaultsKey)
    }
}

/// Pure routing contract for the unauthenticated onboarding -> sign-in flow.
/// Signed-in accounts bypass this entirely; unauthenticated users land on the
/// 3-step real-photo `OnboardingView` first and advance to `SignInView` upon completion.
nonisolated enum SavvyUnauthenticatedEntryRoute: Equatable, Sendable {
    case oneLineWelcome
    case signIn(canGoBackToWelcome: Bool)

    static func resolve(
        hasCompletedOneLineWelcome: Bool,
        forceOnboardingForUITests: Bool = false
    ) -> Self {
        if forceOnboardingForUITests || !hasCompletedOneLineWelcome {
            return .oneLineWelcome
        }
        return .signIn(canGoBackToWelcome: true)
    }

    /// Never flash onboarding before `PrivyAuthService.restoreSession()` resolves:
    /// Keychain sessions survive reinstalls and UserDefaults resets, so checking
    /// `hasCompletedOnboarding` while `authState == .unknown` flashes `OnboardingView`
    /// for already-signed-in accounts. Hold on `AuthLoadingView` until auth resolves,
    /// except when a UI test explicitly passes `--uitest-reset-onboarding`.
    static func shouldShowWelcomeBeforeAuthResolves(
        hasCompletedOnboarding: Bool,
        forceOnboardingForUITests: Bool = false
    ) -> Bool {
        forceOnboardingForUITests
    }

    static func shouldShowOnboarding(
        isAuthenticated: Bool,
        isAuthUnknown: Bool,
        hasCompletedOnboarding: Bool,
        hasCompletedOneLineWelcome: Bool,
        forceOnboardingForUITests: Bool = false
    ) -> Bool {
        guard !isAuthenticated else { return false }
        if isAuthUnknown {
            return shouldShowWelcomeBeforeAuthResolves(
                hasCompletedOnboarding: hasCompletedOnboarding,
                forceOnboardingForUITests: forceOnboardingForUITests
            )
        }
        return resolve(
            hasCompletedOneLineWelcome: hasCompletedOneLineWelcome,
            forceOnboardingForUITests: forceOnboardingForUITests
        ) == .oneLineWelcome
    }

    /// Presents the dismissible onboarding Pro offer once right after a newly
    /// onboarded, authenticated, non-Pro user confirms their first real saved
    /// place (`savedPlaceCount >= 1`). Never fires cold at 0 saved places right
    /// after sign-in, never interrupts already-Pro accounts, and never ambushes
    /// returning accounts that already had saved places (`previousSavedPlaceCount > 0`).
    static func shouldPresentPostOnboardingPaywall(
        hasSeenOnboardingPaywall: Bool,
        isReplay: Bool = false,
        isAuthenticated: Bool = true,
        savedPlaceCount: Int,
        previousSavedPlaceCount: Int = 0,
        isPro: Bool = false
    ) -> Bool {
        isAuthenticated && !isReplay && !hasSeenOnboardingPaywall && !isPro
            && previousSavedPlaceCount == 0
            && savedPlaceCount >= 1
    }
}

/// Authoritative entitlement snapshot used to gate the one-time post-onboarding
/// paywall so returning Pro accounts are never ambushed before server verification.
nonisolated struct SavvyPostOnboardingEntitlementSnapshot: Equatable, Sendable {
    let hasAuthoritativeTier: Bool
    let tier: SaveProTier
    let storeKitVerifiedTier: SaveProTier?
    let isRefreshing: Bool

    var hasProAccess: Bool {
        tier.allowsUnlimitedSavedPlaces
            || (storeKitVerifiedTier?.allowsUnlimitedSavedPlaces ?? false)
    }
}

nonisolated enum SavvyPostOnboardingPaywallDecision: Equatable, Sendable {
    case present
    case deferUntilReady
    case suppressPermanently
}

/// Race-free post-onboarding paywall gate: never presents until BOTH
/// `AccountSessionGate` has verified the active session AND `SaveEntitlementStore.refresh()`
/// has resolved an authoritative `.free` verdict for that session.
@MainActor
enum SavvyPostOnboardingPaywallGate {
    static func evaluate(
        isAuthenticated: Bool,
        isAccountVerified: Bool,
        isReviewerDemo: Bool,
        isReplay: Bool = false,
        hasSeenOnboardingPaywall: Bool,
        pendingPostOnboardingPaywall: Bool,
        savedPlaceCount: Int,
        previousSavedPlaceCount: Int,
        entitlement: SavvyPostOnboardingEntitlementSnapshot
    ) -> SavvyPostOnboardingPaywallDecision {
        guard isAuthenticated, !isReviewerDemo else {
            return .deferUntilReady
        }
        if isReplay || hasSeenOnboardingPaywall || !pendingPostOnboardingPaywall {
            return .suppressPermanently
        }
        if previousSavedPlaceCount > 0 || entitlement.hasProAccess {
            return .suppressPermanently
        }
        guard isAccountVerified else {
            return .deferUntilReady
        }
        guard entitlement.hasAuthoritativeTier, !entitlement.isRefreshing else {
            return .deferUntilReady
        }
        let isPro = entitlement.hasProAccess
        guard SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            isReplay: isReplay,
            isAuthenticated: isAuthenticated,
            savedPlaceCount: savedPlaceCount,
            previousSavedPlaceCount: previousSavedPlaceCount,
            isPro: isPro
        ) else {
            return .deferUntilReady
        }
        return .present
    }

    static func resolve(
        isAuthenticated: Bool,
        isAccountVerified: Bool,
        isReviewerDemo: Bool,
        isReplay: Bool = false,
        hasSeenOnboardingPaywall: Bool,
        pendingPostOnboardingPaywall: Bool,
        savedPlaceCount: Int,
        previousSavedPlaceCount: Int,
        isSessionStillCurrent: () -> Bool = { true },
        readEntitlement: () -> SavvyPostOnboardingEntitlementSnapshot,
        refreshEntitlement: () async -> Void
    ) async -> SavvyPostOnboardingPaywallDecision {
        let before = readEntitlement()
        if isReplay || hasSeenOnboardingPaywall || !pendingPostOnboardingPaywall
            || previousSavedPlaceCount > 0 || before.hasProAccess {
            return .suppressPermanently
        }
        guard isAuthenticated, !isReviewerDemo, isAccountVerified else {
            return .deferUntilReady
        }
        if !before.hasAuthoritativeTier {
            if before.isRefreshing {
                return .deferUntilReady
            }
            await refreshEntitlement()
        }
        guard isSessionStillCurrent() else {
            return .deferUntilReady
        }
        let after = readEntitlement()
        return evaluate(
            isAuthenticated: isAuthenticated,
            isAccountVerified: isAccountVerified,
            isReviewerDemo: isReviewerDemo,
            isReplay: isReplay,
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            pendingPostOnboardingPaywall: pendingPostOnboardingPaywall,
            savedPlaceCount: savedPlaceCount,
            previousSavedPlaceCount: previousSavedPlaceCount,
            entitlement: after
        )
    }
}

/// Cross-surface notification contract for user-confirmed place saves so the
/// root app shell can defer the one-time onboarding Pro offer until the user's
/// first real save finishes and active save sheets have dismissed.
nonisolated enum SaveFirstPlaceSavedNotification {
    static let didConfirmPlace = Notification.Name("save.didConfirmPlace")
    static let chromeDidClear = Notification.Name("save.presentationChromeDidClear")

    struct Payload: Equatable, Sendable {
        let savedPlaceCount: Int
        let previousSavedPlaceCount: Int
        let ownerSubject: String?
        let sessionGeneration: Int
    }

    static func payload(from notification: Notification) -> Payload? {
        notification.object as? Payload
    }
}

@main
struct SaveApp: App {
    @UIApplicationDelegateAdaptor(SaveAppDelegate.self) private var appDelegate
    @StateObject private var authService = PrivyAuthService.shared
    @StateObject private var languageSettings: AppLanguageSettings
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage("savvy.hasCompletedOneLineWelcome") private var hasCompletedOneLineWelcome = false
    @AppStorage("savvy.hasSeenOnboardingPaywall") private var hasSeenOnboardingPaywall = false
    @AppStorage("savvy.pendingPostOnboardingPaywall") private var pendingPostOnboardingPaywall = false
    @State private var firstSaveSource: OnboardingSocialSource?
    @State private var postOnboardingPaywallReadyToPresent = false
    @State private var pendingPostOnboardingSavedCounts: (saved: Int, previous: Int)?
    @State private var isEvaluatingPostOnboardingPaywall = false
    @State private var showsPostOnboardingPaywall = false
    @AppStorage(
        "pendingFriendShareURL",
        store: UserDefaults(suiteName: "group.com.wanderly.app")
    ) private var pendingFriendShareURL = ""
    @State private var incomingPlaceReceipt: SharedPlaceReceiptDestination?
    @State private var requiresShareConfirmation = false
    @State private var requiresListConfirmation = false
    @State private var pendingClipListSave: SaveCollaborativeList?
    @State private var openedTrip: SharedTripData?
    @State private var openedList: SaveCollaborativeList?
    @State private var openedReferral: SaveReferralProfile?
    @State private var linkErrorTitle: String?
    @State private var linkErrorMessage: String?
    @State private var verifiedAccountGeneration: Int?
    @State private var deferredAccountScopedLink: DeferredAccountScopedLink?
    @State private var accountScopedURLProcessingID: UUID?
    @State private var lastAccountUserId: String?
    @State private var minimumOpeningAnimationCompleted = false
    @State private var previewOpeningStartedAt: Double?
    /// Resume drafts from earlier releases and unfinished signed-in captures.
    @AppStorage("pendingOnboardingClue") private var pendingOnboardingClue = ""
    /// Empty until the first verified account receives the clue. Once claimed,
    /// another account must never see or import that unfinished private text.
    @AppStorage("pendingOnboardingClueOwnerID") private var pendingOnboardingClueOwnerID = ""
#if DEBUG
    @State private var smokeHarnessActive = SaveSmokeHarness.isLaunchEnabled
    private let relatedSourcesHarnessActive = SaveSmokeHarness.isRelatedSourcesLaunchEnabled
    @State private var forceOnboardingForUITests = ProcessInfo.processInfo.arguments.contains("--uitest-reset-onboarding")
    private let stampFeedFixtureActive = ProcessInfo.processInfo.arguments.contains("--uitest-stamp-feed-fixture")
    private let photoAttributionEvidenceActive = GooglePlacesPhotoAttributionEvidence.isLaunchEnabled
#endif

    private let supabaseService = SupabaseService.shared
    private let pendingImportService = PendingPlaceImportService.shared
    private let accountScopedURLMaxBytes = 8 * 1024

    private var minimumOpeningAnimationDuration: UInt64 {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-hold-opening") {
            return 8_000_000_000
        }
#endif
        return 3_200_000_000
    }

    init() {
        let launchDefaults = SaveInkLaunch.defaults
#if DEBUG
        if let qaLang = SavvyQALaunchMode.requestedLanguage(arguments: ProcessInfo.processInfo.arguments) {
            launchDefaults.set(qaLang.rawValue, forKey: "save.appLanguage")
        }
#endif
        _languageSettings = StateObject(wrappedValue: AppLanguageSettings(userDefaults: launchDefaults))

        // Generous shared image/network cache so place photos load once then
        // render instantly on every subsequent open.
        URLCache.shared = URLCache(
            memoryCapacity: 50 * 1024 * 1024,
            diskCapacity: 200 * 1024 * 1024
        )
        SaveFunnelAnalytics.shared.track(.appFirstOpen)
        SaveNearbyWakeupNotificationDelegate.shared.install()
#if DEBUG
        DebugBridgeUIWiring.installAll()
        DebugBridgeManager.shared.start(
            appState: DebugQAState.shared,
            register: DebugQAStateAccessor.register
        )
#if SAVVY_MAIN_APP && targetEnvironment(simulator)
        let permitsLegacyTestMutations = !LivePlanningReviewFixture.hasLaunchIntent(arguments: ProcessInfo.processInfo.arguments)
#else
        let permitsLegacyTestMutations = true
#endif
        if permitsLegacyTestMutations {
            ReviewDemoStorage.resetUITestStorageIfRequested()
            // UI tests cannot use "-hasCompletedOnboarding NO": NSArgumentDomain outranks
            // the persistent domain, so the in-app write back to true would never be read.
            if ProcessInfo.processInfo.arguments.contains("--uitest-reset-onboarding") {
                UserDefaults.standard.removeObject(forKey: "hasCompletedOnboarding")
                UserDefaults.standard.removeObject(forKey: "savvy.hasCompletedOneLineWelcome")
                UserDefaults.standard.removeObject(forKey: "savvy.hasSeenOnboardingPaywall")
                UserDefaults.standard.removeObject(forKey: "savvy.pendingPostOnboardingPaywall")
                UserDefaults.standard.removeObject(forKey: "pendingOnboardingClue")
                UserDefaults.standard.removeObject(forKey: "pendingOnboardingClueOwnerID")
                OnboardingBacklogTier.clear()
                SavvyOnboardingStarterStore.clear()
                ClipAppleAccountStore.clear()
            }
            // Keep the first-run map coachmark tour out of UI tests / smoke runs so
            // it never traps focus over the map under test.
            if ProcessInfo.processInfo.arguments.contains("--skip-map-tour") {
                UserDefaults.standard.set(true, forKey: "hasSeenMapTour")
            }
            // Screenshot/UI-test rail: jump straight past onboarding so the sign-in
            // screen (and the review-demo flow behind it) is immediately reachable.
            if ProcessInfo.processInfo.arguments.contains("--uitest-complete-onboarding") {
                UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
                UserDefaults.standard.set(true, forKey: "savvy.hasCompletedOneLineWelcome")
                UserDefaults.standard.set(true, forKey: "savvy.hasSeenOnboardingPaywall")
                UserDefaults.standard.removeObject(forKey: "savvy.pendingPostOnboardingPaywall")
                UserDefaults.standard.removeObject(forKey: "pendingOnboardingClue")
                UserDefaults.standard.removeObject(forKey: "pendingOnboardingClueOwnerID")
                OnboardingBacklogTier.clear()
                SavvyOnboardingStarterStore.clear()
                ClipAppleAccountStore.clear()
            }
            // After an intentional backend identity rebuild (new account-ref
            // secret), stored refs can never match and the recovery screen has no
            // forward path. Clearing the ref makes the next sign-in first-time;
            // the local vault is untouched.
            if ProcessInfo.processInfo.arguments.contains("--uitest-reset-account-gate") {
                try? KeychainAccountReferenceStore.shared.clear()
                ClipAppleAccountStore.clear()
            }
        }
#endif
    }

    var body: some Scene {
        WindowGroup {
#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
            if LivePlanningReviewFixture.hasLaunchIntent(arguments: ProcessInfo.processInfo.arguments) {
                LivePlanningReviewFixtureRoot()
            } else {
                standardWindowContent
            }
#else
            standardWindowContent
#endif
        }
    }

    /// The isolated simulator rail does not register private share/URL/account
    /// listeners. Ordinary launches keep the same window content and handlers.
    private var standardWindowContent: some View {
        Group {
            rootContent
        }
        .environment(\.appLanguageSettings, languageSettings)
        .environment(\.locale, languageSettings.locale)
        .preferredColorScheme(.light)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                SaveAIConsentStore.shared.reloadFromStorage()
                languageSettings.refreshSystemLanguage()
                schedulePostOnboardingPaywallPresentationIfReady()
                if !SavvyPendingTrialReminderIntentStore.hasActiveForegroundPaywallHost {
                    let activeOwner = SaveEntitlementSession.current.owner
                    Task {
                        _ = await SavvyPendingTrialReminderIntentStore.retryAwaitingPermissionIfNeeded(
                            owner: activeOwner
                        )
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            languageSettings.refreshSystemLanguage()
        }
#if DEBUG
        .modifier(UITestAppearanceOverride())
#endif
        .onAppear(perform: restorePendingShare)
        .onChange(of: incomingPlaceReceipt?.id) { _, receiptID in
            if receiptID == nil {
                pendingFriendShareURL = ""
                // Closing a preview is not confirmation or dismissal of its
                // durable Clip journal. Relaunch can offer it again.
            }
        }
        .onOpenURL(perform: handleIncomingURL)
        .onReceive(NotificationCenter.default.publisher(for: SaveReviewJobNotification.didReceiveDeepLinkURL)) { notification in
            let buffered = SaveAppDelegate.consumePendingReviewJobDeepLinkURL()
            guard let url = (notification.object as? URL) ?? buffered else { return }
            handleIncomingURL(url)
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL else { return }
            handleIncomingURL(url)
        }
        .onChange(of: authService.sessionGeneration) { _, generation in
            handleAccountGenerationChange(generation)
        }
        .alert(linkAlertTitle, isPresented: Binding(
            get: { openedTrip != nil || openedList != nil || openedReferral != nil || linkErrorMessage != nil },
            set: {
                if !$0 {
                    openedTrip = nil
                    openedList = nil
                    openedReferral = nil
                    linkErrorTitle = nil
                    linkErrorMessage = nil
                }
            }
        )) {
            Button(languageSettings.text(.ok)) {
                openedTrip = nil
                openedList = nil
                openedReferral = nil
                linkErrorTitle = nil
                linkErrorMessage = nil
            }
        } message: {
            if let linkErrorMessage {
                Text(linkErrorMessage)
            } else if let openedReferral {
                Text(referralReadyMessage(openedReferral))
            } else if let openedList {
                Text(listReadyMessage(openedList))
            } else if let openedTrip {
                Text(String(
                    format: languageSettings.text(.tripLinkMessage),
                    openedTrip.name,
                    openedTrip.stops.count
                ))
            }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
#if DEBUG
        if let qaMode = SavvyQALaunchMode.resolve(arguments: ProcessInfo.processInfo.arguments) {
            SavvyQALaunchView(mode: qaMode)
        } else if photoAttributionEvidenceActive {
            GooglePlacesPhotoAttributionEvidenceView()
        } else if stampFeedFixtureActive {
            SaveStampFeedFixtureView()
        } else if relatedSourcesHarnessActive {
            SaveRelatedSourcesHarnessView()
        } else if smokeHarnessActive {
            SaveSmokeHarnessView()
        } else {
            productRoot
        }
#else
        productRoot
#endif
    }

    @ViewBuilder
    private var productRoot: some View {
        standardRootContent
            .environment(\.savvyOpeningStart, previewOpeningStartedAt)
            .onReceive(NotificationCenter.default.publisher(for: SaveFirstPlaceSavedNotification.didConfirmPlace)) { notification in
                if let payload = SaveFirstPlaceSavedNotification.payload(from: notification),
                   payload.ownerSubject == authService.currentUserId,
                   payload.sessionGeneration == authService.sessionGeneration {
                    firstSaveSource = nil
                }
                handleConfirmedPlaceSave(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: SaveFirstPlaceSavedNotification.chromeDidClear)) { _ in
                schedulePostOnboardingPaywallPresentationIfReady()
            }
            .onReceive(NotificationCenter.default.publisher(for: .saveEntitlementDidRefresh)) { _ in
                schedulePostOnboardingPaywallPresentationIfReady()
            }
            .fullScreenCover(isPresented: $showsPostOnboardingPaywall) {
                SavvyPaywallView(
                    trigger: .onboardingOffer,
                    onDismiss: { showsPostOnboardingPaywall = false },
                    onPurchaseSuccess: { showsPostOnboardingPaywall = false }
                )
                .environment(\.appLanguageSettings, languageSettings)
            }
    }

    @ViewBuilder
    private var standardRootContent: some View {
        if case .authenticated = authService.authState {
            AuthenticatedRootView(
                sessionGeneration: authService.sessionGeneration,
                sessionOrigin: authService.sessionOrigin,
                pendingOnboardingClue: $pendingOnboardingClue,
                pendingOnboardingClueOwnerID: $pendingOnboardingClueOwnerID,
                incomingPlaceReceipt: $incomingPlaceReceipt,
                requiresShareConfirmation: $requiresShareConfirmation,
                requiresListConfirmation: $requiresListConfirmation,
                pendingClipListSave: $pendingClipListSave,
                onVerificationChanged: updateVerifiedAccount
            )
            .environmentObject(authService)
            .environment(\.firstSaveSource, firstSaveSource)
            .onDisappear { firstSaveSource = nil }
            .onChange(of: authService.currentUserId) { _, _ in firstSaveSource = nil }
            .onAppear(perform: syncAuthenticatedFunnelAndOnboardingPaywall)
        } else if shouldShowOnboarding {
            OnboardingView(
                isReplay: false,
                showsProPreviewOption: false,
                onRequestPaywall: {},
                onSelectSource: { firstSaveSource = $0 },
                onComplete: {
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 0.28)) {
                        hasCompletedOnboarding = true
                        hasCompletedOneLineWelcome = true
                        if !hasSeenOnboardingPaywall {
                            pendingPostOnboardingPaywall = true
                        }
#if DEBUG
                        forceOnboardingForUITests = false
#endif
                        minimumOpeningAnimationCompleted = false
                        previewOpeningStartedAt = nil
                    }
                }
            )
            .transition(.opacity)
        } else if shouldShowOpeningAnimation {
            AuthLoadingView(showsOpeningAnimation: isForcedOpeningUITest)
                .task {
                    await completeMinimumOpeningAnimation()
                }
        } else {
            switch authService.authState {
            case .unknown:
                AuthLoadingView()
            case .unauthenticated:
                SignInView(onBack: {
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 0.28)) {
                        hasCompletedOneLineWelcome = false
                    }
                })
                .environmentObject(authService)
                .transition(.opacity)
            case .authenticated:
                EmptyView()
            }
        }
    }

    private var shouldShowOnboarding: Bool {
#if DEBUG
        let forceOnboarding = forceOnboardingForUITests
#else
        let forceOnboarding = false
#endif
        return SavvyUnauthenticatedEntryRoute.shouldShowOnboarding(
            isAuthenticated: authService.isAuthenticated,
            isAuthUnknown: authService.authState == .unknown,
            hasCompletedOnboarding: hasCompletedOnboarding,
            hasCompletedOneLineWelcome: hasCompletedOneLineWelcome,
            forceOnboardingForUITests: forceOnboarding
        )
    }

    private var isForcedOpeningUITest: Bool {
#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("--uitest-freeze-opening") || args.contains("--uitest-hold-opening")
#else
        return false
#endif
    }

    private var shouldShowOpeningAnimation: Bool {
        authService.authState == .unknown || (isForcedOpeningUITest && !minimumOpeningAnimationCompleted)
    }

    @MainActor
    private func completeMinimumOpeningAnimation() async {
        guard isForcedOpeningUITest, !minimumOpeningAnimationCompleted else { return }
        if previewOpeningStartedAt == nil { previewOpeningStartedAt = CACurrentMediaTime() }
#if DEBUG
        // Screenshot evidence must not race the normal eight-second test hold.
        if ProcessInfo.processInfo.arguments.contains("--uitest-freeze-opening") { return }
#endif
        try? await Task.sleep(nanoseconds: minimumOpeningAnimationDuration)
        minimumOpeningAnimationCompleted = true
    }

    private func handleIncomingURL(_ url: URL) {
#if DEBUG
        if SaveSmokeHarness.isSmokeURL(url) {
            smokeHarnessActive = true
            return
        }
#endif
        if ShareAsyncJobDeepLink.jobID(from: url) != nil {
            requiresShareConfirmation = false
            deferredAccountScopedLink = DeferredAccountScopedLink(
                id: UUID(),
                url: url,
                ownerGeneration: isCurrentAccountVerified ? authService.sessionGeneration : nil
            )
            accountScopedURLProcessingID = nil
            processDeferredAccountURLIfVerified()
            return
        }

        if SaveSharedListPayload.isListLink(url) {
            guard let accepted = ClipListHandoff.acceptedListURL(
                pending: PendingShareStore.load(),
                incomingURL: url
            ) else { return }
            requiresShareConfirmation = false
            deferredAccountScopedLink = DeferredAccountScopedLink(
                id: UUID(),
                url: accepted,
                ownerGeneration: isCurrentAccountVerified ? authService.sessionGeneration : nil
            )
            accountScopedURLProcessingID = nil
            processDeferredAccountURLIfVerified()
            return
        }

        if SaveReferralLink.target(from: url) != nil {
            guard url.absoluteString.utf8.count <= accountScopedURLMaxBytes else { return }
            requiresShareConfirmation = false
            deferredAccountScopedLink = DeferredAccountScopedLink(
                id: UUID(),
                url: url,
                ownerGeneration: isCurrentAccountVerified ? authService.sessionGeneration : nil
            )
            accountScopedURLProcessingID = nil
            processDeferredAccountURLIfVerified()
            return
        }

        if isPlaceLink(url) {
            guard url.absoluteString.utf8.count <= ShareRoutePayloadLimits.pendingPlaceURLMaxBytes else {
                pendingFriendShareURL = ""
                // A malformed new link does not acknowledge an existing intent.
                incomingPlaceReceipt = .malformed(url)
                return
            }
            pendingFriendShareURL = url.absoluteString
            requiresListConfirmation = false
            requiresShareConfirmation = ClipPlaceHandoff.shouldConfirmPlace(
                pending: PendingShareStore.load(),
                incomingURL: url
            )
            if let place = SharedPlaceData.from(url: url) {
                incomingPlaceReceipt = .embedded(place)
            } else if SharedPlaceData.shortCode(from: url) != nil {
                incomingPlaceReceipt = .shortLink(url)
            } else {
                incomingPlaceReceipt = .malformed(url)
            }
            return
        }

        if isTripLink(url), let trip = SharedTripData.from(url: url) {
            openedTrip = trip
            return
        }

    }

    @MainActor
    private func updateVerifiedAccount(sourceGeneration: Int, verifiedGeneration: Int?) {
        guard sourceGeneration == authService.sessionGeneration else { return }
        verifiedAccountGeneration = verifiedGeneration
        if verifiedGeneration != nil {
            processDeferredAccountURLIfVerified()
            syncAuthenticatedFunnelAndOnboardingPaywall()
            Task {
                await SavePushTokenCoordinator.shared.requestAuthorizationAndRegisterIfNeeded()
                await SavePushTokenCoordinator.shared.syncIfAuthenticated(service: supabaseService)
            }
        }
    }

    private var isCurrentAccountVerified: Bool {
        guard case .authenticated = authService.authState else { return false }
        return verifiedAccountGeneration == authService.sessionGeneration
    }

    @MainActor
    private func handleAccountGenerationChange(_ generation: Int) {
        let previousUserId = lastAccountUserId
        let currentUserId = authService.currentUserId
        lastAccountUserId = currentUserId
        postOnboardingPaywallReadyToPresent = false
        pendingPostOnboardingSavedCounts = nil
        isEvaluatingPostOnboardingPaywall = false
        SaveNearbyWakeupManager.shared.handleAccountChange(currentUserId: currentUserId)
        verifiedAccountGeneration = nil
        syncAuthenticatedFunnelAndOnboardingPaywall()
        accountScopedURLProcessingID = nil
        if let ownerGeneration = deferredAccountScopedLink?.ownerGeneration,
           ownerGeneration != generation {
            deferredAccountScopedLink = nil
        }
        openedList = nil
        openedReferral = nil
        linkErrorTitle = nil
        linkErrorMessage = nil
        if previousUserId != currentUserId {
            SharePartnerHandoffCache.clear()
        }
        if currentUserId == nil, let previousUserId {
            SavePushTokenCoordinator.shared.clearRegistrationIfMatches(userId: previousUserId)
        }
        guard ClipPlaceHandoff.shouldResetHandoffOnAccountChange(
            previousUserId: previousUserId,
            currentUserId: currentUserId
        ) else { return }
        pendingClipListSave = nil
        requiresListConfirmation = false
        incomingPlaceReceipt = nil
        requiresShareConfirmation = false
        pendingFriendShareURL = ""
        deferredAccountScopedLink = nil
        ClipPlaceHandoff.resetPlaceHandoffOnAccountChange()
    }

    @MainActor
    private func syncAuthenticatedFunnelAndOnboardingPaywall() {
        guard case .authenticated = authService.authState,
              let userId = authService.currentUserId else {
            SaveFunnelAnalytics.shared.setActiveAccountID(nil)
            return
        }
        if !authService.isReviewerDemo {
            if !hasCompletedOnboarding {
                hasCompletedOnboarding = true
            }
            if !hasCompletedOneLineWelcome {
                hasCompletedOneLineWelcome = true
            }
            SaveFunnelAnalytics.shared.identify(accountID: userId)
        } else {
            SaveFunnelAnalytics.shared.setActiveAccountID(nil)
        }
        guard isCurrentAccountVerified, !authService.isReviewerDemo else { return }
        schedulePostOnboardingPaywallPresentationIfReady()
    }

    private var currentEntitlementSnapshot: SavvyPostOnboardingEntitlementSnapshot {
        SavvyPostOnboardingEntitlementSnapshot(
            hasAuthoritativeTier: SaveEntitlementStore.shared.hasAuthoritativeSavedPlaceTier,
            tier: SaveEntitlementStore.shared.tier,
            storeKitVerifiedTier: SaveStoreKitService.shared.serverVerifiedTier,
            isRefreshing: SaveEntitlementStore.shared.isRefreshing
        )
    }

    private var currentUserHasProAccess: Bool {
        currentEntitlementSnapshot.hasProAccess
    }

    private var hasActiveWindowModalPresentation: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .presentedViewController != nil
    }

    @MainActor
    private func handleConfirmedPlaceSave(_ notification: Notification) {
        guard case .authenticated = authService.authState,
              !authService.isReviewerDemo,
              pendingPostOnboardingPaywall,
              !hasSeenOnboardingPaywall,
              !postOnboardingPaywallReadyToPresent,
              let payload = SaveFirstPlaceSavedNotification.payload(from: notification),
              payload.ownerSubject == authService.currentUserId,
              payload.sessionGeneration == authService.sessionGeneration else {
            return
        }
        let isPro = currentUserHasProAccess
        if isPro || payload.previousSavedPlaceCount > 0 {
            pendingPostOnboardingPaywall = false
            pendingPostOnboardingSavedCounts = nil
            return
        }
        guard SavvyUnauthenticatedEntryRoute.shouldPresentPostOnboardingPaywall(
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            isReplay: false,
            isAuthenticated: true,
            savedPlaceCount: payload.savedPlaceCount,
            previousSavedPlaceCount: payload.previousSavedPlaceCount,
            isPro: isPro
        ) else {
            return
        }
        pendingPostOnboardingSavedCounts = (
            saved: payload.savedPlaceCount,
            previous: payload.previousSavedPlaceCount
        )
        postOnboardingPaywallReadyToPresent = true
        schedulePostOnboardingPaywallPresentationIfReady()
    }

    @MainActor
    private func schedulePostOnboardingPaywallPresentationIfReady() {
        guard postOnboardingPaywallReadyToPresent, !isEvaluatingPostOnboardingPaywall else { return }
        Task { @MainActor in
            await Task.yield()
            await presentPostOnboardingPaywallIfReady()
        }
    }

    @MainActor
    private func presentPostOnboardingPaywallIfReady() async {
        guard !isEvaluatingPostOnboardingPaywall,
              postOnboardingPaywallReadyToPresent,
              pendingPostOnboardingPaywall,
              !hasSeenOnboardingPaywall,
              !showsPostOnboardingPaywall,
              !authService.isReviewerDemo,
              scenePhase == .active,
              case .authenticated = authService.authState,
              isCurrentAccountVerified,
              let counts = pendingPostOnboardingSavedCounts else {
            return
        }
        guard !hasActiveWindowModalPresentation else { return }

        let expectedGeneration = authService.sessionGeneration
        isEvaluatingPostOnboardingPaywall = true
        defer { isEvaluatingPostOnboardingPaywall = false }

        let decision = await SavvyPostOnboardingPaywallGate.resolve(
            isAuthenticated: true,
            isAccountVerified: isCurrentAccountVerified,
            isReviewerDemo: authService.isReviewerDemo,
            isReplay: false,
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            pendingPostOnboardingPaywall: pendingPostOnboardingPaywall,
            savedPlaceCount: counts.saved,
            previousSavedPlaceCount: counts.previous,
            isSessionStillCurrent: {
                authService.sessionGeneration == expectedGeneration && isCurrentAccountVerified
            },
            readEntitlement: { currentEntitlementSnapshot },
            refreshEntitlement: { await SaveEntitlementStore.shared.refresh() }
        )

        switch decision {
        case .present:
            guard scenePhase == .active,
                  !hasSeenOnboardingPaywall,
                  !showsPostOnboardingPaywall,
                  !hasActiveWindowModalPresentation else {
                return
            }
            postOnboardingPaywallReadyToPresent = false
            pendingPostOnboardingSavedCounts = nil
            pendingPostOnboardingPaywall = false
            hasSeenOnboardingPaywall = true
            showsPostOnboardingPaywall = true
        case .suppressPermanently:
            postOnboardingPaywallReadyToPresent = false
            pendingPostOnboardingSavedCounts = nil
            pendingPostOnboardingPaywall = false
        case .deferUntilReady:
            break
        }
    }

    @MainActor
    private func processDeferredAccountURLIfVerified() {
        guard isCurrentAccountVerified,
              accountScopedURLProcessingID == nil,
              var link = deferredAccountScopedLink else { return }

        let generation = authService.sessionGeneration
        guard link.ownerGeneration == nil || link.ownerGeneration == generation else {
            deferredAccountScopedLink = nil
            return
        }
        if link.ownerGeneration == nil {
            link.ownerGeneration = generation
            deferredAccountScopedLink = link
        }

        if let jobID = ShareAsyncJobDeepLink.jobID(from: link.url) {
            let processingID = UUID()
            let linkID = link.id
            accountScopedURLProcessingID = processingID
            Task {
                await completeDeferredReviewJob(
                    jobID: jobID,
                    linkID: linkID,
                    processingID: processingID,
                    generation: generation
                )
            }
            return
        }

        if let target = SaveReferralLink.target(from: link.url) {
            let processingID = UUID()
            let linkID = link.id
            accountScopedURLProcessingID = processingID
            Task {
                await completeDeferredReferral(
                    target,
                    linkID: linkID,
                    processingID: processingID,
                    generation: generation
                )
            }
            return
        }

        guard SaveSharedListPayload.isListLink(link.url) else {
            deferredAccountScopedLink = nil
            return
        }
        // `?c=` short codes join server-side (role enforced by the backend).
        // Reviewer demo skips the server and falls through to the legacy path,
        // where the code-only link simply reports as invalid.
        if let code = SaveSharedListPayload.shareCode(from: link.url), !authService.isReviewerDemo {
            let processingID = UUID()
            let linkID = link.id
            accountScopedURLProcessingID = processingID
            Task {
                await completeDeferredListJoin(
                    code: code,
                    linkID: linkID,
                    processingID: processingID,
                    generation: generation
                )
            }
            return
        }
        do {
            let joined = try activeCollaborativeListStore.join(from: link.url)
            presentOpenedList(joined, incomingURL: link.url)
        } catch {
            presentListJoinFailure(error, incomingURL: link.url)
        }
        if deferredAccountScopedLink?.id == link.id {
            deferredAccountScopedLink = nil
        }
    }

    @MainActor
    private func completeDeferredReviewJob(
        jobID: String,
        linkID: UUID,
        processingID: UUID,
        generation: Int
    ) async {
        var fetchedJob: ShareAsyncJobStatusResponse?
        var fetchError: Error?
        do {
            fetchedJob = try await supabaseService.fetchShareAsyncJob(jobId: jobID)
        } catch {
            fetchError = error
        }

        guard accountScopedURLProcessingID == processingID else { return }
        accountScopedURLProcessingID = nil
        guard let link = deferredAccountScopedLink,
              link.id == linkID,
              link.ownerGeneration == generation,
              isCurrentAccountVerified,
              authService.sessionGeneration == generation,
              ShareAsyncJobDeepLink.jobID(from: link.url) == jobID else {
            if deferredAccountScopedLink?.id == linkID {
                deferredAccountScopedLink = nil
            }
            return
        }
        deferredAccountScopedLink = nil

        guard let job = fetchedJob else {
            print("Savvy review-job fetch failed: \(fetchError?.localizedDescription ?? "unknown")")
            linkErrorTitle = languageSettings.localized(
                english: "Could not load review job",
                traditionalChinese: "無法讀取背景解析結果",
                simplifiedChinese: "无法读取后台解析结果",
                japanese: "解析結果を読み込めませんでした",
                korean: "분석 결과를 불러올 수 없어요"
            )
            linkErrorMessage = languageSettings.localized(
                english: "This background analysis could not be loaded right now. Check your connection and try again.",
                traditionalChinese: "目前無法載入這筆背景解析結果。請檢查網路後再試。",
                simplifiedChinese: "目前无法加载这笔后台解析结果。请检查网络后再试。",
                japanese: "現在このバックグラウンド解析を読み込めません。通信を確認してもう一度お試しください。",
                korean: "지금은 백그라운드 분석 결과를 불러올 수 없어요. 연결을 확인하고 다시 시도해 주세요."
            )
            return
        }

        switch job.parsedStatus {
        case .queued, .processing:
            linkErrorTitle = languageSettings.localized(
                english: "Still analyzing",
                traditionalChinese: "仍在背景解析中",
                simplifiedChinese: "仍在后台解析中",
                japanese: "バックグラウンド解析中",
                korean: "백그라운드 분석 중"
            )
            linkErrorMessage = languageSettings.localized(
                english: "Savvy is still reading this post. We'll notify you as soon as places are ready to review.",
                traditionalChinese: "Savvy 還在解析這篇內容，完成後會通知你到待確認清單核對。",
                simplifiedChinese: "Savvy 还在解析这篇内容，完成后会通知你到待确认列表核对。",
                japanese: "Savvy が投稿を解析しています。確認の準備ができたらお知らせします。",
                korean: "Savvy가 게시물을 분석하고 있어요. 확인 준비가 되면 알려드릴게요."
            )
            return
        case .failed:
            linkErrorTitle = languageSettings.localized(
                english: "Analysis incomplete",
                traditionalChinese: "這次背景解析未能完成",
                simplifiedChinese: "本次后台解析未能完成",
                japanese: "解析を完了できませんでした",
                korean: "분석을 완료하지 못했어요"
            )
            linkErrorMessage = languageSettings.localized(
                english: "No exact place could be confirmed from this link. Try sharing a screenshot or caption.",
                traditionalChinese: "這次沒有核對到確切地點，可以改分享截圖或貼文文字再試一次。",
                simplifiedChinese: "这次未能核对到确切地点，可以改分享截图或帖子文字再试一次。",
                japanese: "このリンクから正確な場所を特定できませんでした。スクリーンショットや本文の共有をお試しください。",
                korean: "이 링크에서 정확한 장소를 확인하지 못했어요. 스크린샷이나 본문을 공유해 보세요."
            )
            return
        case .readyForReview, .none:
            let reviewCandidates = SaveAsyncJobReviewMapper.reviewCandidates(
                from: job,
                ownerSubject: authService.currentUserId
            )
            guard !reviewCandidates.isEmpty else {
                linkErrorTitle = languageSettings.localized(
                    english: "No places found",
                    traditionalChinese: "沒有找到待確認地點",
                    simplifiedChinese: "没有找到待确认地点",
                    japanese: "確認待ちの場所がありません",
                    korean: "확인할 장소가 없어요"
                )
                linkErrorMessage = languageSettings.localized(
                    english: "This background analysis did not return any places to review.",
                    traditionalChinese: "這次背景解析沒有回傳可供核對的候選地點。",
                    simplifiedChinese: "本次后台解析没有返回可供核对的候选地点。",
                    japanese: "この解析では確認できる候補が見つかりませんでした。",
                    korean: "이 분석에서 확인할 후보 장소를 찾지 못했어요."
                )
                return
            }
            // Land directly into the existing Plan to review / To review queue (never auto-confirm to `places`).
            pendingImportService.restorePendingReviewCandidates(reviewCandidates)
            NotificationCenter.default.post(
                name: SaveReviewJobNotification.didReceiveCandidates,
                object: jobID
            )
        }
    }

    @MainActor
    private func completeDeferredListJoin(
        code: String,
        linkID: UUID,
        processingID: UUID,
        generation: Int
    ) async {
        var joined: SaveCollaborativeList?
        var joinError: Error?
        do {
            let row = try await supabaseService.joinCollaborativeList(code: code)
            joined = SaveCollaborativeList(serverRow: row)
            if joined == nil {
                joinError = SaveCollaborativeListError.invalidLink
            }
        } catch {
            joinError = error
        }

        guard accountScopedURLProcessingID == processingID else { return }
        accountScopedURLProcessingID = nil
        guard let link = deferredAccountScopedLink,
              link.id == linkID,
              link.ownerGeneration == generation,
              isCurrentAccountVerified,
              authService.sessionGeneration == generation,
              SaveSharedListPayload.isListLink(link.url) else {
            if deferredAccountScopedLink?.id == linkID {
                deferredAccountScopedLink = nil
            }
            return
        }

        if let joined {
            storeJoinedList(joined)
            presentOpenedList(joined, incomingURL: link.url)
        } else {
            presentListJoinFailure(
                joinError ?? SaveCollaborativeListError.invalidLink,
                incomingURL: link.url
            )
        }
        deferredAccountScopedLink = nil
    }

    /// Clip selected a pending snapshot. A separate full App action confirms
    /// it; live list changes must not add or remove selected places.
    private func presentOpenedList(_ list: SaveCollaborativeList?, incomingURL: URL) {
        if let stamp = ClipListHandoff.stampList(
            pending: PendingShareStore.load(),
            incomingURL: incomingURL,
            joined: list
        ) {
            requiresListConfirmation = true
            pendingClipListSave = stamp
            openedList = nil
        } else if let list {
            openedList = list
        }
    }

    private func presentListJoinFailure(_ error: Error, incomingURL: URL) {
        print("Savvy list join failed: \(error.localizedDescription)")
        openedList = nil
        linkErrorTitle = languageSettings.localized(
            english: "Could not open list",
            traditionalChinese: "無法打開清單",
            simplifiedChinese: "无法打开清单",
            japanese: "リストを開けませんでした",
            korean: "목록을 열 수 없습니다"
        )
        linkErrorMessage = languageSettings.localized(
            english: "This shared list link couldn’t be opened right now. Check your connection or ask for a new invite link.",
            traditionalChinese: "目前無法開啟這份共同清單連結。請檢查網路後再試，或請朋友重新分享邀請連結。",
            simplifiedChinese: "目前无法打开这份共享清单链接。请检查网络后再试，或请朋友重新分享邀请链接。",
            japanese: "現在この共有リストのリンクを開けません。通信環境を確認するか、新しい招待リンクを共有してもらってください。",
            korean: "지금은 이 공유 리스트 링크를 열 수 없어요. 연결을 확인하거나 새 초대 링크를 받아 다시 시도해 주세요."
        )
        presentOpenedList(nil, incomingURL: incomingURL)
    }

    /// Persists a server-joined list into the active local store (cache) and
    /// posts didJoin so ContentView's observer reloads MapViewModel.
    @MainActor
    private func storeJoinedList(_ list: SaveCollaborativeList) {
        let store = activeCollaborativeListStore
        var lists = store.load()
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            lists[index] = list
        } else {
            lists.insert(list, at: 0)
        }
        store.save(lists)
        NotificationCenter.default.post(name: SaveCollaborativeListNotification.didJoin, object: list)
    }

    @MainActor
    private func completeDeferredReferral(
        _ target: SaveReferralTarget,
        linkID: UUID,
        processingID: UUID,
        generation: Int
    ) async {
        let profile: SaveReferralProfile?
        do {
            profile = try await supabaseService.fetchReferralProfile(target: target)
        } catch {
            profile = nil
        }

        guard accountScopedURLProcessingID == processingID else { return }
        accountScopedURLProcessingID = nil
        guard let link = deferredAccountScopedLink,
              link.id == linkID,
              link.ownerGeneration == generation,
              isCurrentAccountVerified,
              authService.sessionGeneration == generation,
              SaveReferralLink.target(from: link.url) != nil else {
            if deferredAccountScopedLink?.id == linkID {
                deferredAccountScopedLink = nil
            }
            return
        }
        guard let profile else {
            linkErrorTitle = languageSettings.localized(
                english: "Could not load friend profile",
                traditionalChinese: "無法載入朋友資料",
                simplifiedChinese: "无法加载朋友资料",
                japanese: "友人のプロフィールを読み込めませんでした",
                korean: "친구 프로필을 불러올 수 없음"
            )
            linkErrorMessage = languageSettings.localized(
                english: "This friend profile could not be loaded right now. Check your connection and try again. If it keeps failing, ask your friend to share a new Savvy profile link.",
                traditionalChinese: "目前無法載入這位朋友的資料。請檢查網路後再試一次；若持續失敗，再請朋友重新分享 Savvy 個人連結。",
                simplifiedChinese: "目前无法加载这位朋友的资料。请检查网络后再试一次；如果仍失败，请让朋友重新分享 Savvy 个人链接。",
                japanese: "現在この友人のプロフィールを読み込めません。通信状況を確認してもう一度お試しください。解決しない場合は、新しい Savvy プロフィールリンクを共有してもらってください。",
                korean: "지금은 이 친구의 프로필을 불러올 수 없습니다. 연결 상태를 확인한 뒤 다시 시도해 주세요. 계속 실패하면 친구에게 새 Savvy 프로필 링크를 다시 공유해 달라고 요청해 주세요."
            )
            deferredAccountScopedLink = nil
            return
        }
        activeReferralHandoffStore.save(profile)
        openedReferral = profile
        deferredAccountScopedLink = nil
    }

    private var activeCollaborativeListStore: SaveCollaborativeListStore {
        authService.isReviewerDemo ? ReviewDemoStorage.collaborativeListStore : .shared
    }

    private var activeReferralHandoffStore: SaveReferralHandoffStore {
        authService.isReviewerDemo ? ReviewDemoStorage.referralHandoffStore : .shared
    }

    private func restorePendingShare() {
        if lastAccountUserId == nil {
            lastAccountUserId = authService.currentUserId
        }
        if let pendingReviewJobURL = SaveAppDelegate.consumePendingReviewJobDeepLinkURL() {
            handleIncomingURL(pendingReviewJobURL)
            return
        }
        guard incomingPlaceReceipt == nil else { return }
        if let payload = PendingShareStore.load(), let url = URL(string: payload.url) {
            handleIncomingURL(url)
            return
        }
        guard !pendingFriendShareURL.isEmpty,
              let url = URL(string: pendingFriendShareURL),
              isPlaceLink(url)
        else { return }
        // Preview-only AppStorage URL is not a Clip save intent.
        handleIncomingURL(url)
    }

    private var linkAlertTitle: String {
        if linkErrorMessage != nil {
            return linkErrorTitle ?? languageSettings.localized(
                english: "Could not open link",
                traditionalChinese: "無法開啟連結",
                simplifiedChinese: "无法打开链接",
                japanese: "リンクを開けませんでした",
                korean: "링크를 열 수 없습니다"
            )
        }
        if openedReferral != nil {
            switch languageSettings.language {
            case .english: return "Referral ready"
            case .traditionalChinese: return "推薦連結準備好了"
            case .simplifiedChinese: return "推荐链接已就绪"
            case .japanese: return "紹介リンクの準備ができました"
            case .korean: return "추천 링크가 준비되었어요"
            }
        }
        if openedList != nil {
            switch languageSettings.language {
            case .english: return "Savvy list ready"
            case .traditionalChinese: return "Savvy 清單準備好了"
            case .simplifiedChinese: return "Savvy 清单已就绪"
            case .japanese: return "Savvy リストの準備ができました"
            case .korean: return "Savvy 목록이 준비되었어요"
            }
        }
        return languageSettings.text(.tripLinkReady)
    }

    private func referralReadyMessage(_ profile: SaveReferralProfile) -> String {
        switch languageSettings.language {
        case .english:
            return "\(profile.displayName)’s starter map pack is ready. Sign in to follow them and plan your first trip from their spots."
        case .traditionalChinese:
            return "\(profile.displayName) 的入門地圖包準備好了。登入後就會完成追蹤，並用這些好店展開你的第一趟行程。"
        case .simplifiedChinese:
            return "\(profile.displayName) 的入门地图包已就绪。登录后就会完成关注，并用这些好店规划你的第一趟行程。"
        case .japanese:
            return "\(profile.displayName) さんのスターターマップパックが準備できました。サインインするとフォローが完了し、これらの場所から最初の行程を作れます。"
        case .korean:
            return "\(profile.displayName)님의 스타터 맵 팩이 준비되었어요. 로그인하면 팔로우가 완료되고, 이 장소들로 첫 여행 일정을 짤 수 있어요."
        }
    }

    private func localizedRoleName(_ role: SaveListRole) -> String {
        switch role {
        case .owner:
            return languageSettings.localized(
                english: "owner",
                traditionalChinese: "擁有者",
                simplifiedChinese: "拥有者",
                japanese: "オーナー",
                korean: "소유자"
            )
        case .editor:
            return languageSettings.localized(
                english: "editor",
                traditionalChinese: "編輯者",
                simplifiedChinese: "编辑者",
                japanese: "編集者",
                korean: "편집자"
            )
        case .viewer:
            return languageSettings.localized(
                english: "viewer",
                traditionalChinese: "檢視者",
                simplifiedChinese: "查看者",
                japanese: "閲覧者",
                korean: "보기 전용"
            )
        }
    }

    private func listReadyMessage(_ list: SaveCollaborativeList) -> String {
        let role = localizedRoleName(list.viewerRole)
        let count = list.items.count
        switch languageSettings.language {
        case .english:
            let placeWord = count == 1 ? "place is" : "places are"
            return "Joined “\(list.title)” as \(role). \(count) \(placeWord) ready in Trips."
        case .traditionalChinese:
            return "你已以\(role)身分加入「\(list.title)」，清單裡有 \(count) 個地點。"
        case .simplifiedChinese:
            return "你已以\(role)身份加入“\(list.title)”，清单里有 \(count) 个地点。"
        case .japanese:
            return "「\(list.title)」に\(role)として参加しました。リストに \(count) 件の場所があります。"
        case .korean:
            return "‘\(list.title)’에 \(role) 권한으로 참여했어요. 리스트에 장소 \(count)곳이 있어요."
        }
    }

    private func isPlaceLink(_ url: URL) -> Bool {
        if SAVEProductionConfig.supportsCustomURLScheme(url), url.host == "p" {
            return true
        }
        guard url.scheme == "https",
              SAVEProductionConfig.isAcceptedWebShareHost(url.host) else { return false }
        return url.path.hasPrefix("/p/")
    }

    private func isTripLink(_ url: URL) -> Bool {
        if SAVEProductionConfig.supportsCustomURLScheme(url), url.host == "trip" {
            return true
        }
        guard url.scheme == "https",
              SAVEProductionConfig.isAcceptedWebShareHost(url.host) else { return false }
        return url.path.hasPrefix("/trip/")
            || (url.path == "/trip" && URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "d" } == true)
    }
}

// MARK: - Verified Account Root

@MainActor
private struct AuthenticatedRootView: View {
    @EnvironmentObject private var authService: PrivyAuthService
    @Environment(\.appLanguageSettings) private var languageSettings
    @StateObject private var accountGate = AccountSessionGate()

    let sessionGeneration: Int
    let sessionOrigin: AccountSessionOrigin
    @Binding var pendingOnboardingClue: String
    @Binding var pendingOnboardingClueOwnerID: String
    @Binding var incomingPlaceReceipt: SharedPlaceReceiptDestination?
    @Binding var requiresShareConfirmation: Bool
    @Binding var requiresListConfirmation: Bool
    @Binding var pendingClipListSave: SaveCollaborativeList?
    let onVerificationChanged: (_ sourceGeneration: Int, _ verifiedGeneration: Int?) -> Void

    @State private var isRebindConfirmationPresented = false

    private var taskID: AccountGateTaskID {
        AccountGateTaskID(generation: sessionGeneration, origin: sessionOrigin)
    }

    var body: some View {
        Group {
            switch accountGate.state {
            case .verified(let verifiedGeneration) where verifiedGeneration == sessionGeneration:
                verifiedAccountContent
            case .idle, .verifying, .verified:
                // Account verification must not replay the completed startup animation.
                AuthLoadingView(showsOpeningAnimation: false)
            case .accountNeedsConfirmation(let kind):
                accountConfirmationView(kind)
            case .recoveryNeeded(let reason):
                recoveryView(reason)
            case .reauthenticationRequired:
                reauthenticationView
            case .unavailable:
                unavailableView
            }
        }
        .task(id: taskID) {
            await verifyAccount()
#if DEBUG
            if DebugVaultExporter.isServiceDiagnosisRequested {
                await DebugVaultExporter.runServiceDiagnosis()
            }
            if DebugVaultExporter.isRequested {
                await DebugVaultExporter.run()
            }
#endif
        }
        .onChange(of: accountGate.state) { _, state in
            if case .verified(let generation) = state, generation == sessionGeneration {
                onVerificationChanged(sessionGeneration, generation)
            } else {
                onVerificationChanged(sessionGeneration, nil)
            }
        }
        .onDisappear {
            onVerificationChanged(sessionGeneration, nil)
        }
    }

    @ViewBuilder
    private var verifiedAccountContent: some View {
        if let owner = authService.currentUserId {
            ContentView(
                incomingPlaceReceipt: $incomingPlaceReceipt,
                requiresShareConfirmation: $requiresShareConfirmation,
                requiresListConfirmation: $requiresListConfirmation,
                pendingClipListSave: $pendingClipListSave,
                pendingOnboardingClue: accountOnboardingClue,
                storageScope: authService.isReviewerDemo ? .reviewerDemo : .production
            )
            .id("date-plan-\(owner)-\(sessionGeneration)")
            .onAppear(perform: claimPendingOnboardingClueIfNeeded)
        } else {
            AuthLoadingView()
        }
    }

    private var accountOnboardingClue: Binding<String> {
        Binding(get: {
            guard authService.sessionGeneration == sessionGeneration else { return "" }
            return PendingOnboardingClueAccess.isAvailable(text: pendingOnboardingClue,
                ownerUserID: pendingOnboardingClueOwnerID, currentUserID: authService.currentUserId)
                ? pendingOnboardingClue : ""
        }, set: { value in
            guard authService.sessionGeneration == sessionGeneration,
                  let owner = authService.currentUserId,
                  PendingOnboardingClueAccess.canMutate(ownerUserID: pendingOnboardingClueOwnerID,
                    currentUserID: owner) else { return }
            pendingOnboardingClue = value
            pendingOnboardingClueOwnerID = PendingOnboardingClueAccess.ownerAfterMutation(
                newText: value, ownerUserID: pendingOnboardingClueOwnerID, currentUserID: owner)
        })
    }

    private func claimPendingOnboardingClueIfNeeded() {
        guard !pendingOnboardingClue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pendingOnboardingClueOwnerID.isEmpty,
              let userID = authService.currentUserId
        else { return }
        pendingOnboardingClueOwnerID = userID
    }

    private func accountConfirmationView(_ kind: AccountConfirmationKind) -> some View {
        AccountAccessView(
            icon: "person.crop.circle.badge.plus",
            title: confirmationTitle(kind),
            message: confirmationMessage(kind),
            primaryTitle: confirmationPrimaryTitle(kind),
            primaryAccessibilityID: "accountGate.startNew",
            primaryAction: {
                await accountGate.confirmPendingAccount(sessionGeneration: sessionGeneration)
            },
            secondaryTitle: languageSettings.localized(
                english: "Use a different sign-in",
                traditionalChinese: "改用其他登入帳號",
                simplifiedChinese: "改用其他登录账号",
                japanese: "別のアカウントでサインイン",
                korean: "다른 계정으로 로그인"
            ),
            secondaryAccessibilityID: "accountGate.switchGoogle",
            secondaryAction: signOutForGoogleChoice
        )
    }

    private func recoveryView(_ reason: AccountRecoveryReason) -> some View {
        // For `.differentAccount` (stale Keychain ref after backend rebuild),
        // re-link is the real escape hatch — promote it to primary. "Use a
        // different sign-in" used to be primary and often looped because the
        // dead ref survived sign-out.
        Group {
            if reason == .differentAccount {
                AccountAccessView(
                    icon: "person.crop.circle.badge.exclamationmark",
                    title: recoveryTitle(reason),
                    message: recoveryMessage(reason),
                    primaryTitle: languageSettings.localized(
                        english: "Re-link this phone to the current account…",
                        traditionalChinese: "把這支手機重新連結到現在的帳號…",
                        simplifiedChinese: "将这部手机重新关联到当前账号…",
                        japanese: "この端末を現在のアカウントに再連携…",
                        korean: "이 기기를 현재 계정에 다시 연결…"
                    ),
                    primaryAccessibilityID: "accountGate.rebindDevice",
                    primaryAction: {
                        isRebindConfirmationPresented = true
                    },
                    secondaryTitle: languageSettings.localized(
                        english: "Use a different sign-in",
                        traditionalChinese: "改用其他登入帳號",
                        simplifiedChinese: "改用其他登录账号",
                        japanese: "別のアカウントでサインイン",
                        korean: "다른 계정으로 로그인"
                    ),
                    secondaryAccessibilityID: "accountGate.switchGoogle",
                    secondaryAction: signOutForGoogleChoice,
                    tertiaryTitle: languageSettings.localized(
                        english: "Try again",
                        traditionalChinese: "再試一次",
                        simplifiedChinese: "再试一次",
                        japanese: "もう一度試す",
                        korean: "다시 시도"
                    ),
                    tertiaryAccessibilityID: "accountGate.retry",
                    tertiaryAction: { Task { await verifyAccount() } }
                )
            } else {
                AccountAccessView(
                    icon: "person.crop.circle.badge.exclamationmark",
                    title: recoveryTitle(reason),
                    message: recoveryMessage(reason),
                    primaryTitle: languageSettings.localized(
                        english: "Use a different sign-in",
                        traditionalChinese: "改用其他登入帳號",
                        simplifiedChinese: "改用其他登录账号",
                        japanese: "別のアカウントでサインイン",
                        korean: "다른 계정으로 로그인"
                    ),
                    primaryAccessibilityID: "accountGate.switchGoogle",
                    primaryAction: signOutForGoogleChoice,
                    secondaryTitle: languageSettings.localized(
                        english: "Try again",
                        traditionalChinese: "再試一次",
                        simplifiedChinese: "再试一次",
                        japanese: "もう一度試す",
                        korean: "다시 시도"
                    ),
                    secondaryAccessibilityID: "accountGate.retry",
                    secondaryAction: verifyAccount
                )
            }
        }
        .confirmationDialog(
            languageSettings.localized(
                english: "Forget the old account link on this phone?",
                traditionalChinese: "要清除這支手機上的舊帳號連結嗎？",
                simplifiedChinese: "要清除这部手机上的旧账号关联吗？",
                japanese: "この端末の古いアカウント連携を解除しますか？",
                korean: "이 기기의 이전 계정 연결을 해제할까요?"
            ),
            isPresented: $isRebindConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(
                languageSettings.localized(
                    english: "Forget old link and continue",
                    traditionalChinese: "清除舊連結並繼續",
                    simplifiedChinese: "清除旧关联并继续",
                    japanese: "古い連携を解除して続ける",
                    korean: "이전 연결 해제 후 계속"
                ),
                role: .destructive
            ) {
                Task { await resetDeviceBinding() }
            }
            Button(
                languageSettings.localized(
                    english: "Cancel",
                    traditionalChinese: "取消",
                    simplifiedChinese: "取消",
                    japanese: "キャンセル",
                    korean: "취소"
                ),
                role: .cancel
            ) {}
        } message: {
            Text(languageSettings.localized(
                english: "Only this phone's record of the old account link is removed — no saved places or map data are deleted. Next you'll see the current account's contents and confirm it yourself before anything is linked.",
                traditionalChinese: "只會清除這支手機上舊的帳號連結紀錄，不會刪除任何已存地點或地圖資料。下一步會先顯示現在帳號裡的內容，由你親自確認後才會連結。",
                simplifiedChinese: "只会清除这部手机上旧的账号关联记录，不会删除任何已存地点或地图数据。下一步会先显示当前账号中的内容，由你亲自确认后才会关联。",
                japanese: "この端末に残っている古いアカウント連携の記録だけを削除します。保存した場所や地図データは削除されません。次の画面で現在のアカウント内容を確認してから連携できます。",
                korean: "이 기기에 남아 있는 이전 계정 연결 기록만 제거되며, 저장된 장소나 지도 데이터는 삭제되지 않습니다. 다음 화면에서 현재 계정 내용을 확인한 뒤 직접 연결할 수 있습니다."
            ))
        }
    }

    private func resetDeviceBinding() async {
        await accountGate.resetDeviceBinding(
            sessionGeneration: sessionGeneration,
            sessionOrigin: sessionOrigin,
            reviewerDemo: authService.isReviewerDemo,
            currentUserId: authService.currentUserId
        )
    }

    private var reauthenticationView: some View {
        AccountAccessView(
            icon: "key.horizontal.fill",
            title: languageSettings.localized(
                english: "Verify your Savvy account",
                traditionalChinese: "重新驗證 Savvy 帳號",
                simplifiedChinese: "重新验证 Savvy 账号",
                japanese: "Savvy アカウントを再確認",
                korean: "Savvy 계정 다시 확인"
            ),
            message: languageSettings.localized(
                english: "Your saved data is unchanged. Sign in again with the exact method and account you used for Savvy.",
                traditionalChinese: "你的已存資料沒有被刪除。請用原本的登入方式與同一個帳號重新登入 Savvy。",
                simplifiedChinese: "你的已存数据未被删除。请使用原来的登录方式和同一个账号重新登录 Savvy。",
                japanese: "保存データはそのまま残っています。以前 Savvy で使ったのと同じ方法・アカウントで再度サインインしてください。",
                korean: "저장된 데이터는 그대로 유지됩니다. 이전에 Savvy에서 사용한 동일한 방식과 계정으로 다시 로그인해 주세요."
            ),
            primaryTitle: languageSettings.localized(
                english: "Continue to sign-in",
                traditionalChinese: "前往重新登入",
                simplifiedChinese: "前往重新登录",
                japanese: "サインインへ進む",
                korean: "로그인으로 이동"
            ),
            primaryAccessibilityID: "accountGate.reauthenticate",
            primaryAction: signOutForGoogleChoice,
            secondaryTitle: languageSettings.localized(
                english: "Try again",
                traditionalChinese: "再試一次",
                simplifiedChinese: "再试一次",
                japanese: "もう一度試す",
                korean: "다시 시도"
            ),
            secondaryAccessibilityID: "accountGate.retry",
            secondaryAction: verifyAccount
        )
    }

    private var unavailableView: some View {
        AccountAccessView(
            icon: "wifi.exclamationmark",
            title: languageSettings.localized(
                english: "Couldn’t verify your account",
                traditionalChinese: "目前無法確認你的帳號",
                simplifiedChinese: "目前无法验证你的账号",
                japanese: "アカウントを確認できませんでした",
                korean: "계정을 확인할 수 없습니다"
            ),
            message: languageSettings.localized(
                english: "Savvy kept the map locked so data from two accounts cannot mix. Check your connection and try again.",
                traditionalChinese: "Savvy 已先鎖住地圖，避免兩個帳號的資料混在一起。請檢查網路後再試一次。",
                simplifiedChinese: "Savvy 已先锁定地图，避免两个账号的数据混淆。请检查网络后再试一次。",
                japanese: "2つのアカウントのデータが混ざらないよう、Savvy は地図をロックしています。通信環境を確認してもう一度お試しください。",
                korean: "두 계정의 데이터가 섞이지 않도록 Savvy가 지도를 잠가 두었습니다. 네트워크를 확인한 뒤 다시 시도해 주세요."
            ),
            primaryTitle: languageSettings.localized(
                english: "Try again",
                traditionalChinese: "再試一次",
                simplifiedChinese: "再试一次",
                japanese: "もう一度試す",
                korean: "다시 시도"
            ),
            primaryAccessibilityID: "accountGate.retry",
            primaryAction: verifyAccount,
            secondaryTitle: languageSettings.localized(
                english: "Use a different sign-in",
                traditionalChinese: "改用其他登入帳號",
                simplifiedChinese: "改用其他登录账号",
                japanese: "別のアカウントでサインイン",
                korean: "다른 계정으로 로그인"
            ),
            secondaryAccessibilityID: "accountGate.switchGoogle",
            secondaryAction: signOutForGoogleChoice
        )
    }

    private func verifyAccount() async {
        await accountGate.verify(
            sessionGeneration: sessionGeneration,
            sessionOrigin: sessionOrigin,
            reviewerDemo: authService.isReviewerDemo,
            currentUserId: authService.currentUserId
        )
    }

    private func signOutForGoogleChoice() async {
        // Clear a stale different-account Keychain ref before Privy sign-out
        // so the next interactive login can reach confirmation instead of
        // bouncing straight back into recovery.
        accountGate.prepareAccountSwitch()
        await authService.signOut()
    }

    private func recoveryTitle(_ reason: AccountRecoveryReason) -> String {
        switch reason {
        case .emptyRestoredAccount, .differentAccount:
            return languageSettings.localized(
                english: "This isn’t your saved Savvy account",
                traditionalChinese: "這不是你原本有資料的 Savvy 帳號",
                simplifiedChinese: "这不是你原本存有数据的 Savvy 账号",
                japanese: "以前データを保存した Savvy アカウントではありません",
                korean: "기존 데이터가 저장된 Savvy 계정이 아닙니다"
            )
        case .unconfirmedRestoredAccount:
            return languageSettings.localized(
                english: "Confirm your original account",
                traditionalChinese: "確認你的原本帳號",
                simplifiedChinese: "确认你原来的账号",
                japanese: "元のアカウントを確認してください",
                korean: "원래 계정을 확인해 주세요"
            )
        case .splitProfileBinding, .conflictingProfileBinding, .missingConfirmedProfile:
            return languageSettings.localized(
                english: "Your account needs recovery",
                traditionalChinese: "你的帳號需要恢復確認",
                simplifiedChinese: "你的账号需要恢复确认",
                japanese: "アカウントの復旧確認が必要です",
                korean: "계정 복구 확인이 필요합니다"
            )
        }
    }

    private func recoveryMessage(_ reason: AccountRecoveryReason) -> String {
        switch reason {
        case .emptyRestoredAccount:
            return languageSettings.localized(
                english: "This login has no Map Stamps or Review items. Your original data has not been deleted. Sign out and use the exact method and account you used before.",
                traditionalChinese: "這個登入沒有地圖章或待確認紀錄。你的原始資料沒有被刪除；請登出並用之前的登入方式與同一個帳號重新登入。",
                simplifiedChinese: "该登录账号没有地图章或待确认记录。你的原始数据未被删除；请退出登录，并使用之前的登录方式和同一个账号重新登录。",
                japanese: "このログインにはマップスタンプも確認待ちもありません。元のデータは削除されていません。サインアウトして以前と同じ方法・アカウントでサインインしてください。",
                korean: "이 로그인에는 맵 스탬프나 확인 대기 항목이 없습니다. 기존 데이터는 삭제되지 않았으니 로그아웃 후 이전과 동일한 방식과 계정으로 다시 로그인해 주세요."
            )
        case .differentAccount:
            return languageSettings.localized(
                english: "Savvy stopped before opening a different account, so saved and local data cannot mix. Use your original sign-in and account.",
                traditionalChinese: "Savvy 已在打開不同帳號前停止，避免已存與本機資料混在一起。請使用原本的登入方式與帳號。",
                simplifiedChinese: "Savvy 已在打开不同账号前停止，避免云端与本地数据混淆。请使用原来的登录方式和账号。",
                japanese: "保存データと端末内データが混ざるのを防ぐため、別アカウントを開く前に停止しました。元のサインイン方法とアカウントをお使いください。",
                korean: "저장 데이터와 기기 데이터가 섞이지 않도록 다른 계정을 열기 전에 중단했습니다. 원래 로그인 방식과 계정을 사용해 주세요."
            )
        case .unconfirmedRestoredAccount:
            return languageSettings.localized(
                english: "Before this update can attach the map stored on this phone, sign out and use the exact method and account you used before. You’ll confirm it once after sign-in.",
                traditionalChinese: "這次更新在連結手機上的舊地圖前，會先請你登出並用之前的登入方式與同一個帳號重新登入；登入後只需確認一次。",
                simplifiedChinese: "在关联这部手机上的本地地图前，请先退出登录并使用之前的登录方式和同一个账号重新登录；登录后只需确认一次。",
                japanese: "端末内の地図を連携する前に、一度サインアウトして以前と同じ方法・アカウントでサインインしてください。サインイン後に一度だけ確認します。",
                korean: "이 기기에 저장된 지도를 연결하기 전에 로그아웃 후 이전과 동일한 방식과 계정으로 다시 로그인해 주세요. 로그인 후 한 번만 확인하면 됩니다."
            )
        case .splitProfileBinding, .conflictingProfileBinding:
            return languageSettings.localized(
                english: "Savvy found conflicting account records and did not choose one. Your data is unchanged; verify the original sign-in and account before continuing.",
                traditionalChinese: "Savvy 發現互相衝突的帳號紀錄，因此沒有擅自選擇。你的資料未被更動；請先驗證原本的登入方式與帳號。",
                simplifiedChinese: "Savvy 发现相互冲突的账号记录，因此未自动选择。你的数据未被改动；继续前请先验证原来的登录方式与账号。",
                japanese: "競合するアカウント記録が見つかったため、自動選択を行いませんでした。データは変更されていません。続ける前に元のアカウントを確認してください。",
                korean: "충돌하는 계정 기록이 발견되어 자동으로 선택하지 않았습니다. 데이터는 변경되지 않았으며, 계속하기 전에 원래 로그인 방식과 계정을 확인해 주세요."
            )
        case .missingConfirmedProfile:
            return languageSettings.localized(
                english: "The previously confirmed account record is unavailable. Savvy stopped before loading or syncing any data.",
                traditionalChinese: "先前已確認的帳號紀錄目前不存在。Savvy 已在載入或同步任何資料前停止。",
                simplifiedChinese: "此前已确认的账号记录当前不可用。Savvy 已在加载或同步任何数据前停止。",
                japanese: "以前確認したアカウント記録が見つかりません。読み込みや同期を行う前に Savvy を停止しました。",
                korean: "이전에 확인된 계정 기록을 찾을 수 없습니다. 데이터를 불러오거나 동기화하기 전에 중단했습니다."
            )
        }
    }

    private func confirmationTitle(_ kind: AccountConfirmationKind) -> String {
        switch kind {
        case .newAccount:
            return languageSettings.localized(
                english: "Start a new Savvy account?",
                traditionalChinese: "要建立新的 Savvy 帳號嗎？",
                simplifiedChinese: "要创建新的 Savvy 账号吗？",
                japanese: "新しい Savvy アカウントを作成しますか？",
                korean: "새 Savvy 계정을 시작할까요?"
            )
        case .existingAccount:
            return languageSettings.localized(
                english: "Is this your original Savvy account?",
                traditionalChinese: "這是你原本的 Savvy 帳號嗎？",
                simplifiedChinese: "这是你原本的 Savvy 账号吗？",
                japanese: "これは元の Savvy アカウントですか？",
                korean: "원래 사용하던 Savvy 계정이 맞나요?"
            )
        case .emptyAccount:
            return languageSettings.localized(
                english: "Use this empty Savvy account?",
                traditionalChinese: "要使用這個空白 Savvy 帳號嗎？",
                simplifiedChinese: "要使用这个空白 Savvy 账号吗？",
                japanese: "この空の Savvy アカウントを使いますか？",
                korean: "이 빈 Savvy 계정을 사용할까요?"
            )
        }
    }

    private func confirmationMessage(_ kind: AccountConfirmationKind) -> String {
        switch kind {
        case .newAccount:
            return languageSettings.localized(
                english: "This sign-in has no Savvy profile yet. Continue only if this is the account you want to bind to this phone’s map.",
                traditionalChinese: "這個登入帳號尚未有 Savvy 資料。只有在你確定要把這支手機的地圖連結到此帳號時才繼續。",
                simplifiedChinese: "该登录账号尚无 Savvy 资料。请仅在你确认要将这部手机的地图关联到此账号时继续。",
                japanese: "このログインにはまだ Savvy プロフィールがありません。この端末の地図をこのアカウントに連携する場合のみ続けてください。",
                korean: "이 로그인에는 아직 Savvy 프로필이 없습니다. 이 기기의 지도를 이 계정에 연결하려는 경우에만 계속해 주세요."
            )
        case .existingAccount(let stamps, let reviewItems):
            return languageSettings.localized(
                english: "Savvy found \(stamps) Map \(stamps == 1 ? "Stamp" : "Stamps") and \(reviewItems) Review \(reviewItems == 1 ? "item" : "items"). Confirm once before this phone’s local map is attached.",
                traditionalChinese: "Savvy 找到 \(stamps) 個地圖章與 \(reviewItems) 筆待確認項目。請先確認一次，才會連結這支手機上的本機地圖。",
                simplifiedChinese: "Savvy 找到 \(stamps) 个地图章和 \(reviewItems) 条待确认记录。请先确认一次，再关联这部手机的本地地图。",
                japanese: "マップスタンプ \(stamps) 件と確認待ち \(reviewItems) 件が見つかりました。この端末の地図を連携する前に一度ご確認ください。",
                korean: "맵 스탬프 \(stamps)개와 확인 대기 \(reviewItems)건을 찾았습니다. 이 기기의 로컬 지도를 연결하기 전에 한 번 확인해 주세요."
            )
        case .emptyAccount:
            return languageSettings.localized(
                english: "This existing profile has 0 Map Stamps and 0 Review items. Continue only if you intentionally want this account on this phone.",
                traditionalChinese: "這個既有帳號目前有 0 個地圖章與 0 筆待確認項目。只有在你確定要在這支手機使用此帳號時才繼續。",
                simplifiedChinese: "该已有账号目前有 0 个地图章和 0 条待确认记录。请仅在你确定要在这部手机使用此账号时继续。",
                japanese: "この既存プロフィールにはマップスタンプ 0 件、確認待ち 0 件です。この端末でこのアカウントを使う場合のみ続けてください。",
                korean: "이 기존 프로필에는 맵 스탬프 0개와 확인 대기 0건이 있습니다. 이 기기에서 이 계정을 사용하려는 경우에만 계속해 주세요."
            )
        }
    }

    private func confirmationPrimaryTitle(_ kind: AccountConfirmationKind) -> String {
        switch kind {
        case .newAccount:
            return languageSettings.localized(
                english: "Start with this account",
                traditionalChinese: "用這個帳號開始",
                simplifiedChinese: "用这个账号开始",
                japanese: "このアカウントで始める",
                korean: "이 계정으로 시작하기"
            )
        case .existingAccount:
            return languageSettings.localized(
                english: "Confirm original account",
                traditionalChinese: "確認原本帳號",
                simplifiedChinese: "确认原账号",
                japanese: "元のアカウントを確認",
                korean: "원래 계정 확인"
            )
        case .emptyAccount:
            return languageSettings.localized(
                english: "Use this empty account",
                traditionalChinese: "使用這個空白帳號",
                simplifiedChinese: "使用这个空白账号",
                japanese: "この空のアカウントを使う",
                korean: "이 빈 계정 사용하기"
            )
        }
    }
}

private struct AccountGateTaskID: Hashable {
    let generation: Int
    let origin: AccountSessionOrigin
}

private enum AuthEditsPalette {
    static let canvas = Color.white
    static let field = Color(hex: "F2F2F5")
    static let pill = Color(hex: "EBEBEF")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let hairline = Color.black.opacity(0.08)
    static let divider = Color(hex: "E5E5EA")
}

private struct AccountAccessView: View {
    let icon: String
    let title: String
    let message: String
    let primaryTitle: String
    let primaryAccessibilityID: String
    let primaryAction: () async -> Void
    let secondaryTitle: String?
    let secondaryAccessibilityID: String?
    let secondaryAction: (() async -> Void)?
    var tertiaryTitle: String? = nil
    var tertiaryAccessibilityID: String? = nil
    var tertiaryAction: (() -> Void)? = nil

    @State private var isWorking = false

    var body: some View {
        ZStack {
            AuthEditsPalette.canvas
                .ignoresSafeArea()

            VStack(spacing: 22) {
                Image(systemName: icon)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(AuthEditsPalette.ink)
                    .frame(width: 72, height: 72)
                    .background(AuthEditsPalette.field, in: Circle())
                    .overlay(Circle().stroke(AuthEditsPalette.hairline, lineWidth: 0.75))

                VStack(spacing: 8) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(AuthEditsPalette.ink)
                        .multilineTextAlignment(.center)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(AuthEditsPalette.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                VStack(spacing: 10) {
                    Button {
                        SaveHaptics.tap()
                        run(primaryAction)
                    } label: {
                        Text(primaryTitle)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .padding(.horizontal, 14)
                            .background(AuthEditsPalette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier(primaryAccessibilityID)

                    if let secondaryTitle, let secondaryAction {
                        Button {
                            SaveHaptics.tap()
                            run(secondaryAction)
                        } label: {
                            Text(secondaryTitle)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(AuthEditsPalette.ink)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 50)
                                .padding(.horizontal, 14)
                                .background(AuthEditsPalette.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(AuthEditsPalette.hairline, lineWidth: 0.5)
                                )
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier(secondaryAccessibilityID ?? "")
                    }

                    if let tertiaryTitle, let tertiaryAction {
                        Button {
                            SaveHaptics.tap()
                            tertiaryAction()
                        } label: {
                            Text(tertiaryTitle)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AuthEditsPalette.muted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier(tertiaryAccessibilityID ?? "")
                    }
                }
                .disabled(isWorking)

                ProgressView()
                    .tint(AuthEditsPalette.ink)
                    .frame(height: 22)
                    .opacity(isWorking ? 1 : 0)
                    .accessibilityHidden(!isWorking)
            }
            .padding(24)
            .frame(maxWidth: 420)
        }
        .preferredColorScheme(.light)
    }

    private func run(_ action: @escaping () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            await action()
            isWorking = false
        }
    }
}

// MARK: - Auth Loading View

struct AuthLoadingView: View {
    var showsOpeningAnimation = false
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.savvyOpeningStart) private var openingStartedAt

    @ViewBuilder var body: some View {
        GeometryReader { proxy in
            let safeMinHeight = proxy.size.height.isFinite ? max(380, proxy.size.height) : 380
            if showsOpeningAnimation {
                SavvyOneLineOpeningView()
                    .frame(maxWidth: .infinity, minHeight: safeMinHeight)
                    .accessibilityIdentifier("opening.loading")
            } else {
                SavvyMinimalLaunchView()
                    .frame(maxWidth: .infinity, minHeight: safeMinHeight)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(languageSettings.text(.opening))
                    .accessibilityIdentifier("opening.loading")
            }
        }
        .foregroundStyle(AuthEditsPalette.ink)
        .background(AuthEditsPalette.canvas.ignoresSafeArea())
        .preferredColorScheme(.light)
    }
}

/// Minimalist architectural cold-launch view (Pure Edits Monochrome Light):
/// Pure `#FFFFFF` canvas, optically centered monochrome `#111111` `SavvyWordmark` (no dot),
/// and a fluid 120Hz `64×2.5pt` `#E5E5EA` hairline rail with a smoothly stretching `#111111` ink bar.
/// Zero spinning wheel, zero visible loading copy, zero artificial delay.
struct SavvyMinimalLaunchView: View {
    /// Optional deterministic normalized cycle phase (`0...1`) used by visual snapshot tests.
    var debugRailPhase: CGFloat? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animationOrigin = Date()

    static let railWidth: CGFloat = 64
    static let railHeight: CGFloat = 2.5
    static let cycleDuration: TimeInterval = 1.25

    /// Smooth cubic ease-in-out fluid indeterminate span `(start, end)` in `0...1`:
    /// head enters cleanly from `0`, stretches smoothly across the center, and tail contracts
    /// gracefully out at `1` with zero abrupt ping-pong reversal.
    nonisolated static func indeterminateSpan(progress: CGFloat, reduceMotion: Bool = false) -> (start: CGFloat, end: CGFloat) {
        if reduceMotion {
            return (start: 0.34, end: 0.66)
        }
        let wrapped = progress.truncatingRemainder(dividingBy: 1.0)
        let p = wrapped < 0 ? wrapped + 1.0 : wrapped
        func cubicEaseInOut(_ t: CGFloat) -> CGFloat {
            let c = min(max(t, 0), 1)
            return c < 0.5
                ? 4 * c * c * c
                : 1 - pow(-2 * c + 2, 3) / 2
        }
        let end = cubicEaseInOut(p / 0.72)
        let start = cubicEaseInOut((p - 0.22) / 0.78)
        return (start: min(start, end), end: end)
    }

    var body: some View {
        VStack(spacing: 22) {
            SaveInkEntryBrand(usesBrandTint: false)

            TimelineView(.animation(paused: reduceMotion || debugRailPhase != nil)) { context in
                let progress: CGFloat = {
                    if let debugRailPhase {
                        return min(max(debugRailPhase, 0), 1)
                    }
                    let elapsed = max(0, context.date.timeIntervalSince(animationOrigin))
                    return CGFloat(elapsed / Self.cycleDuration)
                }()
                let span = Self.indeterminateSpan(progress: progress, reduceMotion: reduceMotion)
                let rawFillWidth = (span.end - span.start) * Self.railWidth
                let fillWidth = rawFillWidth.isFinite ? max(0, rawFillWidth) : 0

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AuthEditsPalette.hairline)
                        .frame(width: Self.railWidth, height: Self.railHeight)

                    if fillWidth > 0.2 {
                        Capsule()
                            .fill(AuthEditsPalette.ink)
                            .frame(width: fillWidth, height: Self.railHeight)
                            .offset(x: span.start * Self.railWidth)
                    }
                }
                .frame(width: Self.railWidth, height: Self.railHeight, alignment: .leading)
                .clipShape(Capsule())
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AuthEditsPalette.canvas)
        .preferredColorScheme(.light)
        .onAppear {
            animationOrigin = Date()
        }
    }
}

private struct SaveInkEntryBrand: View {
    var usesBrandTint = false

    var body: some View {
        Image("SavvyWordmark")
            .renderingMode(.template)
            .resizable()
            .foregroundStyle(AuthEditsPalette.ink)
            .scaledToFit()
            .frame(width: 164)
            .accessibilityLabel("Savvy")
            .accessibilityAddTraits(.isHeader)
    }
}

/// Pure normalized single-stroke perimeter + loop path for `SavvyOneLineOpeningView` (`03-oneline.mp4`).
nonisolated struct SavvyOneLineInkPath: Shape {
    func path(in rect: CGRect) -> Path {
        guard rect.width > 1, rect.height > 1 else { return Path() }
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + w * x, y: rect.minY + h * y)
        }
        func addLoop(to p: inout Path, center: CGPoint, radius: CGFloat, startAngle: CGFloat) {
            let r = radius
            let steps = 14
            for i in 1...steps {
                let a = startAngle + CGFloat(i) / CGFloat(steps) * (.pi * 2.0)
                let next = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
                p.addLine(to: next)
            }
        }

        var p = Path()
        // 1. Start near bottom-left and bounce playfully across the bottom walk stage
        p.move(to: pt(0.06, 0.85))
        p.addCurve(to: pt(0.24, 0.78), control1: pt(0.10, 0.72), control2: pt(0.18, 0.72))
        p.addCurve(to: pt(0.46, 0.77), control1: pt(0.30, 0.89), control2: pt(0.38, 0.89))
        p.addCurve(to: pt(0.70, 0.77), control1: pt(0.54, 0.88), control2: pt(0.62, 0.88))
        p.addCurve(to: pt(0.88, 0.72), control1: pt(0.78, 0.70), control2: pt(0.86, 0.78))

        // 2. Climb up right perimeter with circular doodle loops
        p.addCurve(to: pt(0.86, 0.61), control1: pt(0.93, 0.67), control2: pt(0.91, 0.62))
        addLoop(to: &p, center: pt(0.84, 0.59), radius: min(w, h) * 0.068, startAngle: 0.2)
        p.addCurve(to: pt(0.87, 0.44), control1: pt(0.94, 0.54), control2: pt(0.94, 0.48))
        addLoop(to: &p, center: pt(0.84, 0.43), radius: min(w, h) * 0.068, startAngle: 0.25)

        // 3. Sweep across top perimeter (coffee -> heart -> compass loops)
        p.addCurve(to: pt(0.76, 0.24), control1: pt(0.92, 0.33), control2: pt(0.86, 0.24))
        addLoop(to: &p, center: pt(0.73, 0.24), radius: min(w, h) * 0.068, startAngle: 0.0)
        p.addCurve(to: pt(0.50, 0.22), control1: pt(0.65, 0.16), control2: pt(0.57, 0.16))
        addLoop(to: &p, center: pt(0.48, 0.22), radius: min(w, h) * 0.062, startAngle: -0.2)
        p.addCurve(to: pt(0.22, 0.25), control1: pt(0.39, 0.16), control2: pt(0.30, 0.17))
        addLoop(to: &p, center: pt(0.20, 0.25), radius: min(w, h) * 0.064, startAngle: -0.4)

        // 4. Drop down left perimeter and curl gracefully straight into dead center
        p.addCurve(to: pt(0.16, 0.44), control1: pt(0.11, 0.32), control2: pt(0.10, 0.39))
        addLoop(to: &p, center: pt(0.17, 0.44), radius: min(w, h) * 0.064, startAngle: .pi * 0.85)
        p.addCurve(to: pt(0.20, 0.56), control1: pt(0.10, 0.51), control2: pt(0.12, 0.58))
        addLoop(to: &p, center: pt(0.21, 0.55), radius: min(w, h) * 0.058, startAngle: .pi * 0.75)

        // 5. Final flourish leading into centered Savvy wordmark
        p.addCurve(to: pt(0.49, 0.50), control1: pt(0.30, 0.52), control2: pt(0.39, 0.54))
        return p
    }
}

/// 100% native 120Hz SwiftUI one-line walking-girl loading animation (`03-oneline.mp4`):
/// Draws a single continuous `#111111` ink line around the safe perimeter, popping our walking girl
/// (`MemoryWalkerWalk00` & `MemoryWalkerWalk03`) and playful travel/food doodles in with blur-to-sharp
/// springs along the way, finishing with a left-to-right brush reveal of `SavvyWordmark` in dead center.
@MainActor
struct SavvyOneLineOpeningView: View {
    var debugProgress: CGFloat? = nil
    var showsGetStartedCTA: Bool = false
    var onGetStarted: (() -> Void)? = nil

    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var waypointEmojiFontSize: CGFloat = 22
    @State private var animationStartDate: Date? = nil
    @State private var animationCompleted = false
    @State private var showsLanguageSheet = false

    static let drawDuration: TimeInterval = 2.9

    private struct StickerWaypoint: Identifiable {
        let id: String
        let x: CGFloat
        let y: CGFloat
        let threshold: CGFloat
        let emoji: String?
        let walkerAsset: String?
        let flipped: Bool
    }

    private static let waypoints: [StickerWaypoint] = [
        StickerWaypoint(id: "walker-left", x: 0.16, y: 0.77, threshold: 0.07, emoji: nil, walkerAsset: "MemoryWalkerWalk00", flipped: false),
        StickerWaypoint(id: "noodle", x: 0.48, y: 0.78, threshold: 0.17, emoji: "🍜", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "walker-right", x: 0.84, y: 0.76, threshold: 0.27, emoji: nil, walkerAsset: "MemoryWalkerWalk03", flipped: true),
        StickerWaypoint(id: "pin", x: 0.84, y: 0.59, threshold: 0.37, emoji: "📍", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "cake", x: 0.84, y: 0.43, threshold: 0.47, emoji: "🍰", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "coffee", x: 0.73, y: 0.24, threshold: 0.56, emoji: "☕️", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "heart-top", x: 0.48, y: 0.22, threshold: 0.63, emoji: "❤️", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "compass", x: 0.20, y: 0.25, threshold: 0.70, emoji: "🗺️", walkerAsset: nil, flipped: false),
        StickerWaypoint(id: "matcha", x: 0.17, y: 0.44, threshold: 0.76, emoji: "🍵", walkerAsset: nil, flipped: false)
    ]

    /// Pure smoothstep progress calculator over `drawDuration` so ink, stickers, and wordmark
    /// genuinely unfold sequentially frame-by-frame rather than firing together at `t = 0`.
    static func progress(elapsed: TimeInterval) -> CGFloat {
        let linear = min(1.0, max(0.0, elapsed / drawDuration))
        return CGFloat(linear * linear * (3.0 - 2.0 * linear))
    }

    /// Softens the continuous perimeter ink stroke once finished in welcome mode (`03-oneline.mp4` 00:04)
    /// so `SavvyWordmark`, tagline, stickers, and the black "Get started →" pill carry clear hierarchy.
    nonisolated static func inkLineOpacity(progress: CGFloat, showsGetStartedCTA: Bool) -> Double {
        guard showsGetStartedCTA else { return 1.0 }
        guard progress >= 0.94 else { return 1.0 }
        let t = min(1.0, max(0.0, Double((progress - 0.94) / 0.06)))
        return 1.0 - (0.82 * t)
    }

    /// Normalized reveal factor (`0...1`) for the welcome tagline and "Get started →" button.
    nonisolated static func ctaRevealProgress(progress: CGFloat) -> Double {
        guard progress >= 0.84 else { return 0.0 }
        return min(1.0, max(0.0, Double((progress - 0.84) / 0.16)))
    }

    private var shouldSkipIntroAnimationForUITests: Bool {
        guard showsGetStartedCTA else { return false }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--uitest-skip-opening") { return true }
        return args.contains("--uitest-reset-onboarding") && !args.contains("--uitest-show-onboarding-intro")
    }

    private func resolvedProgress(at date: Date) -> CGFloat {
        if let debugProgress { return min(max(debugProgress, 0), 1) }
        if reduceMotion || animationCompleted || shouldSkipIntroAnimationForUITests { return 1.0 }
        guard let start = animationStartDate else { return 0.0 }
        return Self.progress(elapsed: date.timeIntervalSince(start))
    }

    private var getStartedTitle: String {
        languageSettings.localized(
            english: "Get started",
            traditionalChinese: "開始使用",
            simplifiedChinese: "开始使用",
            japanese: "はじめる",
            korean: "시작하기"
        )
    }

    private var taglineText: String {
        languageSettings.localized(
            english: "Save the link. Stamp the map.",
            traditionalChinese: "存下心動的店，走進你的地圖。",
            simplifiedChinese: "存下心动的店，走进你的地图。",
            japanese: "リンクを保存して、地図にスタンプを。",
            korean: "링크를 저장하고, 지도에 스탬프를 찍어 보세요."
        )
    }

    var body: some View {
        let timelinePaused = debugProgress != nil || reduceMotion || animationCompleted || shouldSkipIntroAnimationForUITests
        TimelineView(.animation(paused: timelinePaused)) { timeline in
            let p = resolvedProgress(at: timeline.date)
            let wordReveal = min(1, max(0, (p - 0.72) / 0.28))
            let ctaReveal = Self.ctaRevealProgress(progress: p)
            let lineOpacity = Self.inkLineOpacity(progress: p, showsGetStartedCTA: showsGetStartedCTA)

            VStack(spacing: 0) {
                GeometryReader { geo in
                    let w = geo.size.width.isFinite ? max(0, geo.size.width) : 0
                    let h = geo.size.height.isFinite ? max(0, geo.size.height) : 0

                    ZStack {
                        // Continuous single hand-drawn `#111111` ink line (softens on welcome completion)
                        SavvyOneLineInkPath()
                            .trim(from: 0, to: p)
                            .stroke(
                                AuthEditsPalette.ink.opacity(lineOpacity),
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                            )
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.42), value: lineOpacity)

                        // Waypoint stickers popping in sequentially as the ink reaches each loop
                        ForEach(Self.waypoints) { wp in
                            let visible = p >= wp.threshold
                            Group {
                                if let asset = wp.walkerAsset {
                                    Image(asset)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 58, height: 74)
                                        .scaleEffect(x: wp.flipped ? -1 : 1, y: 1)
                                } else if let emoji = wp.emoji {
                                    Text(emoji)
                                        .font(.system(size: waypointEmojiFontSize))
                                        .frame(width: 44, height: 44)
                                        .background(Color.white, in: Circle())
                                        .overlay(Circle().stroke(AuthEditsPalette.ink, lineWidth: 1.8))
                                }
                            }
                            .scaleEffect(visible ? 1.0 : 0.84)
                            .blur(radius: visible || reduceMotion ? 0 : 6)
                            .opacity(visible ? 1 : 0)
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.74),
                                value: visible
                            )
                            .position(x: w * wp.x, y: h * wp.y)
                        }

                        // Centered `SavvyWordmark` left-to-right brush mask reveal (`progress 0.72 -> 1.0`)
                        VStack(spacing: 10) {
                            Image("SavvyWordmark")
                                .renderingMode(.original)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 172)
                                .mask(alignment: .leading) {
                                    Rectangle()
                                        .frame(width: 172 * max(0.001, wordReveal))
                                }
                                .scaleEffect(wordReveal > 0.05 ? (0.94 + 0.06 * wordReveal) : 0.94)
                                .opacity(wordReveal > 0.01 ? 1 : 0)
                                .accessibilityLabel("Savvy")
                                .accessibilityAddTraits(.isHeader)

                            if showsGetStartedCTA {
                                Text(taglineText)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AuthEditsPalette.muted)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 48)
                                    .opacity(ctaReveal)
                                    .offset(y: reduceMotion ? 0 : (1 - ctaReveal) * 6)
                            }
                        }
                        .position(x: w * 0.50, y: h * 0.49)
                    }
                    .overlay {
                        if showsGetStartedCTA && !animationCompleted {
                            Button {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                    animationCompleted = true
                                }
                            } label: {
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(languageSettings.localized(
                                english: "Skip intro animation",
                                traditionalChinese: "略過開場動畫",
                                simplifiedChinese: "跳过开场动画",
                                japanese: "イントロアニメーションをスキップ",
                                korean: "인트로 애니메이션 건너뛰기"
                            ))
                            .accessibilityIdentifier("opening.skipIntro")
                        }
                    }
                }

                if showsGetStartedCTA {
                    Button {
                        SaveHaptics.select()
                        onGetStarted?()
                    } label: {
                        HStack(spacing: 8) {
                            Text(getStartedTitle)
                                .font(.headline)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: 380, minHeight: 56)
                        .background(AuthEditsPalette.ink, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                    .opacity(ctaReveal)
                    .offset(y: reduceMotion ? 0 : (1 - ctaReveal) * 14)
                    .allowsHitTesting(ctaReveal > 0.2)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .accessibilityLabel(getStartedTitle)
                    .accessibilityIdentifier("onboarding.primary")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AuthEditsPalette.canvas.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                if showsGetStartedCTA {
                    Button {
                        SaveHaptics.tap()
                        showsLanguageSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                                .font(.footnote.weight(.semibold))
                                .accessibilityHidden(true)
                            Text(languageBadgeText)
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(AuthEditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 44, minHeight: 36)
                        .background(AuthEditsPalette.field, in: Capsule())
                        .overlay(Capsule().stroke(AuthEditsPalette.hairline, lineWidth: 0.75))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                    .padding(.trailing, 20)
                    .padding(.top, 8)
                    .accessibilityLabel(languageSettings.localized(
                        english: "Choose language",
                        traditionalChinese: "選擇語言",
                        simplifiedChinese: "选择语言",
                        japanese: "言語を選択",
                        korean: "언어 선택"
                    ))
                    .accessibilityIdentifier("onboarding.language")
                }
            }
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showsLanguageSheet) {
            oneLineLanguageSheet
        }
        .task(id: reduceMotion) {
            guard debugProgress == nil else { return }
            if reduceMotion || shouldSkipIntroAnimationForUITests {
                animationCompleted = true
                return
            }
            animationStartDate = Date()
            animationCompleted = false
            try? await Task.sleep(for: .milliseconds(Int((Self.drawDuration + 0.08) * 1000)))
            guard !Task.isCancelled else { return }
            animationCompleted = true
        }
    }

    private var languageBadgeText: String {
        switch languageSettings.language {
        case .english: return "EN"
        case .traditionalChinese: return "繁中"
        case .simplifiedChinese: return "简中"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    private var oneLineLanguageSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(languageSettings.text(.chooseLanguage))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(AuthEditsPalette.ink)
                    Spacer()
                    Button {
                        SaveHaptics.tap()
                        showsLanguageSheet = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(AuthEditsPalette.ink)
                            .frame(width: 36, height: 36)
                            .background(AuthEditsPalette.field, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                    .accessibilityLabel(languageSettings.localized(
                        english: "Close",
                        traditionalChinese: "關閉",
                        simplifiedChinese: "关闭",
                        japanese: "閉じる",
                        korean: "닫기"
                    ))
                }

                ForEach(AppLanguagePreference.allCases) { choice in
                    let selected = languageSettings.preference == choice
                    Button {
                        SaveHaptics.select()
                        languageSettings.preference = choice
                        showsLanguageSheet = false
                    } label: {
                        HStack {
                            Text(choice.displayName(language: languageSettings.language))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(AuthEditsPalette.ink)
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(selected ? AuthEditsPalette.ink : AuthEditsPalette.muted.opacity(0.45))
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(AuthEditsPalette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(selected ? AuthEditsPalette.ink : AuthEditsPalette.hairline, lineWidth: selected ? 1.5 : 0.75)
                        )
                    }
                    .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.language.\(choice.rawValue)")
                }
            }
            .padding(24)
        }
        .background(AuthEditsPalette.canvas.ignoresSafeArea())
        .preferredColorScheme(.light)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Sign In View

/// Cutout Editorial + Edits Monochrome tokens used by `SignInView`.
enum SavvyCutoutEditorialPalette {
    static let paper = Color(hex: "F7F5F0")
    static let canvas = Color.white
    static let surface = Color(hex: "F2F2F5")
    static let pill = Color(hex: "EBEBEF")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let struck = Color(hex: "8E8E93")
    static let hairline = Color(hex: "E5E5EA")
    static let brandBlush = Color(hex: "FADCE8")
    static let brandIndigo = Color(hex: "4946C7")

    static let pressAnimation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let enterAnimation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
}

private enum SavvySignInHeroPhotoSource {
    case catalog(String)
    case bundledVenue(String)
}

/// Renders bundled venue or asset-catalog photography as a tactile Polaroid-style
/// editorial place card for `SignInView`'s hero cluster.
private struct SavvyCutoutPhotoCard: View {
    let source: SavvySignInHeroPhotoSource
    let fallbackSymbol: String
    let width: CGFloat
    let height: CGFloat
    var rotationDegrees: Double = 0
    var isFocal: Bool = false

    var body: some View {
        let photoInset: CGFloat = isFocal ? 4.5 : 4
        let bottomChin: CGFloat = isFocal ? 13 : 10
        let innerRadius: CGFloat = isFocal ? 10 : 9
        let outerRadius: CGFloat = innerRadius + photoInset
        let photoWidth = max(1, width - photoInset * 2)
        let photoHeight = max(1, height - photoInset - bottomChin)

        Group {
            switch source {
            case .catalog(let name):
                Image(name)
                    .resizable()
                    .scaledToFill()
            case .bundledVenue(let filename):
                if let image = Self.loadBundledPhoto(named: filename) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    fallbackView
                }
            }
        }
        .frame(width: photoWidth, height: photoHeight)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
        .padding(.top, photoInset)
        .padding(.horizontal, photoInset)
        .padding(.bottom, bottomChin)
        .frame(width: width, height: height, alignment: .top)
        .background(
            SavvyCutoutEditorialPalette.canvas,
            in: RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 0.5)
        )
        .shadow(
            color: Color.black.opacity(isFocal ? 0.14 : 0.10),
            radius: isFocal ? 12 : 9,
            y: isFocal ? 6 : 4
        )
        .rotationEffect(.degrees(rotationDegrees))
        .accessibilityHidden(true)
    }

    private var fallbackView: some View {
        ZStack {
            SavvyCutoutEditorialPalette.surface
            Image(systemName: fallbackSymbol)
                .font(.system(size: width * 0.30, weight: .semibold))
                .foregroundStyle(SavvyCutoutEditorialPalette.ink)
        }
    }

    private static func loadBundledPhoto(named filename: String) -> UIImage? {
        SavvyLocalImageCache.bundledImage(named: filename, subdirectory: "BundledVenuePhotos")
    }
}

/// Crisp vector 4-color Google "G" mark rendered from the standard 24×24 identity geometry.
private struct SavvyGoogleGMark: View {
    var size: CGFloat = 18

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24.0
            guard scale > 0 else { return }
            let xOffset = (canvasSize.width - 24.0 * scale) / 2.0
            let yOffset = (canvasSize.height - 24.0 * scale) / 2.0

            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: xOffset + x * scale, y: yOffset + y * scale)
            }

            var green = Path()
            green.move(to: p(12, 23))
            green.addCurve(to: p(19.28, 20.34), control1: p(14.97, 23), control2: p(17.46, 22.02))
            green.addLine(to: p(15.71, 17.57))
            green.addCurve(to: p(12, 18.63), control1: p(14.73, 18.23), control2: p(13.48, 18.63))
            green.addCurve(to: p(5.84, 14.10), control1: p(9.14, 18.63), control2: p(6.71, 16.70))
            green.addLine(to: p(2.18, 14.10))
            green.addLine(to: p(2.18, 16.94))
            green.addCurve(to: p(12, 23), control1: p(3.99, 20.53), control2: p(7.70, 23))
            green.closeSubpath()
            context.fill(green, with: .color(Color(hex: "34A853")))

            var yellow = Path()
            yellow.move(to: p(5.84, 14.09))
            yellow.addCurve(to: p(5.49, 12), control1: p(5.62, 13.43), control2: p(5.49, 12.73))
            yellow.addCurve(to: p(5.84, 9.91), control1: p(5.49, 11.27), control2: p(5.62, 10.57))
            yellow.addLine(to: p(5.84, 7.07))
            yellow.addLine(to: p(2.18, 7.07))
            yellow.addCurve(to: p(1, 12), control1: p(1.43, 8.55), control2: p(1, 10.22))
            yellow.addCurve(to: p(2.18, 16.93), control1: p(1, 13.78), control2: p(1.43, 15.45))
            yellow.addLine(to: p(5.03, 14.71))
            yellow.addLine(to: p(5.84, 14.09))
            yellow.closeSubpath()
            context.fill(yellow, with: .color(Color(hex: "FBBC05")))

            var red = Path()
            red.move(to: p(12, 5.38))
            red.addCurve(to: p(16.21, 7.02), control1: p(13.62, 5.38), control2: p(15.06, 5.94))
            red.addLine(to: p(19.36, 3.87))
            red.addCurve(to: p(12, 1), control1: p(17.45, 2.09), control2: p(14.97, 1))
            red.addCurve(to: p(2.18, 7.07), control1: p(7.70, 1), control2: p(3.99, 3.47))
            red.addLine(to: p(5.84, 9.91))
            red.addCurve(to: p(12, 5.38), control1: p(6.71, 7.31), control2: p(9.14, 5.38))
            red.closeSubpath()
            context.fill(red, with: .color(Color(hex: "EA4335")))

            var blue = Path()
            blue.move(to: p(22.56, 12.25))
            blue.addCurve(to: p(22.36, 10), control1: p(22.56, 11.47), control2: p(22.49, 10.72))
            blue.addLine(to: p(12, 10))
            blue.addLine(to: p(12, 14.26))
            blue.addLine(to: p(17.92, 14.26))
            blue.addCurve(to: p(15.71, 17.57), control1: p(17.66, 15.63), control2: p(16.88, 16.79))
            blue.addLine(to: p(15.71, 20.34))
            blue.addLine(to: p(19.28, 20.34))
            blue.addCurve(to: p(22.56, 12.25), control1: p(21.36, 18.42), control2: p(22.56, 15.60))
            blue.closeSubpath()
            context.fill(blue, with: .color(Color(hex: "4285F4")))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum SignInFocusField: Hashable, Sendable {
    case email
    case code

    var scrollActionID: String {
        switch self {
        case .email: "signin.sendCode"
        case .code: "signin.verify"
        }
    }
}

enum SignInLayoutPolicy {
    /// Only the OTP verification step collapses the brand stage and hides other
    /// sign-in providers. Focusing the inline email field keeps the full sign-in
    /// screen intact so the user types directly in place without popping into a
    /// separate "Continue with Email" view.
    static func collapsesHeroStage(showEmailCode: Bool, focusedField: SignInFocusField?) -> Bool {
        showEmailCode
    }

    static func showsProviderButtons(showEmailCode: Bool, focusedField: SignInFocusField?) -> Bool {
        !showEmailCode
    }

    static func showsEmailToggle(showEmailCode: Bool, focusedField: SignInFocusField?) -> Bool {
        !showEmailCode
    }

    static func showsEmailInputRow(
        showEmailCode: Bool,
        isEmailExpanded: Bool,
        focusedField: SignInFocusField?
    ) -> Bool {
        !showEmailCode && isEmailExpanded
    }

    static func isCompactStage(viewportHeight: CGFloat) -> Bool {
        viewportHeight < 710
    }
}

struct SignInView: View {
    var onBack: (() -> Void)? = nil

    @EnvironmentObject var authService: PrivyAuthService
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var heroTitleSize: CGFloat = 25
    @ScaledMetric(relativeTo: .title3) private var compactHeroTitleSize: CGFloat = 22
    @State private var email = ""
    @State private var isEmailExpanded: Bool = ProcessInfo.processInfo.arguments.contains("--uitest-review-demo-offline")
    @State private var showEmailCode = false
    @State private var verificationCode = ""
    @State private var isLoading = false
    @State private var stageAppeared = false
    @FocusState private var focusedField: SignInFocusField?
    @State private var unkeyboardedViewportHeight: CGFloat = 0
    @State private var errorTitle = ""
    @State private var errorMessage: String?

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canSendEmailCode: Bool {
        trimmedEmail.contains("@") && trimmedEmail.contains(".") && !isLoading
    }

    private var signingInLabel: String {
        languageSettings.localized(
            english: "Signing in…",
            traditionalChinese: "正在登入…",
            simplifiedChinese: "正在登录…",
            japanese: "サインイン中…",
            korean: "로그인 중…"
        )
    }

    private var focusedActionID: String? {
        focusedField?.scrollActionID
    }

    private var collapsesHeroStage: Bool {
        SignInLayoutPolicy.collapsesHeroStage(
            showEmailCode: showEmailCode,
            focusedField: focusedField
        )
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            GeometryReader { proxy in
                let safeHeight = proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
                let stageViewportHeight = (unkeyboardedViewportHeight.isFinite && unkeyboardedViewportHeight > 0)
                    ? unkeyboardedViewportHeight
                    : safeHeight
                let compact = SignInLayoutPolicy.isCompactStage(viewportHeight: stageViewportHeight)
                ScrollView {
                    VStack(spacing: 0) {
                        if !collapsesHeroStage {
                            Spacer(minLength: compact ? 50 : 58)

                            editorialBrandStage(compact: compact)
                                .padding(.top, compact ? 4 : 6)
                                .padding(.bottom, compact ? 16 : 22)
                                .transition(
                                    reduceMotion
                                        ? .identity
                                        : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                                )
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            if collapsesHeroStage {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(languageSettings.localized(
                                        english: "Enter your code",
                                        traditionalChinese: "輸入驗證碼",
                                        simplifiedChinese: "输入验证码",
                                        japanese: "認証コードを入力",
                                        korean: "인증 코드 입력"
                                    ))
                                        .font(.title2.weight(.bold))
                                        .tracking(-0.3)
                                        .foregroundStyle(SavvyCutoutEditorialPalette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityIdentifier("signin.title")
                                }
                                .padding(.bottom, 2)
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                if SignInLayoutPolicy.showsProviderButtons(
                                    showEmailCode: showEmailCode,
                                    focusedField: focusedField
                                ) {
                                    appleSignInButton
                                    googleSignInButton
                                    socialEmailDivider
                                }
                                emailSignInSection
                            }
                            .disabled(isLoading)

                            if showEmailCode {
                                Button {
                                    SaveHaptics.tap()
                                    focusedField = nil
                                    verificationCode = ""
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                        showEmailCode = false
                                    }
                                } label: {
                                    Text(languageSettings.localized(
                                        english: "Back to sign-in options",
                                        traditionalChinese: "返回登入選項",
                                        simplifiedChinese: "返回登录选项",
                                        japanese: "サインイン方法に戻る",
                                        korean: "로그인 옵션으로 돌아가기"
                                    ))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                                .disabled(isLoading)
                                .accessibilityIdentifier("signin.backToOptions")
                            }

                            if isLoading {
                                HStack(spacing: 10) {
                                    ProgressView().tint(SavvyCutoutEditorialPalette.ink)
                                    Text(signingInLabel)
                                        .font(.subheadline.weight(.medium))
                                }
                                .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 2)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("signin.loading")
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding(compact ? 18 : 20)
                        .frame(maxWidth: 420, alignment: .leading)
                        .background(
                            SavvyCutoutEditorialPalette.canvas,
                            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(SavvyCutoutEditorialPalette.hairline, lineWidth: 0.75)
                        )
                        .shadow(color: Color.black.opacity(0.05), radius: 14, y: 4)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isLoading)
                        .padding(.horizontal, 20)
                        .padding(.top, collapsesHeroStage ? 20 : 0)
                        .padding(.bottom, collapsesHeroStage ? 24 : 0)

                        if !collapsesHeroStage {
                            Spacer(minLength: compact ? 12 : 20)
                            legalFooter
                                .padding(.bottom, compact ? 10 : 16)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: safeHeight, alignment: collapsesHeroStage ? .top : .center)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .clipped()
            .onChange(of: isEmailExpanded) { _, expanded in
                guard expanded else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    scrollProxy.scrollTo(SignInFocusField.email.scrollActionID, anchor: .bottom)
                }
            }
            .onChange(of: focusedField) { _, field in
                guard let actionID = field?.scrollActionID else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    scrollProxy.scrollTo(actionID, anchor: UnitPoint(x: 0.5, y: 0.94))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                guard let focusedActionID else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    scrollProxy.scrollTo(focusedActionID, anchor: UnitPoint(x: 0.5, y: 0.94))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard let focusedActionID else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    scrollProxy.scrollTo(focusedActionID, anchor: UnitPoint(x: 0.5, y: 0.94))
                }
            }
        }
        .background {
            SavvyCutoutEditorialPalette.paper
                .ignoresSafeArea()
            GeometryReader { fullProxy in
                Color.clear
                    .onAppear {
                        if fullProxy.size.height.isFinite, fullProxy.size.height > 0 {
                            unkeyboardedViewportHeight = fullProxy.size.height
                        }
                    }
                    .onChange(of: fullProxy.size.height) { _, newHeight in
                        if newHeight.isFinite, newHeight > 0 {
                            unkeyboardedViewportHeight = newHeight
                        }
                    }
            }
            .ignoresSafeArea(.keyboard)
        }
        .overlay(alignment: .top) {
            if !collapsesHeroStage {
                ZStack {
                    Image("SavvyWordmark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 23)
                        .foregroundStyle(SavvyCutoutEditorialPalette.ink.opacity(0.92))
                        .allowsHitTesting(false)
                        .accessibilityLabel("Savvy")
                        .accessibilityAddTraits(.isHeader)

                    HStack {
                        if let onBack {
                            Button {
                                SaveHaptics.tap()
                                focusedField = nil
                                onBack()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(SavvyCutoutEditorialPalette.ink)
                                    .frame(width: 44, height: 44)
                                    .background(SavvyCutoutEditorialPalette.canvas, in: Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(SavvyCutoutEditorialPalette.hairline, lineWidth: 0.75)
                                    )
                                    .shadow(color: Color.black.opacity(0.05), radius: 6, y: 2)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                            .accessibilityLabel(languageSettings.localized(
                                english: "Back",
                                traditionalChinese: "返回",
                                simplifiedChinese: "返回",
                                japanese: "戻る",
                                korean: "뒤로"
                            ))
                            .accessibilityIdentifier("signin.back")
                        }
                        Spacer()
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
        }
        .preferredColorScheme(.light)
        .tint(SavvyCutoutEditorialPalette.ink)
        .onAppear {
            if reduceMotion {
                stageAppeared = true
            } else {
                withAnimation(SavvyCutoutEditorialPalette.enterAnimation) {
                    stageAppeared = true
                }
            }
        }
        .onChange(of: isLoading) { _, loading in
            if loading {
                UIAccessibility.post(notification: .announcement, argument: signingInLabel)
            }
        }
        .alert(
            errorTitle.isEmpty ? languageSettings.text(.cantSignIn) : errorTitle,
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(languageSettings.text(.ok)) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func editorialBrandStage(compact: Bool) -> some View {
        let sideWidth: CGFloat = compact ? 68 : 78
        let sideHeight: CGFloat = compact ? 84 : 96
        let centerWidth: CGFloat = compact ? 82 : 96
        let centerHeight: CGFloat = compact ? 100 : 116
        let sideOffset: CGFloat = compact ? 64 : 74

        return VStack(spacing: compact ? 16 : 20) {
            // Elevated fanned real-photo Polaroids echoing Savvy's editorial onboarding wall.
            ZStack {
                SavvyCutoutPhotoCard(
                    source: .catalog("OnboardingExampleNanxiang"),
                    fallbackSymbol: "fork.knife",
                    width: sideWidth,
                    height: sideHeight,
                    rotationDegrees: -9
                )
                .offset(x: -sideOffset, y: 8)
                .zIndex(1)

                SavvyCutoutPhotoCard(
                    source: .bundledVenue("fu-hang-soy-milk.jpg"),
                    fallbackSymbol: "cup.and.saucer.fill",
                    width: sideWidth,
                    height: sideHeight,
                    rotationDegrees: 9
                )
                .offset(x: sideOffset, y: 8)
                .zIndex(1)

                SavvyCutoutPhotoCard(
                    source: .catalog("OnboardingNightCafe"),
                    fallbackSymbol: "mappin.and.ellipse",
                    width: centerWidth,
                    height: centerHeight,
                    rotationDegrees: 0,
                    isFocal: true
                )
                .offset(y: -3)
                .zIndex(2)
            }
            .frame(height: compact ? 112 : 128)

            VStack(spacing: 7) {
                Text(languageSettings.localized(
                    english: "Keep every spot worth going back to",
                    traditionalChinese: "存下每一間不想忘記的好店",
                    simplifiedChinese: "存下每一家不想忘记的好店",
                    japanese: "また行きたい場所を、ぜんぶ残そう",
                    korean: "다시 가고 싶은 모든 장소를 남겨 두세요"
                ))
                .font(.system(size: compact ? compactHeroTitleSize : heroTitleSize, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(SavvyCutoutEditorialPalette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("signin.title")

                Text(languageSettings.localized(
                    english: "Saved places, check-ins, and trips — synced across devices.",
                    traditionalChinese: "收藏好店、到店打卡與城市行程，跨裝置帶著走。",
                    simplifiedChinese: "收藏好店、到店打卡与城市行程，跨设备带着走。",
                    japanese: "保存した場所・チェックイン・旅を全端末で同期。",
                    korean: "저장한 장소, 체크인, 여행을 기기 간 동기화해요."
                ))
                .font(compact ? .footnote : .subheadline)
                .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
        }
        .scaleEffect(stageAppeared ? 1 : 0.95)
        .opacity(stageAppeared ? 1 : 0)
    }

    private var socialEmailDivider: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(SavvyCutoutEditorialPalette.hairline)
                .frame(height: 0.75)
            Text(languageSettings.localized(
                english: "or",
                traditionalChinese: "或",
                simplifiedChinese: "或",
                japanese: "または",
                korean: "또는"
            ))
            .font(.caption.weight(.medium))
            .foregroundStyle(SavvyCutoutEditorialPalette.struck)
            Rectangle()
                .fill(SavvyCutoutEditorialPalette.hairline)
                .frame(height: 0.75)
        }
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }

    private var legalFooter: some View {
        Text(legalFooterAttributedText)
            .font(.caption)
            .foregroundStyle(SavvyCutoutEditorialPalette.struck)
            .tint(SavvyCutoutEditorialPalette.muted)
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 28)
            .padding(.vertical, 6)
            .accessibilityIdentifier("signin.legal")
    }

    private var legalFooterAttributedText: AttributedString {
        let termsTitle = languageSettings.localized(
            english: "Terms",
            traditionalChinese: "使用條款",
            simplifiedChinese: "使用条款",
            japanese: "利用規約",
            korean: "이용약관"
        )
        let privacyTitle = languageSettings.localized(
            english: "Privacy Policy",
            traditionalChinese: "隱私政策",
            simplifiedChinese: "隐私政策",
            japanese: "プライバシーポリシー",
            korean: "개인정보 처리방침"
        )
        let fullText: String
        switch languageSettings.language {
        case .english:
            fullText = "By continuing, you agree to our \(termsTitle) and \(privacyTitle)."
        case .traditionalChinese:
            fullText = "繼續即表示同意\(termsTitle)與\(privacyTitle)。"
        case .simplifiedChinese:
            fullText = "继续即表示同意\(termsTitle)与\(privacyTitle)。"
        case .japanese:
            fullText = "続行すると、\(termsTitle)と\(privacyTitle)に同意したことになります。"
        case .korean:
            fullText = "계속하면 \(termsTitle) 및 \(privacyTitle)에 동의하게 됩니다."
        }

        var attributed = AttributedString(fullText)
        let languageCode = languageSettings.language.rawValue
        if let termsURL = SAVEProAccessPolicy.Legal.termsURL(languageCode: languageCode),
           let range = attributed.range(of: termsTitle) {
            attributed[range].link = termsURL
            attributed[range].foregroundColor = SavvyCutoutEditorialPalette.muted
            attributed[range].underlineStyle = .single
        }
        if let privacyURL = SAVEProAccessPolicy.Legal.privacyURL(languageCode: languageCode),
           let range = attributed.range(of: privacyTitle) {
            attributed[range].link = privacyURL
            attributed[range].foregroundColor = SavvyCutoutEditorialPalette.muted
            attributed[range].underlineStyle = .single
        }
        return attributed
    }

    private func presentAuthError(_ error: Error) {
        let rawMessage = error.localizedDescription
        print("Savvy sign-in failed: \(rawMessage)")
        SaveHaptics.warning()

        if rawMessage.contains("disallowed_login_method") || rawMessage.contains("not allowed") {
            errorTitle = languageSettings.text(.googleNotEnabled)
            errorMessage = languageSettings.text(.googleNotEnabledMessage)
        } else if rawMessage.contains("invalid_native_app_id")
            || rawMessage.contains("Invalid app client ID")
            || rawMessage.contains("Missing Privy config") {
            errorTitle = languageSettings.text(.appNotAllowed)
            errorMessage = languageSettings.text(.appNotAllowedMessage)
        } else {
            errorTitle = languageSettings.text(.cantSignIn)
            errorMessage = languageSettings.text(.genericSignInError)
        }
    }

    private var appleSignInButton: some View {
        SignInWithAppleButton {
            guard !isLoading else { return }
            SaveHaptics.tap()
            focusedField = nil
            isLoading = true
            Task {
                defer { isLoading = false }
                do {
                    try await authService.signInWithApple()
                    SaveHaptics.stamp()
                }
                catch { presentAuthError(error) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("signin.apple")
    }

    private var googleSignInButton: some View {
        Button(action: {
            guard !isLoading else { return }
            SaveHaptics.tap()
            focusedField = nil
            isLoading = true
            Task {
                defer { isLoading = false }
                do {
                    try await authService.signInWithGoogle()
                    SaveHaptics.stamp()
                }
                catch { presentAuthError(error) }
            }
        }) {
            HStack(spacing: 10) {
                SavvyGoogleGMark(size: 18)
                Text(languageSettings.text(.continueWithGoogle))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(SavvyCutoutEditorialPalette.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(SavvyCutoutEditorialPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(SavvyCutoutEditorialPalette.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
        .accessibilityIdentifier("signin.google")
    }

    private var emailSignInSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if SignInLayoutPolicy.showsEmailToggle(
                showEmailCode: showEmailCode,
                focusedField: focusedField
            ) {
                Button {
                    SaveHaptics.tap()
                    if isEmailExpanded {
                        focusedField = nil
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        isEmailExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "envelope")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                        Text(languageSettings.localized(
                            english: "Continue with Email",
                            traditionalChinese: "使用電子信箱繼續",
                            simplifiedChinese: "使用电子邮箱继续",
                            japanese: "メールで続ける",
                            korean: "이메일로 계속하기"
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SavvyCutoutEditorialPalette.ink)
                        Spacer(minLength: 8)
                        Image(systemName: isEmailExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        SavvyCutoutEditorialPalette.canvas,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(SavvyCutoutEditorialPalette.hairline, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
                .accessibilityIdentifier("signin.expandEmail")
            }

            if showEmailCode {
                VStack(alignment: .leading, spacing: 4) {
                    Text(languageSettings.localized(
                        english: "Enter the code sent to",
                        traditionalChinese: "輸入寄到以下信箱的驗證碼",
                        simplifiedChinese: "输入发送到以下邮箱的验证码",
                        japanese: "次のアドレスに届いた認証コードを入力",
                        korean: "다음 주소로 전송된 인증 코드를 입력하세요"
                    ))
                    .fixedSize(horizontal: false, vertical: true)
                    Text(email)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.footnote)
                .foregroundStyle(SavvyCutoutEditorialPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("signin.codeHint")

                SignInInputRow(
                    placeholder: languageSettings.text(.verificationCode),
                    text: $verificationCode,
                    buttonTitle: languageSettings.text(.verify),
                    keyboardType: .numberPad,
                    isDisabled: verificationCode.isEmpty || isLoading,
                    fieldAccessibilityID: "signin.codeField",
                    buttonAccessibilityID: "signin.verify",
                    focusedField: $focusedField,
                    focusValue: .code
                ) {
                    guard !isLoading else { return }
                    SaveHaptics.tap()
                    isLoading = true
                    Task {
                        defer { isLoading = false }
                        do {
                            try await authService.verifyEmailCode(verificationCode)
                            SaveHaptics.stamp()
                        }
                        catch { presentAuthError(error) }
                    }
                }
            } else if SignInLayoutPolicy.showsEmailInputRow(
                showEmailCode: showEmailCode,
                isEmailExpanded: isEmailExpanded,
                focusedField: focusedField
            ) {
                SignInInputRow(
                    placeholder: languageSettings.text(.emailAddress),
                    text: $email,
                    buttonTitle: languageSettings.text(.sendCode),
                    keyboardType: .emailAddress,
                    isDisabled: !canSendEmailCode,
                    fieldAccessibilityID: "signin.emailField",
                    buttonAccessibilityID: "signin.sendCode",
                    focusedField: $focusedField,
                    focusValue: .email
                ) {
                    guard !isLoading else { return }
                    SaveHaptics.tap()
                    isLoading = true
                    Task {
                        defer { isLoading = false }
                        do {
                            email = trimmedEmail
                            try await authService.signInWithEmail(trimmedEmail)
                            SaveHaptics.select()
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                showEmailCode = true
                            }
                        } catch {
                            presentAuthError(error)
                        }
                    }
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct SignInCutoutPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : SavvyCutoutEditorialPalette.pressAnimation, value: configuration.isPressed)
    }
}

enum PendingOnboardingClueAccess {
    static func isAvailable(text: String, ownerUserID: String, currentUserID: String?) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let currentUserID else { return false }
        return ownerUserID.isEmpty || ownerUserID == currentUserID
    }

    static func canMutate(ownerUserID: String, currentUserID: String?) -> Bool {
        guard let currentUserID else { return false }
        return ownerUserID.isEmpty || ownerUserID == currentUserID
    }

    static func ownerAfterMutation(newText: String, ownerUserID: String, currentUserID: String) -> String {
        guard !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return ownerUserID.isEmpty ? currentUserID : ownerUserID
    }
}

private struct SignInInputRow: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let placeholder: String
    @Binding var text: String
    let buttonTitle: String
    let keyboardType: UIKeyboardType
    let isDisabled: Bool
    // Stable hooks for UI tests / the App Store screenshot rail — the demo
    // sign-in flow types into these fields (see Tests/SAVEUITests).
    var fieldAccessibilityID: String = ""
    var buttonAccessibilityID: String = ""
    let focusedField: FocusState<SignInFocusField?>.Binding
    let focusValue: SignInFocusField
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(AuthEditsPalette.muted))
                .font(.body)
                .keyboardType(keyboardType)
                .textContentType(keyboardType == .emailAddress ? .emailAddress : .oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .foregroundStyle(AuthEditsPalette.ink)
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier(fieldAccessibilityID)
                .focused(focusedField, equals: focusValue)
                .onSubmit { focusedField.wrappedValue = nil }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 50)
                .background(AuthEditsPalette.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AuthEditsPalette.hairline, lineWidth: 0.5)
                )
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button(languageSettings.localized(
                            english: "Done",
                            traditionalChinese: "完成",
                            simplifiedChinese: "完成",
                            japanese: "完了",
                            korean: "완료"
                        )) {
                            focusedField.wrappedValue = nil
                        }
                        .accessibilityIdentifier("signin.keyboardDone")
                    }
                }

            Button {
                focusedField.wrappedValue = nil
                action()
            } label: {
                Text(buttonTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isDisabled ? AuthEditsPalette.muted : Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.horizontal, 16)
                    .background(
                        isDisabled ? AuthEditsPalette.pill : AuthEditsPalette.ink,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
            }
            .buttonStyle(SignInCutoutPressStyle(reduceMotion: reduceMotion))
            .accessibilityIdentifier(buttonAccessibilityID)
            .id(buttonAccessibilityID)
            .disabled(isDisabled)
        }
    }
}

#if DEBUG
private enum SavvyQALaunchMode: Equatable {
    case onboarding(advanceToPaywallOnComplete: Bool, paywallClient: PaywallClientKind)
    case paywall(trigger: SavvyPaywallTrigger, client: PaywallClientKind)

    enum PaywallClientKind: Equatable {
        case preview(SavvyPaywallPreviewClient)
        case live

        @MainActor
        func makeClient() -> any SavvyPaywallStoreClient {
            switch self {
            case .preview(let preview):
                return preview
            case .live:
                return LiveSavvyPaywallStoreClient()
            }
        }
    }

    static func requestedLanguage(arguments: [String]) -> AppLanguage? {
        guard let raw = arguments.first(where: { $0.hasPrefix("--qa-lang=") }) else {
            return nil
        }
        let code = String(raw.dropFirst("--qa-lang=".count))
        return AppLanguage(rawValue: code)
    }

    static func resolve(arguments: [String]) -> Self? {
        let clientKind = resolvePaywallClient(arguments: arguments)
        if arguments.contains("--qa-onboarding-flow") {
            return .onboarding(advanceToPaywallOnComplete: true, paywallClient: clientKind)
        }
        if arguments.contains("--qa-onboarding") {
            return .onboarding(advanceToPaywallOnComplete: false, paywallClient: clientKind)
        }
        if arguments.contains("--qa-paywall-limit") {
            return .paywall(
                trigger: .savedPlaceLimit(currentCount: SAVEProAccessPolicy.freeSavedPlaceLimit),
                client: clientKind
            )
        }
        if arguments.contains("--qa-paywall-onboarding") {
            return .paywall(trigger: .onboardingOffer, client: clientKind)
        }
        if arguments.contains("--qa-paywall") {
            return .paywall(trigger: .passport, client: clientKind)
        }
        return nil
    }

    private static func resolvePaywallClient(arguments: [String]) -> PaywallClientKind {
        if arguments.contains("--qa-paywall-live") {
            return .live
        }
        if let raw = arguments.first(where: { $0.hasPrefix("--qa-paywall-state=") }) {
            let value = String(raw.dropFirst("--qa-paywall-state=".count))
            switch value {
            case "loading":
                return .preview(.loading)
            case "unavailable":
                return .preview(.unavailable)
            case "purchased":
                return .preview(.purchased)
            case "loaded":
                return .preview(.loaded)
            default:
                break
            }
        }
        return .preview(.loaded)
    }
}

private struct SavvyQALaunchView: View {
    let mode: SavvyQALaunchMode
    @Environment(\.appLanguageSettings) private var languageSettings
    @State private var showsPaywallCover = false
    @State private var showingFullFlowPaywall = false

    var body: some View {
        switch mode {
        case .onboarding(let advanceToPaywallOnComplete, let clientKind):
            if showingFullFlowPaywall {
                SavvyPaywallView(
                    trigger: .onboardingOffer,
                    storeClient: clientKind.makeClient(),
                    onDismiss: { showingFullFlowPaywall = false },
                    onPurchaseSuccess: { showingFullFlowPaywall = false }
                )
            } else {
                OnboardingView(
                    showsProPreviewOption: true,
                    onRequestPaywall: {
                        showsPaywallCover = true
                    },
                    onComplete: {
                        if advanceToPaywallOnComplete {
                            showingFullFlowPaywall = true
                        }
                    }
                )
                .fullScreenCover(isPresented: $showsPaywallCover) {
                    SavvyPaywallView(
                        trigger: .onboardingOffer,
                        storeClient: clientKind.makeClient(),
                        onDismiss: { showsPaywallCover = false },
                        onPurchaseSuccess: { showsPaywallCover = false }
                    )
                    .environment(\.appLanguageSettings, languageSettings)
                }
            }
        case .paywall(let trigger, let clientKind):
            SavvyPaywallView(
                trigger: trigger,
                storeClient: clientKind.makeClient(),
                onDismiss: {},
                onPurchaseSuccess: {}
            )
        }
    }
}
#endif
