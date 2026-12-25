import Foundation

/// Release-time monetization boundaries for the current public build.
///
/// These constants deliberately keep UI claims separate from the StoreKit
/// entitlement implementation. `enforcementEnabled` is the single switch that
/// turns a measured allowance into a refusal; it stays `false` until real usage
/// distribution and App Store Connect products exist (spec Slice 3).
///
/// Launch posture: Day-1 purchasing enabled (`purchasingIsAvailable = true`),
/// cold-launch paywall off (`showsAutomaticLaunchPaywall = false`), free tier
/// capped at 50 confirmed Map Stamps + 10 daily Savvy AI assists.
enum SAVEProAccessPolicy {
    /// No paywall may present automatically at launch, ever.
    nonisolated static let showsAutomaticLaunchPaywall = false

    /// Free: 50 places. Pro (`SaveProTier.pro` from the existing entitlement
    /// check) is unlimited. Existing accounts already over 50 keep every
    /// confirmed Map Stamp; only new saves are gated.
    nonisolated static let freeSavedPlaceLimit = 50

    /// Free: 10 Savvy AI requests/day (shared across AI chat & Screenshot-as-Prompt).
    /// Pro (`SaveProTier.pro`) is unlimited (still protected by per-minute abuse limits).
    nonisolated static let freeDailyAILimit = 10

    /// The first Map Stamp does not require purchase. Free: 50 places.
    nonisolated static let firstMapStampRequiresPurchase = false

    /// Capture, Review, the private map, notebooks, search, deterministic
    /// parsing, and cache hits stay free. Confirmed Map Stamps on the free
    /// tier are capped at `freeSavedPlaceLimit`.
    nonisolated static let coreMemoryLoopIsFree = true

    /// Day-1 purchasing is live with App Store Connect subscriptions
    /// (`savvy.pro.annual`, `savvy.pro.monthly`) and server-authoritative
    /// entitlement verification.
    nonisolated static let purchasingIsAvailable = true

    /// Review / Unplaced parking marker. Share Extension and the host must
    /// serialize the same token so parked cap saves stay out of recovery.
    nonisolated static let unplacedInboxMarker = "Unplaced inbox"

    /// When `false`, an exhausted allowance may inform the UI but must never
    /// refuse an AI assist. Stay off until a real model-quota refusal surface
    /// ships (Ask or equivalent). Slice 1 contract.
    nonisolated static let enforcementEnabled = false

    /// Passive Passport Pro entry. Purchasing must be live, and the user must
    /// already have one confirmed Map Stamp so pricing never precedes place
    /// memory. Kept on the policy (not `SaveEntitlementStore`) so Passport
    /// source stays free of storefront types.
    nonisolated static func shouldOfferProFromPassport(hasConfirmedMapStamp: Bool) -> Bool {
        purchasingIsAvailable && hasConfirmedMapStamp
    }

    /// Product identifiers, reserved ahead of App Store Connect creation.
    enum ProductID {
        nonisolated static let annual = "savvy.pro.annual"
        nonisolated static let monthly = "savvy.pro.monthly"
        nonisolated static let all = [annual, monthly]
    }

    /// Required on any subscription paywall and legal surfaces for App Store review.
    enum Legal {
        nonisolated static let termsURL = "https://savvy.jeezlabs.io/terms"
        nonisolated static let appleStandardEULAURL =
            "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
        nonisolated static let privacyURL = "https://savvy.jeezlabs.io/privacy"
        nonisolated static let supportURL = "https://savvy.jeezlabs.io/support"
        nonisolated static let manageSubscriptionsURL =
            "https://apps.apple.com/account/subscriptions"

        nonisolated static func canonicalWebLanguageCode(for rawCode: String?) -> String? {
            guard let raw = rawCode?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                return nil
            }
            let normalized = raw.replacingOccurrences(of: "_", with: "-").lowercased()
            if normalized == "zh-hant" || normalized.hasPrefix("zh-hant-")
                || normalized == "zh-tw" || normalized == "zh-hk" || normalized == "zh-mo" {
                return "zh-Hant"
            }
            if normalized == "zh-hans" || normalized.hasPrefix("zh-hans-")
                || normalized == "zh-cn" || normalized == "zh-sg" || normalized == "zh" {
                return "zh-Hans"
            }
            if normalized == "en" || normalized.hasPrefix("en-") {
                return "en"
            }
            if normalized == "ja" || normalized.hasPrefix("ja-") || normalized == "jp" {
                return "ja"
            }
            if normalized == "ko" || normalized.hasPrefix("ko-") || normalized == "kr" {
                return "ko"
            }
            return nil
        }

        nonisolated static func localizedURL(_ baseURLString: String, languageCode: String?) -> URL? {
            let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard var components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  let host = components.host,
                  !host.isEmpty else {
                return nil
            }
            if let canonical = canonicalWebLanguageCode(for: languageCode) {
                var queryItems = components.queryItems ?? []
                queryItems.removeAll { $0.name.caseInsensitiveCompare("lang") == .orderedSame }
                queryItems.append(URLQueryItem(name: "lang", value: canonical))
                components.queryItems = queryItems
            }
            return components.url
        }

        nonisolated static func termsURL(languageCode: String?) -> URL? {
            localizedURL(termsURL, languageCode: languageCode)
        }

        nonisolated static func privacyURL(languageCode: String?) -> URL? {
            localizedURL(privacyURL, languageCode: languageCode)
        }

        nonisolated static func supportURL(languageCode: String?) -> URL? {
            localizedURL(supportURL, languageCode: languageCode)
        }
    }
}

/// What the user is allowed to do right now.
///
/// The server is authoritative. `free` is the safe default and is what the app
/// falls back to whenever entitlement cannot be resolved, so a network failure
/// never strands a user mid-task.
nonisolated enum SaveProTier: String, Codable, Equatable, Sendable {
    case free
    case pro

    /// Pro grants unlimited Savvy AI assists (10/day on Free) and unlimited
    /// saved places (15 on Free), matching Day-1 launch monetization and
    /// `backend/src/aiQuota.ts`.
    var allowsUnlimitedAIAssists: Bool { self == .pro }
    var allowsUnlimitedSavedPlaces: Bool { self == .pro }
}

/// Why a new confirmed Map Stamp was allowed or parked in Review (Unplaced).
nonisolated enum SavePlaceLimitDecision: Equatable, Sendable {
    case allowed
    case overFreeLimit
}

/// The 51st free save is not dropped. Callers park it in the Review inbox
/// (the existing Unplaced queue) and present `SaveProPaywallView`.
nonisolated enum SavePlaceLimitError: LocalizedError, Equatable, Sendable {
    case parkedInUnplacedInbox

    var errorDescription: String? {
        "Free: \(SAVEProAccessPolicy.freeSavedPlaceLimit) places"
    }

    /// Server `/places` and `/v0/shared-posts/:id/save` return this after the
    /// transactional count. 403 is otherwise remapped to not-authenticated.
    static func matchesServerResponse(status: Int, body: String) -> Bool {
        (status == 403 || status == 409 || status == 422)
            && (body.contains("over_free_limit") || body.contains("saved_place_limit"))
    }

    static func fromServerResponse(status: Int, body: String) -> SavePlaceLimitError? {
        matchesServerResponse(status: status, body: body) ? .parkedInUnplacedInbox : nil
    }
}

/// Pure saved-place cap shared by the app, Share Extension, and tests.
/// Signed-in accounts see only their own vault rows. Ownerless legacy rows
/// stay hidden while signed in; a nil owner is not evidence that the
/// current account created them.
nonisolated enum SaveVaultOwnerScope {
    static func belongsToActiveAccount(
        _ ownerSubject: String?,
        currentUserId: String?
    ) -> Bool {
        if let currentUserId {
            return ownerSubject == currentUserId
        }
        return ownerSubject == nil
    }
}

nonisolated enum SavePlaceLimitGate {
    static func decide(
        tier: SaveProTier,
        savedPlaceCount: Int,
        limit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    ) -> SavePlaceLimitDecision {
        guard !tier.allowsUnlimitedSavedPlaces else { return .allowed }
        return savedPlaceCount < limit ? .allowed : .overFreeLimit
    }

    /// `nil` means Pro / unlimited. Otherwise the number of new Map Stamps
    /// still allowed on the free tier.
    static func remainingNewSaves(
        tier: SaveProTier,
        savedPlaceCount: Int,
        limit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    ) -> Int? {
        guard !tier.allowsUnlimitedSavedPlaces else { return nil }
        return max(0, limit - savedPlaceCount)
    }
}

/// App Group handoff so the Share Extension can honor the cap without UI
/// and so the next app launch can open the paywall.
enum SavePlaceLimitHandoff {
    nonisolated static let pendingPaywallKey = "save.pendingSavedPlaceLimitPaywall"
    nonisolated static let cachedTierKey = "save.cachedProTier"
    nonisolated static let cachedCountKey = "save.cachedSavedPlaceCount"
    nonisolated static let cachedFreePlaceLimitKey = "save.cachedFreePlaceLimit"
    /// Active Privy subject for extension vault reads. Missing means signed out.
    nonisolated static let cachedOwnerKey = "save.cachedActiveOwnerSubject"

#if DEBUG
    nonisolated(unsafe) static var testDefaults: UserDefaults?
#endif

    nonisolated static func makeDefaults() -> UserDefaults {
#if DEBUG
        if let testDefaults { return testDefaults }
#endif
        // Same App Group as `SAVEProductionConfig.appGroupSuiteName`. Kept as a
        // literal so the host entitlement checker can compile this file alone.
        return UserDefaults(suiteName: "group.com.wanderly.app") ?? .standard
    }

    nonisolated static func syncCache(
        tier: SaveProTier,
        savedPlaceCount: Int,
        defaults: UserDefaults = makeDefaults()
    ) {
        defaults.set(tier.rawValue, forKey: cachedTierKey)
        defaults.set(savedPlaceCount, forKey: cachedCountKey)
    }

    nonisolated static func syncFreePlaceLimit(
        _ limit: Int,
        expectedOwner: String? = nil,
        defaults: UserDefaults = makeDefaults()
    ) {
        if let expectedOwner {
            let normalized = expectedOwner.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, cachedActiveOwner(defaults: defaults) == normalized else {
                return
            }
        }
        let clamped = max(SAVEProAccessPolicy.freeSavedPlaceLimit, limit)
        defaults.set(clamped, forKey: cachedFreePlaceLimitKey)
    }

    nonisolated static func effectiveFreePlaceLimit(
        defaults: UserDefaults = makeDefaults()
    ) -> Int {
        let cached = defaults.integer(forKey: cachedFreePlaceLimitKey)
        return max(SAVEProAccessPolicy.freeSavedPlaceLimit, cached)
    }

    /// Drop a stale remainder so Share fail-opens instead of parking on a
    /// pre-delete snapshot when the post-delete refetch cannot run.
    nonisolated static func clearSavedPlaceCount(
        defaults: UserDefaults = makeDefaults()
    ) {
        defaults.removeObject(forKey: cachedCountKey)
    }

    nonisolated static func syncActiveOwner(
        _ ownerSubject: String?,
        defaults: UserDefaults = makeDefaults()
    ) {
        let owner = ownerSubject
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        if cachedActiveOwner(defaults: defaults) != owner {
            // Quota and pending UI belong to the account that produced them.
            // A new owner starts unresolved until its own entitlement/count sync.
            defaults.removeObject(forKey: cachedTierKey)
            defaults.removeObject(forKey: cachedCountKey)
            defaults.removeObject(forKey: cachedFreePlaceLimitKey)
            defaults.removeObject(forKey: pendingPaywallKey)
        }
        if let owner {
            defaults.set(owner, forKey: cachedOwnerKey)
        } else {
            defaults.removeObject(forKey: cachedOwnerKey)
        }
    }

    nonisolated static func cachedActiveOwner(
        defaults: UserDefaults = makeDefaults()
    ) -> String? {
        defaults.string(forKey: cachedOwnerKey)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Missing cache fails open so a cold extension still writes the item.
    /// The main app re-checks on pending-place import.
    nonisolated static func cachedDecision(
        defaults: UserDefaults = makeDefaults()
    ) -> SavePlaceLimitDecision {
        guard defaults.object(forKey: cachedCountKey) != nil else { return .allowed }
        let tier = SaveProTier(rawValue: defaults.string(forKey: cachedTierKey) ?? "") ?? .free
        return SavePlaceLimitGate.decide(
            tier: tier,
            savedPlaceCount: defaults.integer(forKey: cachedCountKey)
        )
    }

    nonisolated static let paywallRequestedNotification = Notification.Name("save.placeLimitPaywallRequested")

    nonisolated static func markPaywallPending(
        defaults: UserDefaults = makeDefaults(),
        notify: Bool = true
    ) {
        defaults.set(true, forKey: pendingPaywallKey)
        // Nested social sheets present the paywall themselves. Skip the
        // notification so ContentView does not try to present underneath.
        guard notify else { return }
        NotificationCenter.default.post(name: paywallRequestedNotification, object: nil)
    }

    @discardableResult
    nonisolated static func consumePaywallPending(defaults: UserDefaults = makeDefaults()) -> Bool {
        let pending = defaults.bool(forKey: pendingPaywallKey)
        if pending { defaults.set(false, forKey: pendingPaywallKey) }
        return pending
    }
}

/// Where a Share Extension ready-to-save place goes when the free cap is full.
nonisolated enum SaveShareExtensionPlaceDestination: Equatable, Sendable {
    case pendingMapStamp
    case unplacedInbox

    static func resolve(
        cached: SavePlaceLimitDecision
    ) -> SaveShareExtensionPlaceDestination {
        // The extension has no canonical venue list. A full cached count cannot
        // distinguish a duplicate from a new venue; the app deduplicates this
        // durable handoff before enforcing the limit and parking a new place.
        .pendingMapStamp
    }
}

/// Distinct result for a social-post save that hit the free cap.
nonisolated enum SharedPostSaveOutcome: Equatable, Sendable {
    case saved
    case parkedAtFreeLimit
}

/// The reason an AI assist was allowed or would be refused.
///
/// `wouldBeRefused` exists so Slice 1 can prove the decision path is correct
/// while `enforcementEnabled` is still false: the app computes the refusal,
/// records it, and then serves the request anyway.
nonisolated enum SaveAIAssistDecision: Equatable, Sendable {
    case allowed
    case allowedWarningNearLimit(remaining: Int)
    /// Enforcement is off, so this was served despite exhausting the allowance.
    case allowedEnforcementDisabled
    case refusedAllowanceExhausted

    var isRefusal: Bool { self == .refusedAllowanceExhausted }
}

/// Neutral notice when monthly model allowance is gone. Not a paywall.
nonisolated enum SaveAIAssistUserCopy {
    static let exhaustedEnglish = "This month's model allowance is used up. Try again next period."
    static let exhaustedTraditionalChinese = "這個月的模型額度已用完。下個週期再試。"
}

/// Pure decision function shared by the app and its tests.
///
/// Kept free of StoreKit, networking, and SwiftUI so the policy can be tested
/// without a simulator or a purchase.
nonisolated enum SaveAIAssistGate {
    static func decide(
        tier: SaveProTier,
        usedUnits: Int?,
        limitUnits: Int,
        warningThresholdUnits: Int,
        enforcementEnabled: Bool = SAVEProAccessPolicy.enforcementEnabled
    ) -> SaveAIAssistDecision {
        // Pro does not unlock extra model allowance.
        guard !tier.allowsUnlimitedAIAssists else { return .allowed }

        // Metering unavailable or still warming up: fail open.
        guard let usedUnits, limitUnits > 0 else { return .allowed }

        let remaining = max(0, limitUnits - usedUnits)
        if remaining > 0 {
            if usedUnits >= warningThresholdUnits {
                return .allowedWarningNearLimit(remaining: remaining)
            }
            return .allowed
        }

        return enforcementEnabled ? .refusedAllowanceExhausted : .allowedEnforcementDisabled
    }
}

/// One owner snapshot for App Intents, Share, iMessage, and host writes.
/// `nil` means signed-out / ownerless only after auth has left `.unknown`.
nonisolated enum SaveActiveOwnerError: Error, Equatable {
    case unresolved
    case ownerChanged
}

nonisolated struct SaveActiveOwnerSnapshot: Equatable, Sendable {
    let ownerSubject: String?
    let generation: Int?

    init(ownerSubject: String?, generation: Int? = nil) {
        self.ownerSubject = ownerSubject
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        self.generation = generation
    }

    func revalidate(currentOwner: String?, currentGeneration: Int? = nil) throws {
        let current = currentOwner
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        guard current == ownerSubject else { throw SaveActiveOwnerError.ownerChanged }
        if let generation, let currentGeneration, generation != currentGeneration {
            throw SaveActiveOwnerError.ownerChanged
        }
    }
}

nonisolated enum SaveActiveOwnerResolver {
    /// Live owner wins once auth is resolved. While auth is still restoring,
    /// use the durable cached owner and do not bind `sessionGeneration`:
    /// restore of the same owner increments generation because `currentUserId`
    /// is still nil. Fail closed if both owners are missing so a cold launch
    /// cannot read or stamp ownerless rows.
    static func resolve(
        liveOwner: String?,
        cachedOwner: String?,
        generation: Int? = nil,
        authIsUnresolved: Bool
    ) throws -> SaveActiveOwnerSnapshot {
        if authIsUnresolved {
            guard let cached = cachedOwner
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .flatMap({ $0.isEmpty ? nil : $0 }) else {
                throw SaveActiveOwnerError.unresolved
            }
            return SaveActiveOwnerSnapshot(ownerSubject: cached, generation: nil)
        }
        return SaveActiveOwnerSnapshot(ownerSubject: liveOwner, generation: generation)
    }
}

/// Shared error thrown when an async operation exceeds its bounded wall-clock timeout.
nonisolated enum SavvyAsyncTimeoutError: Error, Equatable, Sendable {
    case timedOut
}

/// Shared one-shot continuation race that bounds any async operation with a wall-clock timeout
/// while propagating caller cancellation and guaranteeing the continuation resumes at most once.
nonisolated enum SavvyAsyncTimeout {
    private final class OneShotGate<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var pendingResult: Result<T, Error>?
        private var finished = false
        private var workTask: Task<Void, Never>?
        private var timeoutTask: Task<Void, Never>?

        private let deadline: ContinuousClock.Instant

        init(nanoseconds: UInt64) {
            deadline = .now.advanced(by: .nanoseconds(nanoseconds))
        }

        // A busy executor can schedule the timer after work has completed.
        // Check the same absolute deadline on both completion paths.
        func finishWork(_ result: Result<T, Error>) {
            finish(ContinuousClock.now >= deadline ? .failure(SavvyAsyncTimeoutError.timedOut) : result)
        }

        func cancelBeforeLaunch(continuation: CheckedContinuation<T, Error>) {
            let result: Result<T, Error> = lock.withLock {
                if finished {
                    return pendingResult ?? .failure(CancellationError())
                }
                finished = true
                return .failure(CancellationError())
            }
            continuation.resume(with: result)
        }

        func attach(
            continuation: CheckedContinuation<T, Error>,
            workTask: Task<Void, Never>
        ) {
            let timeoutTask = Task.detached(priority: .utility) {
                do {
                    try await Task.sleep(until: self.deadline, clock: .continuous)
                } catch {
                    return
                }
                self.finish(.failure(SavvyAsyncTimeoutError.timedOut))
            }
            let immediate: (CheckedContinuation<T, Error>, Result<T, Error>)? = lock.withLock {
                if finished {
                    workTask.cancel()
                    timeoutTask.cancel()
                    return pendingResult.map { (continuation, $0) }
                }
                self.continuation = continuation
                self.workTask = workTask
                self.timeoutTask = timeoutTask
                return nil
            }
            if let (cont, result) = immediate {
                cont.resume(with: result)
            }
        }

        func finish(_ result: Result<T, Error>) {
            let toResume: (CheckedContinuation<T, Error>?, Task<Void, Never>?, Task<Void, Never>?)? = lock.withLock {
                guard !finished else { return nil }
                finished = true
                let cont = continuation
                let work = workTask
                let timeout = timeoutTask
                continuation = nil
                workTask = nil
                timeoutTask = nil
                if cont == nil {
                    pendingResult = result
                }
                return (cont, work, timeout)
            }
            guard let (cont, work, timeout) = toResume else { return }
            work?.cancel()
            timeout?.cancel()
            cont?.resume(with: result)
        }
    }

    /// Runs a `@MainActor` async operation bounded by `nanoseconds`.
    /// Passing `0` bypasses the timer and runs `operation` directly.
    @MainActor
    static func run<T: Sendable>(
        nanoseconds: UInt64,
        operation: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        guard nanoseconds > 0 else {
            return try await operation()
        }
        let gate = OneShotGate<T>(nanoseconds: nanoseconds)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    gate.cancelBeforeLaunch(continuation: continuation)
                    return
                }
                let workTask = Task { @MainActor in
                    do {
                        let value = try await operation()
                        gate.finishWork(.success(value))
                    } catch {
                        gate.finishWork(.failure(error))
                    }
                }
                gate.attach(continuation: continuation, workTask: workTask)
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }

    /// Runs an off-MainActor `@Sendable` async operation bounded by `nanoseconds`.
    /// Passing `0` runs `operation` in a detached task without a timeout timer.
    static func runDetached<T: Sendable>(
        nanoseconds: UInt64,
        priority: TaskPriority = .userInitiated,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        guard nanoseconds > 0 else {
            return try await Task.detached(priority: priority) {
                try await operation()
            }.value
        }
        let gate = OneShotGate<T>(nanoseconds: nanoseconds)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    gate.cancelBeforeLaunch(continuation: continuation)
                    return
                }
                let workTask = Task.detached(priority: priority) {
                    do {
                        let value = try await operation()
                        gate.finishWork(.success(value))
                    } catch {
                        gate.finishWork(.failure(error))
                    }
                }
                gate.attach(continuation: continuation, workTask: workTask)
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }
}
