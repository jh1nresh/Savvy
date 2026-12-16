import CryptoKit
import Foundation
import Observation
import StoreKit

nonisolated struct SaveEntitlementSession: Equatable, Sendable {
    let generation: Int
    let owner: String?

    @MainActor static var current: Self {
        Self(generation: PrivyAuthService.shared.sessionGeneration, owner: PrivyAuthService.shared.currentUserId)
    }
}

nonisolated enum SaveSubscriptionRegistrationError: Error {
    case ownershipConflict
    case accountBindingRequired

    static func from(status: Int, body: Data) -> Self? {
        guard status == 409,
              let value = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        switch value["code"] as? String {
        case "subscription_owner_conflict": return .ownershipConflict
        case "subscription_account_binding_required": return .accountBindingRequired
        default: return nil
        }
    }
}

nonisolated enum SaveStoreKitProductLoadError: Error, Equatable, Sendable {
    case timedOut
}

nonisolated enum SaveStoreEnvironment: Equatable, Sendable {
    case production
    case sandbox
    case xcode
    case unknown

    /// Reviewer Demo has no Privy JWT for `appAccountToken` binding; local
    /// tokenless StoreKit activation is strictly restricted to Sandbox / Xcode
    /// test environments and must fail closed in Production.
    var allowsReviewerDemoLocalActivation: Bool {
        self == .sandbox || self == .xcode
    }

    init(_ environment: AppStore.Environment) {
        switch environment {
        case .production: self = .production
        case .sandbox: self = .sandbox
        case .xcode: self = .xcode
        default: self = .unknown
        }
    }
}

/// Only constructed from locally verified StoreKit results in production.
nonisolated struct SaveStoreTransaction: Sendable {
    let productID: String
    let signedRepresentation: String
    let expirationDate: Date?
    let revocationDate: Date?
    let transactionID: UInt64?
    let originalTransactionID: UInt64?
    let environment: SaveStoreEnvironment
    let finish: @Sendable () async -> Void

    init(
        productID: String,
        signedRepresentation: String,
        expirationDate: Date?,
        revocationDate: Date?,
        transactionID: UInt64? = nil,
        originalTransactionID: UInt64? = nil,
        environment: SaveStoreEnvironment = .production,
        finish: @escaping @Sendable () async -> Void
    ) {
        self.productID = productID
        self.signedRepresentation = signedRepresentation
        self.expirationDate = expirationDate
        self.revocationDate = revocationDate
        self.transactionID = transactionID
        self.originalTransactionID = originalTransactionID
        self.environment = environment
        self.finish = finish
    }

    init?(_ verification: VerificationResult<Transaction>) {
        guard case .verified(let transaction) = verification else { return nil }
        productID = transaction.productID
        signedRepresentation = verification.jwsRepresentation
        expirationDate = transaction.expirationDate
        revocationDate = transaction.revocationDate
        transactionID = transaction.id
        originalTransactionID = transaction.originalID
        environment = SaveStoreEnvironment(transaction.environment)
        finish = { await transaction.finish() }
    }
}

/// StoreKit 2 wrapper for Savvy Pro.
///
/// Deliberate boundary: this type may *observe* Apple transactions and report
/// them. Only the server response grants Pro. A successful Apple payment is
/// not reported as activated until its signed transaction is persisted by the
/// backend for the same Savvy session.
@MainActor
@Observable
final class SaveStoreKitService {
    static let shared = SaveStoreKitService()

    private(set) var products: [Product] = []
    private(set) var purchasedProductIDs: Set<String> = []
    private(set) var isLoadingProducts = false
    private(set) var lastError: String?

    /// Tier confirmed by the backend for the most recent registered
    /// transaction. `nil` means no server confirmation is available yet, which
    /// must be read as "not proven Pro" rather than "free forever".
    private var registeredTier: SaveProTier?
    private var registeredTierValidUntil: Date?
    var serverVerifiedTier: SaveProTier? {
        guard stateSession == currentSession() else { return nil }
        if registeredTier == .pro {
            guard let registeredTierValidUntil, registeredTierValidUntil > now() else { return nil }
        }
        return registeredTier
    }

    private let currentSession: () -> SaveEntitlementSession
    private let readEntitlements: () async -> [SaveStoreTransaction]
    private let synchronizePurchases: () async throws -> Void
    private let purchasingAvailable: () -> Bool
    private let now: () -> Date
    private let loadAccountToken: () async throws -> UUID
    private let isReviewerDemo: () -> Bool
    private let loadAppEnvironment: () async -> SaveStoreEnvironment
    private let userDefaults: UserDefaults
    private let onPurchaseCompletedAnalytics: ((String, Bool, String?) -> Void)?
    private let onPendingPurchaseApproved: (@MainActor (String, String, Date?) async -> Void)?
    private let fetchStoreProducts: @MainActor () async throws -> [Product]
    private let productFetchTimeoutNanoseconds: UInt64
    private var stateSession: SaveEntitlementSession?
    private var updatesTask: Task<Void, Never>?

    nonisolated static let defaultProductFetchTimeoutNanoseconds: UInt64 = 8_000_000_000

    private static let pendingProductsDefaultsPrefix = "savvy.storekit.pending_purchase_products.v1."
    private static let trackedTransactionIDsDefaultsKey = "savvy.storekit.tracked_purchase_tx_ids.v1"
    static let reviewerDemoOwnerID = "review-demo"

    private static func defaultIsReviewerDemo() -> Bool {
        #if SAVE_ENTITLEMENT_HOST_CHECK
        return false
        #else
        return PrivyAuthService.shared.isReviewerDemo
        #endif
    }

    private static func defaultLoadAppEnvironment() async -> SaveStoreEnvironment {
        #if SAVE_ENTITLEMENT_HOST_CHECK
        return .production
        #else
        guard let verification = try? await AppTransaction.shared,
              case .verified(let appTransaction) = verification else {
            return .unknown
        }
        return SaveStoreEnvironment(appTransaction.environment)
        #endif
    }

    /// Injected so tests can observe registration without a network call.
    private let registerTransaction: (String) async throws -> SaveEntitlementResponse

    /// Locally observed entitlement. This is a UI hint only; the server
    /// response in `SaveEntitlementStore` is what actually grants access. The
    /// property is intentionally not named `isPro` so no caller mistakes a
    /// client signal for granted access.
    var locallyObservedTier: SaveProTier {
        stateSession == currentSession() && !purchasedProductIDs.isEmpty ? .pro : .free
    }

    init(
        registerTransaction: @escaping (String) async throws -> SaveEntitlementResponse = { jws in
            try await SupabaseService.shared.registerAppleTransaction(signedTransaction: jws)
        },
        currentSession: @escaping () -> SaveEntitlementSession = { .current },
        readEntitlements: @escaping () async -> [SaveStoreTransaction] = {
            var transactions: [SaveStoreTransaction] = []
            for await result in Transaction.currentEntitlements {
                if let transaction = SaveStoreTransaction(result) { transactions.append(transaction) }
            }
            return transactions
        },
        synchronizePurchases: @escaping () async throws -> Void = { try await AppStore.sync() },
        purchasingAvailable: @escaping () -> Bool = { SAVEProAccessPolicy.purchasingIsAvailable },
        observeUpdates: Bool = true,
        now: @escaping () -> Date = Date.init,
        loadAccountToken: @escaping () async throws -> UUID = {
            try await SupabaseService.shared.fetchPurchaseAccountToken()
        },
        isReviewerDemo: @escaping () -> Bool = { SaveStoreKitService.defaultIsReviewerDemo() },
        loadAppEnvironment: @escaping () async -> SaveStoreEnvironment = { await SaveStoreKitService.defaultLoadAppEnvironment() },
        userDefaults: UserDefaults = .standard,
        onPurchaseCompletedAnalytics: ((String, Bool, String?) -> Void)? = nil,
        onPendingPurchaseApproved: (@MainActor (String, String, Date?) async -> Void)? = nil,
        fetchStoreProducts: @escaping @MainActor () async throws -> [Product] = {
            try await Product.products(for: SAVEProAccessPolicy.ProductID.all)
        },
        productFetchTimeoutNanoseconds: UInt64 = SaveStoreKitService.defaultProductFetchTimeoutNanoseconds
    ) {
        self.registerTransaction = registerTransaction
        self.currentSession = currentSession
        self.readEntitlements = readEntitlements
        self.synchronizePurchases = synchronizePurchases
        self.purchasingAvailable = purchasingAvailable
        self.loadAccountToken = loadAccountToken
        self.isReviewerDemo = isReviewerDemo
        self.loadAppEnvironment = loadAppEnvironment
        self.now = now
        self.userDefaults = userDefaults
        self.onPurchaseCompletedAnalytics = onPurchaseCompletedAnalytics
        self.onPendingPurchaseApproved = onPendingPurchaseApproved
        self.fetchStoreProducts = fetchStoreProducts
        self.productFetchTimeoutNanoseconds = productFetchTimeoutNanoseconds
        // Transaction updates must be observed for the whole app lifetime,
        // including renewals and purchases made on another device. This is a
        // singleton that outlives every screen, so the task is never cancelled;
        // a `deinit` cancel would also be MainActor-isolated and cannot run
        // from a nonisolated deinit.
        guard observeUpdates else { return }
        updatesTask = Task(priority: .background) { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(verificationResult: update)
            }
        }
    }

    // MARK: - Products

    /// Fetches StoreKit products with a single 350ms retry when the first call returns empty
    /// (prevents the iOS StoreKit 2 cold-start empty-array race without hiding real failures)
    /// and bounds each attempt with a timeout so offline/stalled StoreKit never hangs forever.
    static func fetchProductsWithSingleRetry<T: Sendable>(
        delayNanoseconds: UInt64 = 350_000_000,
        attemptTimeoutNanoseconds: UInt64 = SaveStoreKitService.defaultProductFetchTimeoutNanoseconds,
        fetch: @escaping @MainActor () async throws -> [T]
    ) async throws -> [T] {
        func runAttempt() async throws -> [T] {
            do {
                return try await SavvyAsyncTimeout.run(nanoseconds: attemptTimeoutNanoseconds, operation: fetch)
            } catch SavvyAsyncTimeoutError.timedOut {
                throw SaveStoreKitProductLoadError.timedOut
            }
        }
        let first = try await runAttempt()
        if !first.isEmpty {
            return first
        }
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return try await runAttempt()
    }

    func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        do {
            let loaded = try await Self.fetchProductsWithSingleRetry(
                attemptTimeoutNanoseconds: productFetchTimeoutNanoseconds,
                fetch: fetchStoreProducts
            )
            // Keep the annual offer first; it is the primary hypothesis.
            products = loaded.sorted { lhs, rhs in
                lhs.id == SAVEProAccessPolicy.ProductID.annual && rhs.id != SAVEProAccessPolicy.ProductID.annual
            }
            lastError = nil
        } catch SaveStoreKitProductLoadError.timedOut {
            products = []
            lastError = "Loading subscription options timed out."
        } catch {
            products = []
            lastError = "Could not load subscription options."
        }
    }

    // MARK: - Purchase

    enum PurchaseOutcome: Equatable {
        case success
        case userCancelled
        case pending
        case failed(String)
        case unavailable
    }

    func purchase(_ product: Product) async -> PurchaseOutcome {
        guard purchasingAvailable() else {
            Self.recordFunnelPurchaseFailed(productID: product.id, reason: "purchasing_unavailable", accountID: currentSession().owner)
            return .unavailable
        }
        let session = prepareSession()
        guard session.owner != nil else {
            Self.recordFunnelPurchaseFailed(productID: product.id, reason: "not_signed_in", accountID: nil)
            return .failed("Sign in to Savvy before purchasing.")
        }
        guard SAVEProAccessPolicy.ProductID.all.contains(product.id) else {
            Self.recordFunnelPurchaseFailed(productID: product.id, reason: "unsupported_product", accountID: session.owner)
            return .unavailable
        }
        do {
            let result: Product.PurchaseResult
            if isReviewerDemo() && session.owner == Self.reviewerDemoOwnerID {
                // App Review demo has no Privy JWT for backend token binding.
                // Strictly allow tokenless StoreKit 2 purchase only in verified
                // Sandbox / Xcode environments; fail closed in Production so a
                // real Apple ID is never charged without account binding.
                guard await canUseReviewerDemoLocalStoreKit(for: session) else {
                    guard isCurrent(session) else {
                        Self.recordFunnelPurchaseFailed(productID: product.id, reason: "session_changed", accountID: session.owner)
                        return sessionChangedOutcome
                    }
                    Self.recordFunnelPurchaseFailed(productID: product.id, reason: "reviewer_demo_production_blocked", accountID: session.owner)
                    return .failed("Sign in with a personal Savvy account to purchase Savvy Pro.")
                }
                result = try await product.purchase()
            } else {
                let token = try await purchaseAccountToken(for: session)
                result = try await product.purchase(options: [.appAccountToken(token)])
            }
            guard isCurrent(session) else {
                Self.recordFunnelPurchaseFailed(productID: product.id, reason: "session_changed", accountID: session.owner)
                return sessionChangedOutcome
            }
            switch result {
            case .success(let verification):
                guard let transaction = SaveStoreTransaction(verification) else {
                    Self.recordFunnelPurchaseFailed(productID: product.id, reason: "unverified_transaction", accountID: session.owner)
                    return .failed("Apple could not verify this purchase. Please try Restore Purchases.")
                }
                return await activatePurchasedTransaction(transaction, for: session)
            case .userCancelled:
                return .userCancelled
            case .pending:
                if let owner = session.owner {
                    markPurchasePending(productID: product.id, owner: owner)
                }
                return .pending
            @unknown default:
                Self.recordFunnelPurchaseFailed(productID: product.id, reason: "unknown_result", accountID: session.owner)
                return .failed("Unrecognized purchase result.")
            }
        } catch {
            guard isCurrent(session) else {
                Self.recordFunnelPurchaseFailed(productID: product.id, reason: "session_changed", accountID: session.owner)
                return sessionChangedOutcome
            }
            Self.recordFunnelPurchaseFailed(productID: product.id, reason: "storekit_error", accountID: session.owner)
            return .failed("Purchase could not be completed.")
        }
    }

    /// Returns true ONLY when the active session is Reviewer Demo AND the
    /// verified StoreKit AppTransaction environment is Sandbox or Xcode.
    func canUseReviewerDemoLocalStoreKit(for session: SaveEntitlementSession) async -> Bool {
        _ = prepareSession()
        guard isReviewerDemo(), session.owner == Self.reviewerDemoOwnerID, isCurrent(session) else {
            return false
        }
        let environment = await loadAppEnvironment()
        guard isCurrent(session) else { return false }
        return environment.allowsReviewerDemoLocalActivation
    }

    /// Fetch the account token before opening Apple's purchase sheet. A token
    /// obtained for a superseded login must never be used by a new account.
    func purchaseAccountToken(for session: SaveEntitlementSession) async throws -> UUID {
        _ = prepareSession()
        guard session.owner != nil, isCurrent(session) else { throw CancellationError() }
        let token = try await loadAccountToken()
        guard isCurrent(session) else { throw CancellationError() }
        return token
    }

    /// Restore is successful only after a verified active transaction has
    /// reconciled with the backend. Local Apple ownership alone is insufficient.
    func restorePurchases() async -> PurchaseOutcome {
        guard purchasingAvailable() else {
            Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: currentSession().owner)
            return .unavailable
        }
        let session = prepareSession()
        guard session.owner != nil else {
            Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: nil)
            return .failed("Sign in to Savvy before restoring purchases.")
        }
        do {
            try await synchronizePurchases()
            guard isCurrent(session) else {
                Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: session.owner)
                return sessionChangedOutcome
            }
            return await reconcileEntitlements(for: session, isUserRestore: true)
        } catch {
            guard isCurrent(session) else {
                Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: session.owner)
                return sessionChangedOutcome
            }
            Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: session.owner)
            return .failed("Restore could not be completed. Please try again.")
        }
    }

    // MARK: - Entitlement reconciliation

    func refreshEntitlements() async {
        let session = prepareSession()
        guard session.owner != nil else { return }
        _ = await reconcileEntitlements(for: session, isUserRestore: false)
    }

    func resetForSessionChange() {
        stateSession = nil
        registeredTier = nil
        registeredTierValidUntil = nil
        purchasedProductIDs = []
        lastError = nil
    }

    private func prepareSession() -> SaveEntitlementSession {
        let session = currentSession()
        if stateSession != session {
            resetForSessionChange()
            stateSession = session
        }
        return session
    }

    private func isCurrent(_ session: SaveEntitlementSession) -> Bool {
        !Task.isCancelled && currentSession() == session && stateSession == session
    }

    private var sessionChangedOutcome: PurchaseOutcome {
        .failed("Your Savvy account changed. Sign in to the purchasing account and restore purchases.")
    }

    private func reconcileEntitlements(
        for session: SaveEntitlementSession,
        isUserRestore: Bool
    ) async -> PurchaseOutcome {
        let transactions = await readEntitlements()
        guard isCurrent(session) else {
            if isUserRestore {
                Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: session.owner)
            }
            return sessionChangedOutcome
        }
        let active = transactions.filter {
            SAVEProAccessPolicy.ProductID.all.contains($0.productID)
                && $0.revocationDate == nil
                && ($0.expirationDate.map { $0 > now() } ?? false)
        }
        let isReviewerDemoSession = isReviewerDemo() && session.owner == Self.reviewerDemoOwnerID
        purchasedProductIDs = Set(
            active
                .filter { !isReviewerDemoSession || $0.environment.allowsReviewerDemoLocalActivation }
                .map(\.productID)
        )
        guard !active.isEmpty else {
            registeredTier = nil
            if isUserRestore {
                Self.recordFunnelRestoreCompleted(productID: nil, success: false, accountID: session.owner)
            }
            return .failed("No active Savvy Pro subscription was found for this Apple account.")
        }
        var activated = false
        var restoredProductID: String?
        var failure: PurchaseOutcome = .failed("Purchases could not be restored. Please try again.")
        for transaction in active {
            guard isCurrent(session) else {
                if isUserRestore {
                    Self.recordFunnelRestoreCompleted(productID: restoredProductID, success: false, accountID: session.owner)
                }
                return sessionChangedOutcome
            }
            let resolvesPending = transaction.revocationDate == nil
                && session.owner.map { hasPendingPurchase(productID: transaction.productID, owner: $0) } ?? false
            let reportPendingAnalytics = resolvesPending && !hasTrackedPurchaseCompletion(for: transaction)
            let outcome = await activate(
                transaction,
                for: session,
                isRestore: isUserRestore,
                reportAnalytics: isUserRestore || reportPendingAnalytics
            )
            if outcome == .success {
                activated = true
                if restoredProductID == nil {
                    restoredProductID = transaction.productID
                }
                if resolvesPending, let owner = session.owner {
                    await fulfillPendingPurchaseApproved(
                        productID: transaction.productID,
                        owner: owner,
                        expirationDate: transaction.expirationDate
                    )
                }
            } else {
                failure = outcome
            }
        }
        guard isCurrent(session) else {
            if isUserRestore {
                Self.recordFunnelRestoreCompleted(productID: restoredProductID, success: false, accountID: session.owner)
            }
            return sessionChangedOutcome
        }
        let succeeded = isReviewerDemoSession
            ? (activated && !purchasedProductIDs.isEmpty)
            : (activated && serverVerifiedTier == .pro)
        if isUserRestore {
            Self.recordFunnelRestoreCompleted(
                productID: restoredProductID,
                success: succeeded,
                accountID: session.owner
            )
        }
        return succeeded ? .success : failure
    }

    private func handle(verificationResult: VerificationResult<Transaction>) async {
        guard let transaction = SaveStoreTransaction(verificationResult) else { return }
        await handleUpdatedTransaction(transaction)
    }

    /// Processes an asynchronous StoreKit `Transaction.updates` delivery.
    /// Emits `purchase_completed` only when resolving a previously `.pending`
    /// purchase for the active owner (deduplicated per transaction ID so
    /// renewals and repeated updates are never double-counted).
    func handleUpdatedTransaction(_ transaction: SaveStoreTransaction) async {
        let session = prepareSession()
        guard let owner = session.owner else { return }
        let resolvesPending = transaction.revocationDate == nil
            && hasPendingPurchase(productID: transaction.productID, owner: owner)
            && !hasTrackedPurchaseCompletion(for: transaction)
        let outcome = await activate(
            transaction,
            for: session,
            isRestore: false,
            reportAnalytics: resolvesPending
        )
        if outcome == .success && resolvesPending {
            await fulfillPendingPurchaseApproved(
                productID: transaction.productID,
                owner: owner,
                expirationDate: transaction.expirationDate
            )
        }
    }

    private func fulfillPendingPurchaseApproved(
        productID: String,
        owner: String,
        expirationDate: Date?
    ) async {
        clearPendingPurchase(productID: productID, owner: owner)
        if let onPendingPurchaseApproved {
            await onPendingPurchaseApproved(
                productID,
                owner,
                expirationDate
            )
        } else {
            #if !SAVE_ENTITLEMENT_HOST_CHECK
            _ = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
                productID: productID,
                owner: owner,
                expirationDate: expirationDate,
                now: now(),
                userDefaults: userDefaults
            )
            #endif
        }
    }

    func markPurchasePending(productID: String, owner: String) {
        let key = Self.pendingProductsKey(for: owner)
        var pending = Set(userDefaults.stringArray(forKey: key) ?? [])
        pending.insert(productID)
        userDefaults.set(Array(pending), forKey: key)
    }

    func hasPendingPurchase(productID: String, owner: String) -> Bool {
        let key = Self.pendingProductsKey(for: owner)
        let pending = userDefaults.stringArray(forKey: key) ?? []
        return pending.contains(productID)
    }

    private func clearPendingPurchase(productID: String, owner: String) {
        let key = Self.pendingProductsKey(for: owner)
        var pending = Set(userDefaults.stringArray(forKey: key) ?? [])
        pending.remove(productID)
        if pending.isEmpty {
            userDefaults.removeObject(forKey: key)
        } else {
            userDefaults.set(Array(pending), forKey: key)
        }
    }

    private func hasTrackedPurchaseCompletion(for transaction: SaveStoreTransaction) -> Bool {
        guard let txID = Self.dedupKey(for: transaction) else { return false }
        let tracked = userDefaults.stringArray(forKey: Self.trackedTransactionIDsDefaultsKey) ?? []
        return tracked.contains(txID)
    }

    private func markPurchaseCompletionTracked(for transaction: SaveStoreTransaction) {
        guard let txID = Self.dedupKey(for: transaction) else { return }
        var tracked = userDefaults.stringArray(forKey: Self.trackedTransactionIDsDefaultsKey) ?? []
        guard !tracked.contains(txID) else { return }
        tracked.append(txID)
        if tracked.count > 64 {
            tracked.removeFirst(tracked.count - 64)
        }
        userDefaults.set(tracked, forKey: Self.trackedTransactionIDsDefaultsKey)
    }

    private static func dedupKey(for transaction: SaveStoreTransaction) -> String? {
        if let txID = transaction.transactionID {
            return "tx:\(txID)"
        }
        if let origID = transaction.originalTransactionID {
            return "orig:\(origID)"
        }
        return nil
    }

    private static func pendingProductsKey(for owner: String) -> String {
        let digest = SHA256.hash(data: Data("savvy:pending-purchase:\(owner)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return pendingProductsDefaultsPrefix + String(hex.prefix(24))
    }

    /// Internal seam also exercised with synthetic transactions by host checks.
    /// Production callers construct it only after StoreKit verifies the result.
    func activate(_ transaction: SaveStoreTransaction, for session: SaveEntitlementSession) async -> PurchaseOutcome {
        await activate(transaction, for: session, isRestore: false, reportAnalytics: true)
    }

    /// Post-Apple-verification activation seam used by `purchase(_:)`: if Apple verified
    /// the trial/purchase but backend registration fails while leaving the transaction
    /// unfinished, marks the product pending so subsequent Restore Purchases or entitlement
    /// reconciliation can still fulfill the persisted reminder intent relative to the
    /// transaction's expiration date.
    func activatePurchasedTransaction(
        _ transaction: SaveStoreTransaction,
        for session: SaveEntitlementSession
    ) async -> PurchaseOutcome {
        await activate(
            transaction,
            for: session,
            isRestore: false,
            reportAnalytics: true,
            preservePendingOnActivationFailure: true
        )
    }

    private func activate(
        _ transaction: SaveStoreTransaction,
        for session: SaveEntitlementSession,
        isRestore: Bool,
        reportAnalytics: Bool,
        preservePendingOnActivationFailure: Bool = false
    ) async -> PurchaseOutcome {
        _ = prepareSession()
        guard session.owner != nil, isCurrent(session) else {
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "session_changed", accountID: session.owner)
            }
            return sessionChangedOutcome
        }
        guard SAVEProAccessPolicy.ProductID.all.contains(transaction.productID) else {
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "unsupported_product", accountID: session.owner)
            }
            return .unavailable
        }
        if isReviewerDemo() && session.owner == Self.reviewerDemoOwnerID {
            return await activateReviewerDemoTransaction(
                transaction,
                for: session,
                isRestore: isRestore,
                reportAnalytics: reportAnalytics
            )
        }
        do {
            let response = try await registerTransaction(transaction.signedRepresentation)
            guard isCurrent(session) else {
                if preservePendingOnActivationFailure,
                   transaction.revocationDate == nil,
                   let owner = session.owner {
                    markPurchasePending(productID: transaction.productID, owner: owner)
                }
                if reportAnalytics && !isRestore {
                    Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "session_changed", accountID: session.owner)
                }
                return sessionChangedOutcome
            }
            registeredTier = response.resolvedTier
            // This is only a short-lived offline display fallback. A server
            // verdict must not remain Pro indefinitely after expiry/refund.
            let expiry = Self.parseISO8601Date(response.expiresAt)
            registeredTierValidUntil = min(expiry ?? now(), now().addingTimeInterval(300))
            if transaction.revocationDate == nil, let expiry = transaction.expirationDate, expiry > now() {
                purchasedProductIDs.insert(transaction.productID)
            } else {
                purchasedProductIDs.remove(transaction.productID)
            }
            lastError = nil
            // Finish only after the server persisted the transaction for this
            // session. Failed activation remains unfinished and can be retried.
            await transaction.finish()
            guard isCurrent(session) else {
                if reportAnalytics && !isRestore {
                    Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "session_changed", accountID: session.owner)
                }
                return sessionChangedOutcome
            }
            if response.resolvedTier == .pro {
                if let owner = session.owner, !isRestore {
                    clearPendingPurchase(productID: transaction.productID, owner: owner)
                }
                if reportAnalytics && (isRestore || !hasTrackedPurchaseCompletion(for: transaction)) {
                    if !isRestore {
                        markPurchaseCompletionTracked(for: transaction)
                    }
                    recordPurchaseCompletedAnalytics(
                        productID: transaction.productID,
                        isRestore: isRestore,
                        accountID: session.owner
                    )
                }
                return .success
            }
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "inactive_subscription", accountID: session.owner)
            }
            return .failed("This subscription is not active. Please check your Apple subscriptions.")
        } catch {
            guard isCurrent(session) else {
                if preservePendingOnActivationFailure,
                   transaction.revocationDate == nil,
                   let owner = session.owner {
                    markPurchasePending(productID: transaction.productID, owner: owner)
                }
                if reportAnalytics && !isRestore {
                    Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "session_changed", accountID: session.owner)
                }
                return sessionChangedOutcome
            }
            // Preserve any earlier server-confirmed tier for this same session.
            // Never promote the local Apple observation to a granted tier.
            let message: String
            let reason: String
            switch error {
            case SaveSubscriptionRegistrationError.ownershipConflict:
                message = "This subscription belongs to another Savvy account. Sign in to the account used for the purchase, then restore it."
                reason = "ownership_conflict"
            case SaveSubscriptionRegistrationError.accountBindingRequired:
                message = "This purchase is not linked to a Savvy account. Contact support to recover it; do not purchase again."
                reason = "account_binding_required"
            default:
                if preservePendingOnActivationFailure,
                   transaction.revocationDate == nil,
                   let owner = session.owner {
                    markPurchasePending(productID: transaction.productID, owner: owner)
                }
                message = "Your Apple purchase is saved, but Savvy could not activate it. Please try Restore Purchases."
                reason = "activation_failed"
            }
            lastError = message
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: reason, accountID: session.owner)
            }
            return .failed(message)
        }
    }

    /// Reviewer Demo has no Privy JWT, so backend `/v0/entitlements/apple`
    /// registration cannot authenticate. Reflect locally verified StoreKit 2
    /// entitlements strictly in Sandbox / Xcode environments while failing
    /// closed in Production (and keeping real accounts 100% server-authoritative).
    private func activateReviewerDemoTransaction(
        _ transaction: SaveStoreTransaction,
        for session: SaveEntitlementSession,
        isRestore: Bool,
        reportAnalytics: Bool
    ) async -> PurchaseOutcome {
        guard transaction.environment.allowsReviewerDemoLocalActivation else {
            purchasedProductIDs.remove(transaction.productID)
            registeredTier = nil
            registeredTierValidUntil = nil
            let message = "Sign in with a personal Savvy account to activate Savvy Pro."
            lastError = message
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "reviewer_demo_production_blocked", accountID: session.owner)
            }
            return .failed(message)
        }
        let isActive = transaction.revocationDate == nil
            && (transaction.expirationDate.map { $0 > now() } ?? false)
        // Never promote a client-only Sandbox observation into `serverVerifiedTier`;
        // keep `registeredTier` strictly server-authoritative while reflecting
        // Sandbox state via `purchasedProductIDs` / `locallyObservedTier`.
        registeredTier = nil
        registeredTierValidUntil = nil
        if isActive {
            purchasedProductIDs.insert(transaction.productID)
            lastError = nil
        } else {
            purchasedProductIDs.remove(transaction.productID)
        }
        await transaction.finish()
        guard isCurrent(session) else {
            if reportAnalytics && !isRestore {
                Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "session_changed", accountID: session.owner)
            }
            return sessionChangedOutcome
        }
        if isActive {
            if let owner = session.owner, !isRestore {
                clearPendingPurchase(productID: transaction.productID, owner: owner)
            }
            if reportAnalytics && (isRestore || !hasTrackedPurchaseCompletion(for: transaction)) {
                if !isRestore {
                    markPurchaseCompletionTracked(for: transaction)
                }
                recordPurchaseCompletedAnalytics(
                    productID: transaction.productID,
                    isRestore: isRestore,
                    accountID: session.owner
                )
            }
            return .success
        }
        if reportAnalytics && !isRestore {
            Self.recordFunnelPurchaseFailed(productID: transaction.productID, reason: "inactive_subscription", accountID: session.owner)
        }
        return .failed("This subscription is not active. Please check your Apple subscriptions.")
    }

    // MARK: - Funnel Telemetry Helpers

    private func recordPurchaseCompletedAnalytics(productID: String, isRestore: Bool, accountID: String?) {
        if let onPurchaseCompletedAnalytics {
            onPurchaseCompletedAnalytics(productID, isRestore, accountID)
            return
        }
        Self.recordFunnelPurchaseCompleted(productID: productID, isRestore: isRestore, accountID: accountID)
    }

    private static func recordFunnelPurchaseCompleted(productID: String, isRestore: Bool, accountID: String?) {
        #if !SAVE_ENTITLEMENT_HOST_CHECK
        SaveFunnelAnalytics.shared.track(
            .purchaseCompleted(productID: productID, isRestore: isRestore),
            accountID: accountID
        )
        #endif
    }

    private static func recordFunnelPurchaseFailed(productID: String, reason: String, accountID: String?) {
        #if !SAVE_ENTITLEMENT_HOST_CHECK
        SaveFunnelAnalytics.shared.track(
            .purchaseFailed(productID: productID, reason: reason),
            accountID: accountID
        )
        #endif
    }

    private static func recordFunnelRestoreCompleted(productID: String?, success: Bool, accountID: String?) {
        #if !SAVE_ENTITLEMENT_HOST_CHECK
        SaveFunnelAnalytics.shared.track(
            .restoreCompleted(productID: productID, success: success),
            accountID: accountID
        )
        #endif
    }

    /// Parses RFC3339 / ISO8601 timestamps with or without fractional seconds so
    /// backend responses such as `"2027-01-01T00:00:00Z"` preserve the 300s
    /// offline Pro grace window instead of collapsing to `nil`.
    nonisolated static func parseISO8601Date(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}
