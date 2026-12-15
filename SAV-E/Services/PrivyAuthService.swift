import SwiftUI
import AuthenticationServices
import PrivySDK

// MARK: - Auth State

enum AuthState: Equatable {
    case unknown
    case unauthenticated
    case authenticated(userId: String)
}

// MARK: - Errors

enum AuthError: LocalizedError {
    case signInFailed(String)
    case invalidCode
    case missingPrivyConfig(String)
    /// Thrown by `accessToken()` while in the App Review demo session, which has
    /// no real Privy user. Callers must treat this as "no token available" and
    /// degrade to local/cached behavior — never crash or block.
    case reviewerDemoNoToken

    var errorDescription: String? {
        switch self {
        case .signInFailed(let reason): return "Sign in failed: \(reason)"
        case .invalidCode: return "No pending email — call signInWithEmail first"
        case .missingPrivyConfig(let key): return "Missing Privy config: \(key)"
        case .reviewerDemoNoToken: return "Reviewer demo session has no auth token"
        }
    }
}

// MARK: - Privy Auth Service

@MainActor
final class PrivyAuthService: ObservableObject {
    static let shared = PrivyAuthService()

    /// Privy must return OAuth to a scheme registered on the existing iOS app
    /// client. `savvy://` remains the public deep-link scheme, while the
    /// legacy `wanderly://` callback preserves the established auth identity.
    static let oAuthRedirectURLScheme = SAVEProductionConfig.legacyCustomURLScheme

    private let privy: Privy?
    @Published var authState: AuthState = .unknown
    @Published private(set) var sessionOrigin: AccountSessionOrigin = .restored
    @Published private(set) var sessionGeneration = 0
    private var pendingEmail: String?
    private let appId: String
    private let clientId: String
    private var authStateTask: Task<Void, Never>?
    private var shareSessionTask: Task<Void, Never>?
    private var shareSessionOwner: String?
    private var shareSessionAttempt: UUID?
    private var interactiveAuthAttempts: Set<UUID> = []
    private var isPerformingInitialRestore = true
    private var signingOutOwners = Set<String>()
    private var signOutWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    var beforeSignOutPushTokenUnregister: ((String?) async -> Void)?
#if DEBUG
    var signOutSuspension: (() async -> Void)?
    var signOutSDKUserIDProvider: (() async -> String?)?

    /// Test-only: apply the same restore transition as `restoreSession()`.
    /// From `.unknown`, `currentUserId` is nil so generation advances.
    func applyRestoredAuthenticationForTests(userId: String) {
        sessionOrigin = .restored
        transitionToAuthenticated(userId: userId)
    }
#endif

    // MARK: App Review Demo

    /// True while the App Review demo session is active. See `ReviewDemo`.
    private(set) var isReviewerDemo = false

    /// Anonymous backend guest token for the demo session, used so drawer search
    /// works via the LLM proxy without a real Privy JWT. Nil if the guest-session
    /// request failed (demo still proceeds local-only).
    private(set) var demoGuestToken: String?

    var isAuthenticated: Bool {
        if case .authenticated = authState { return true }
        return false
    }

    var currentUserId: String? {
        if case .authenticated(let userId) = authState { return userId }
        return nil
    }

    /// Resolve the owner before a vault read or new write. Uses the cached
    /// owner while auth is still `.unknown`; waits for restore only when
    /// that cache is empty. Never treats unresolved auth as signed-out.
    func resolvedActiveOwner() async throws -> SaveActiveOwnerSnapshot {
        if authState == .unknown, SavePlaceLimitHandoff.cachedActiveOwner() == nil {
            await restoreSession()
        }
        return try SaveActiveOwnerResolver.resolve(
            liveOwner: currentUserId,
            cachedOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
            generation: authState == .unknown ? nil : sessionGeneration,
            authIsUnresolved: authState == .unknown
        )
    }

    func revalidateActiveOwner(_ snapshot: SaveActiveOwnerSnapshot) throws {
        let currentOwner: String?
        if authState == .unknown {
            currentOwner = SavePlaceLimitHandoff.cachedActiveOwner()
        } else {
            currentOwner = currentUserId
        }
        try snapshot.revalidate(currentOwner: currentOwner, currentGeneration: sessionGeneration)
    }

    private init() {
        let appId = SAVEProductionConfig.resolvedPrivyAppID()
        let clientId = SAVEProductionConfig.resolvedPrivyAppClientID()
        self.appId = appId
        self.clientId = clientId

#if DEBUG && SAVVY_MAIN_APP && targetEnvironment(simulator)
        // A malformed isolated UI request must fail before SDK/session restore,
        // not merely show an unavailable screen after restoring an account.
        let isolatedReviewIntent = LivePlanningReviewFixture.hasLaunchIntent(arguments: ProcessInfo.processInfo.arguments)
#else
        let isolatedReviewIntent = false
#endif
        if ReviewDemo.isOfflineUITestMode || isolatedReviewIntent {
            self.privy = nil
            self.authState = .unauthenticated
            return
        }

        guard !appId.isEmpty, !clientId.isEmpty else {
            self.privy = nil
            self.authState = .unauthenticated
            return
        }

        let config = PrivyConfig(appId: appId, appClientId: clientId)
        self.privy = PrivySdk.initialize(config: config)

        observeAuthState()
        Task { await restoreSession() }
    }

    deinit {
        authStateTask?.cancel()
        shareSessionTask?.cancel()
    }

    // MARK: - Session Restore

    func restoreSession() async {
        sessionOrigin = .restored
        defer { isPerformingInitialRestore = false }
        if let privy {
            let state = await privy.getAuthState()
            if case .unauthenticated = state {
                transitionToUnauthenticated()
                return
            }
            applyPrivyState(state)
            return
        }
        transitionToUnauthenticated()
    }

    private func observeAuthState() {
        authStateTask = Task { [weak self] in
            guard let self else { return }
            guard let privy = self.privy else { return }
            for await state in privy.authStateStream {
                self.applyPrivyState(state)
            }
        }
    }

    // MARK: - Apple

    func signInWithApple() async throws {
        let privy = try validatedPrivy()
        let attemptID = beginInteractiveAuthentication()
        defer { endInteractiveAuthentication(attemptID) }
        let user = try await privy.oAuth.login(
            with: .apple,
            appUrlScheme: Self.oAuthRedirectURLScheme
        )
        transitionToAuthenticated(userId: user.id)
    }

    // MARK: - Google

    func signInWithGoogle() async throws {
        let privy = try validatedPrivy()
        let attemptID = beginInteractiveAuthentication()
        defer { endInteractiveAuthentication(attemptID) }
        let user = try await privy.oAuth.login(
            with: .google,
            appUrlScheme: Self.oAuthRedirectURLScheme
        )
        transitionToAuthenticated(userId: user.id)
    }

    // MARK: - Email OTP

    func signInWithEmail(_ email: String) async throws {
        // App Review demo bypass: never send a real OTP for the demo email — it
        // would fail/spam and the reviewer can't receive it anyway. Just record
        // the pending email so the UI advances to the code field.
        if ReviewDemo.isDemoEmail(email) {
            pendingEmail = email
            return
        }
        let privy = try validatedPrivy()
        pendingEmail = email
        try await privy.email.sendCode(to: email)
    }

    func verifyEmailCode(_ code: String) async throws {
        // App Review demo bypass: the EXACT (demo email, demo code) pair enters
        // the isolated demo session instead of calling Privy. Any other email or
        // code falls through to the normal Privy flow below, unchanged.
        if let email = pendingEmail, ReviewDemo.isDemoCredentialPair(email: email, code: code) {
            pendingEmail = nil
            await enterReviewerDemo()
            return
        }
        let privy = try validatedPrivy()
        guard let email = pendingEmail else { throw AuthError.invalidCode }
        let attemptID = beginInteractiveAuthentication()
        defer { endInteractiveAuthentication(attemptID) }
        let user = try await privy.email.loginWithCode(code, sentTo: email)
        pendingEmail = nil
        transitionToAuthenticated(userId: user.id)
    }

    // MARK: - App Review Demo Session

    /// Enters the isolated App Review demo session: best-effort backend guest
    /// token + locally-seeded places, then flips `authState` to authenticated.
    /// Never throws — if the network call fails we still enter local-only demo so
    /// the reviewer is never blocked at the door.
    func enterReviewerDemo() async {
        invalidateShareAnalysisSession()
        let guestToken: String?
        if ReviewDemo.isOfflineUITestMode {
            guestToken = nil
        } else {
            guestToken = await fetchGuestToken()
        }
        isReviewerDemo = true
        demoGuestToken = guestToken
        ReviewDemoGuestTokenHolder.shared.set(demoGuestToken)
        seedReviewerDemoVaultIfNeeded()
        sessionOrigin = .interactive
        transitionToAuthenticated(userId: ReviewDemo.userId)
    }

    /// POST {API}/v0/guest-sessions -> { guest_token }. Returns nil on any error.
    private func fetchGuestToken() async -> String? {
        guard let apiBaseURL = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]),
              let url = URL(string: "\(apiBaseURL)/v0/guest-sessions") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["guest_token"] as? String,
                  !token.isEmpty else {
                return nil
            }
            return token
        } catch {
            return nil
        }
    }

    /// Seeds the isolated review-demo vault once. Ownerless fixtures from an
    /// earlier build are claimed by `ReviewDemo.userId` so App Review still
    /// sees Map Stamps and the Harbor Oven clue. A DEBUG-only UI-test flag may
    /// repair missing simulator seeds without changing or clearing existing data.
    /// Best-effort: a seed failure must not block demo entry.
    private func seedReviewerDemoVaultIfNeeded() {
        let defaults = ReviewDemoStorage.defaults
#if DEBUG
        let shouldRepairForUITests = ProcessInfo.processInfo.arguments.contains("--uitest-repair-review-demo-seed")
#else
        let shouldRepairForUITests = false
#endif
        ReviewDemoSeed.seedIsolatedVaultIfNeeded(
            vault: ReviewDemoStorage.localVaultService,
            defaults: defaults,
            repairForUITests: shouldRepairForUITests,
            isolatedOfflineUITest: ReviewDemo.isOfflineUITestMode
        )
    }

    // MARK: - Sign Out

    func signOut() async {
        ClipAppleAccountStore.clear()
        let owner = currentUserId
        let generation = sessionGeneration
        if let owner, signingOutOwners.contains(owner) {
            await withCheckedContinuation { signOutWaiters[owner, default: []].append($0) }
            return
        }
        if let owner { signingOutOwners.insert(owner) }
        defer {
            if let owner {
                signingOutOwners.remove(owner)
                let waiters = signOutWaiters.removeValue(forKey: owner) ?? []
                for waiter in waiters { waiter.resume() }
            }
        }
        // Keep A's Share Analysis credential until logout is confirmed.
        // An SDK-owner mismatch aborts with A still signed in.
#if DEBUG
        if signOutSDKUserIDProvider != nil || signOutSuspension != nil {
            let sdkUserID: String?
            if let signOutSDKUserIDProvider { sdkUserID = await signOutSDKUserIDProvider() }
            else { sdkUserID = owner }
            guard canLogOutSDKUser(sdkUserID, startedBy: owner, generation: generation) else { return }
            // Writers are on this MainActor. Clear only after logout is
            // confirmed, and before SDK suspension, so Share cannot append as
            // A during a real logout or see a signed-out snapshot if this aborts.
            invalidateShareAnalysisSession()
            invalidateShareOwnerCacheIfCurrent(owner)
            await performPreLogoutCleanup(owner: owner)
            guard currentUserId == owner, sessionGeneration == generation else { return }
            if let signOutSuspension { await signOutSuspension() }
            guard currentUserId == owner, sessionGeneration == generation else { return }
            sessionOrigin = .restored
            transitionToUnauthenticated()
            return
        }
#endif
        guard currentUserId == owner, sessionGeneration == generation else { return }
        if isReviewerDemo {
            clearReviewerDemoState()
            sessionOrigin = .restored
            transitionToUnauthenticated()
            return
        }
        guard let privy else {
            sessionOrigin = .restored
            transitionToUnauthenticated()
            return
        }
        let user = await privy.getUser()
        guard canLogOutSDKUser(user?.id, startedBy: owner, generation: generation) else { return }
        invalidateShareAnalysisSession()
        invalidateShareOwnerCacheIfCurrent(owner)
        await performPreLogoutCleanup(owner: owner)
        guard currentUserId == owner, sessionGeneration == generation else { return }
        await user?.logout()
        guard currentUserId == owner, sessionGeneration == generation else { return }
        sessionOrigin = .restored
        transitionToUnauthenticated()
    }

    private func canLogOutSDKUser(_ sdkUserID: String?, startedBy owner: String?, generation: Int) -> Bool {
        currentUserId == owner && sessionGeneration == generation &&
            (sdkUserID == nil || sdkUserID == owner)
    }

    private func invalidateShareOwnerCacheIfCurrent(_ owner: String?) {
        if SavePlaceLimitHandoff.cachedActiveOwner() == owner {
            SavePlaceLimitHandoff.syncActiveOwner(nil)
        }
        SharePartnerHandoffCache.clear()
    }

    private func performPreLogoutCleanup(owner: String?) async {
        SharePartnerHandoffCache.clear()
        if let beforeSignOutPushTokenUnregister {
            await beforeSignOutPushTokenUnregister(owner)
        } else {
            await SavePushTokenCoordinator.shared.unregisterCurrentTokenIfNeeded(expectedUserId: owner)
        }
    }

    func accessToken() async throws -> String {
        // The App Review demo session has no Privy user. Throw a clear, already-
        // handled error so callers degrade to local/cached behavior. The demo
        // path that needs the backend (drawer search) uses `demoGuestToken`.
        if isReviewerDemo { throw AuthError.reviewerDemoNoToken }
        let privy = try validatedPrivy()
        guard let user = await privy.getUser() else { throw AuthError.signInFailed("No authenticated user") }
        return try await user.getAccessToken()
    }

    // MARK: - Helpers

    private func applyPrivyState(_ state: PrivySDK.AuthState) {
        // Every SDK stream event belongs to a real Privy session. Demo state is
        // an app-local auth mode and must never survive into one of these states.
        clearReviewerDemoState()
        switch state {
        case .authenticated(let user):
            if hasInteractiveAuthenticationInFlight {
                sessionOrigin = .interactive
            } else if currentUserId != user.id {
                sessionOrigin = .restored
            }
            transitionToAuthenticated(userId: user.id)
        case .unauthenticated:
            if isPerformingInitialRestore { return }
            if !hasInteractiveAuthenticationInFlight {
                sessionOrigin = .restored
            }
            transitionToUnauthenticated()
        case .notReady, .authenticatedUnverified:
            authState = .unknown
        @unknown default:
            authState = .unknown
        }
    }

    private var hasInteractiveAuthenticationInFlight: Bool {
        !interactiveAuthAttempts.isEmpty
    }

    private func beginInteractiveAuthentication() -> UUID {
        let attemptID = UUID()
        interactiveAuthAttempts.insert(attemptID)
        sessionOrigin = .interactive
        return attemptID
    }

    private func endInteractiveAuthentication(_ attemptID: UUID) {
        interactiveAuthAttempts.remove(attemptID)
    }

    private func clearReviewerDemoState() {
        isReviewerDemo = false
        demoGuestToken = nil
        ReviewDemoGuestTokenHolder.shared.set(nil)
    }

    private func transitionToAuthenticated(userId: String) {
        // Ignore a stale SDK replay for the account whose logout is suspended.
        // A different account is still allowed to establish its own session.
        guard !signingOutOwners.contains(userId) else { return }
        if currentUserId != userId {
            sessionGeneration &+= 1
            SaveStoreKitService.shared.resetForSessionChange()
            SaveEntitlementStore.shared.resetForSessionChange()
        }
        authState = .authenticated(userId: userId)
        SavePlaceLimitHandoff.syncActiveOwner(userId)
        synchronizeShareAnalysisSession(userId: userId)
        Task { await SaveEntitlementStore.shared.refresh() }
    }

    private func synchronizeShareAnalysisSession(userId: String) {
        guard !isReviewerDemo else { invalidateShareAnalysisSession(); return }
        let base = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"]) ?? SAVEProductionConfig.defaultAPIBaseURL
        if let credential = ShareAnalysisKeychain.read(), credential.ownerSubject == userId,
           credential.apiBaseURL == base, credential.isUsable(at: Date().addingTimeInterval(7 * 86400)) { return }
        if shareSessionOwner == userId { return }
        invalidateShareAnalysisSession()
        shareSessionOwner = userId
        let attempt = UUID()
        shareSessionAttempt = attempt
        let generation = sessionGeneration
        let installationKey = "save.share-analysis.installation-id"
        let installationID = UserDefaults.standard.string(forKey: installationKey) ?? UUID().uuidString
        UserDefaults.standard.set(installationID, forKey: installationKey)
        shareSessionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.shareSessionAttempt == attempt {
                    self.shareSessionTask = nil
                    self.shareSessionOwner = nil
                    self.shareSessionAttempt = nil
                }
            }
            do {
                let bearer = try await self.accessToken()
                guard !Task.isCancelled, self.sessionGeneration == generation, self.currentUserId == userId else { return }
                let credential = try await ShareAnalysisClient().issue(bearer: bearer, ownerSubject: userId,
                    installationID: installationID, apiBaseURL: base)
                guard !Task.isCancelled, self.sessionGeneration == generation, self.currentUserId == userId else {
                    await ShareAnalysisClient().revoke(credential)
                    return
                }
                try ShareAnalysisKeychain.write(credential)
            } catch {
                // Sign-in remains available if the analysis service is offline.
                // The extension gives a retry/sign-in message, never a false result.
            }
        }
    }

    private func invalidateShareAnalysisSession() {
        shareSessionTask?.cancel()
        shareSessionTask = nil
        shareSessionOwner = nil
        shareSessionAttempt = nil
        let previous = ShareAnalysisKeychain.read()
        ShareAnalysisKeychain.clear()
        if let previous { Task { await ShareAnalysisClient().revoke(previous) } }
    }

    private func transitionToUnauthenticated() {
        invalidateShareAnalysisSession()
        if authState != .unauthenticated {
            sessionGeneration &+= 1
            SaveStoreKitService.shared.resetForSessionChange()
            SaveEntitlementStore.shared.resetForSessionChange()
        }
        authState = .unauthenticated
        SavePlaceLimitHandoff.syncActiveOwner(nil)
        SharePartnerHandoffCache.clear()
    }

    private func validateConfig() throws {
        if appId.isEmpty { throw AuthError.missingPrivyConfig("PRIVY_APP_ID") }
        if clientId.isEmpty { throw AuthError.missingPrivyConfig("PRIVY_APP_CLIENT_ID") }
    }

    private func validatedPrivy() throws -> Privy {
        try validateConfig()
        guard let privy else {
            throw AuthError.missingPrivyConfig("PRIVY_APP_ID / PRIVY_APP_CLIENT_ID")
        }
        return privy
    }
}

// MARK: - SignInWithApple Button (Privy-compatible)

struct SignInWithAppleButton: UIViewRepresentable {
    typealias UIViewType = ASAuthorizationAppleIDButton
    @Environment(\.isEnabled) private var isEnabled
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .continue, style: .black)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        button.isEnabled = isEnabled
        return button
    }

    func updateUIView(_ uiView: ASAuthorizationAppleIDButton, context: Context) {
        uiView.isEnabled = isEnabled
    }

    final class Coordinator: NSObject {
        let action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}
