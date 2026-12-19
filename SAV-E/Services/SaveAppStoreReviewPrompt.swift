import Foundation
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

/// Real user delight moments that may invite an Apple-native App Store rating.
///
/// Cold launch, sign-in, onboarding, and paywalls are intentionally excluded so
/// review prompts only follow concrete place-memory proof.
nonisolated enum SaveAppStoreReviewTrigger: Equatable, Sendable {
    /// Fired after the user explicitly confirms a Map Stamp and reaches the milestone.
    case confirmedMapStamp(totalConfirmedPlaces: Int)
    /// Fired after the user stamps a saved place as visited ("I'm Here" / Visited).
    case visitedStamp
}

/// Pure eligibility verdict for requesting an App Store review.
nonisolated enum SaveAppStoreReviewDecision: Equatable, Sendable {
    case eligible
    case ineligibleReviewerDemo
    case ineligibleAutomatedTest
    case ineligibleInvalidVersion
    case ineligibleBelowMilestone(requiredPlaces: Int)
    case ineligibleAlreadyPromptedForVersion(String)
    case ineligibleCooldownActive(remainingSeconds: TimeInterval)
    case ineligibleCompetingPromptActive
}

/// Pure, deterministic gating rules for App Store review prompts.
///
/// Invariants:
/// - Never prompt in Reviewer Demo or automated UI/unit test runs.
/// - Require a real delight moment: `>= minimumConfirmedPlaces` (default `5`)
///   or a real visited stamp.
/// - Prompt at most once per `CFBundleShortVersionString` **and** respect a
///   minimum cross-version cooldown (`cooldownDays`, default `60` days) so rapid
///   hotfix releases never nag the same user.
/// - Fail closed on blank version strings or backwards clock skew (`now < lastPromptedAt`).
nonisolated enum SaveAppStoreReviewPolicy {
    static let minimumConfirmedPlaces = 5
    static let cooldownDays: TimeInterval = 60
    static let cooldownSeconds: TimeInterval = cooldownDays * 86_400

    static func evaluate(
        trigger: SaveAppStoreReviewTrigger,
        currentVersion: String?,
        lastPromptedVersion: String?,
        lastPromptedAt: Date?,
        now: Date = Date(),
        isReviewerDemo: Bool = false,
        isAutomatedTestRun: Bool = false,
        isCompetingPromptActive: Bool = false,
        minimumConfirmedPlaces: Int = minimumConfirmedPlaces,
        cooldownSeconds: TimeInterval = cooldownSeconds
    ) -> SaveAppStoreReviewDecision {
        if isReviewerDemo {
            return .ineligibleReviewerDemo
        }
        if isAutomatedTestRun {
            return .ineligibleAutomatedTest
        }
        if isCompetingPromptActive {
            return .ineligibleCompetingPromptActive
        }

        let normalizedVersion = (currentVersion ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedVersion.isEmpty else {
            return .ineligibleInvalidVersion
        }

        switch trigger {
        case .confirmedMapStamp(let totalConfirmedPlaces):
            let threshold = max(1, minimumConfirmedPlaces)
            guard totalConfirmedPlaces >= threshold else {
                return .ineligibleBelowMilestone(requiredPlaces: threshold)
            }
        case .visitedStamp:
            break
        }

        if let previousVersion = lastPromptedVersion?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !previousVersion.isEmpty,
           previousVersion == normalizedVersion {
            return .ineligibleAlreadyPromptedForVersion(normalizedVersion)
        }

        if let lastPromptedAt {
            let elapsed = now.timeIntervalSince(lastPromptedAt)
            // Fail closed if system clock moved backwards or cooldown has not elapsed.
            if elapsed < cooldownSeconds {
                let remaining = max(0, cooldownSeconds - max(0, elapsed))
                return .ineligibleCooldownActive(remainingSeconds: remaining)
            }
        }

        return .eligible
    }
}

/// Thin MainActor coordinator that schedules `AppStore.requestReview(in:)` after
/// a short settle delay and records prompt history only when presentation fires.
@MainActor
final class SaveAppStoreReviewPrompt {
    static let shared = SaveAppStoreReviewPrompt()

    private enum DefaultsKey {
        static let lastPromptedVersion = "savvy.reviewPrompt.lastPromptedVersion.v1"
        static let lastPromptedTimestamp = "savvy.reviewPrompt.lastPromptedTimestamp.v1"
    }

    private let defaults: UserDefaults
    private let versionProvider: @MainActor () -> String?
    private let nowProvider: @MainActor () -> Date
    private let automatedTestProvider: @MainActor () -> Bool
    private let competingPromptActiveProvider: @MainActor () -> Bool
    private let presentReview: @MainActor () -> Bool
    private let settleDelayNanoseconds: UInt64
    private var pendingTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        versionProvider: @escaping @MainActor () -> String? = {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        },
        nowProvider: @escaping @MainActor () -> Date = { Date() },
        automatedTestProvider: @escaping @MainActor () -> Bool = {
            let args = ProcessInfo.processInfo.arguments
            let env = ProcessInfo.processInfo.environment
            return args.contains(where: { $0.hasPrefix("--uitest") })
                || env["XCTestConfigurationFilePath"] != nil
        },
        competingPromptActiveProvider: @escaping @MainActor () -> Bool = {
            SaveNearbyWakeupManager.shared.hasPendingOrPresentedProactivePrompt
        },
        settleDelayNanoseconds: UInt64 = 900_000_000,
        presentReview: (@MainActor () -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.versionProvider = versionProvider
        self.nowProvider = nowProvider
        self.automatedTestProvider = automatedTestProvider
        self.competingPromptActiveProvider = competingPromptActiveProvider
        self.settleDelayNanoseconds = settleDelayNanoseconds
        self.presentReview = presentReview ?? Self.presentInActiveWindowScene
    }

    func cancelPendingRequest() {
        pendingTask?.cancel()
        pendingTask = nil
    }

    /// Evaluates eligibility and, if eligible, schedules a single non-blocking
    /// App Store review request after the delight animation settles.
    @discardableResult
    func requestIfEligible(
        for trigger: SaveAppStoreReviewTrigger,
        isReviewerDemo: Bool = false
    ) -> SaveAppStoreReviewDecision {
        let decision = currentDecision(for: trigger, isReviewerDemo: isReviewerDemo)
        guard decision == .eligible else { return decision }
        guard pendingTask == nil else { return decision }

        pendingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingTask = nil }

            if self.settleDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: self.settleDelayNanoseconds)
            }
            guard !Task.isCancelled else { return }

            // Re-check right before presenting in case another trigger won the race.
            let finalDecision = self.currentDecision(for: trigger, isReviewerDemo: isReviewerDemo)
            guard finalDecision == .eligible else { return }

            guard self.presentReview() else { return }
            self.recordPrompt(
                version: (self.versionProvider() ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                at: self.nowProvider()
            )
        }
        return decision
    }

    /// Synchronous evaluation + presentation entry point for deterministic unit tests.
    @discardableResult
    func requestImmediatelyIfEligible(
        for trigger: SaveAppStoreReviewTrigger,
        isReviewerDemo: Bool = false
    ) -> SaveAppStoreReviewDecision {
        let decision = currentDecision(for: trigger, isReviewerDemo: isReviewerDemo)
        guard decision == .eligible else { return decision }
        if presentReview() {
            let version = (versionProvider() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            recordPrompt(version: version, at: nowProvider())
        }
        return decision
    }

    private func currentDecision(
        for trigger: SaveAppStoreReviewTrigger,
        isReviewerDemo: Bool
    ) -> SaveAppStoreReviewDecision {
        let lastVersion = defaults.string(forKey: DefaultsKey.lastPromptedVersion)
        let lastDate: Date? = {
            guard defaults.object(forKey: DefaultsKey.lastPromptedTimestamp) != nil else {
                return nil
            }
            return Date(timeIntervalSince1970: defaults.double(forKey: DefaultsKey.lastPromptedTimestamp))
        }()

        return SaveAppStoreReviewPolicy.evaluate(
            trigger: trigger,
            currentVersion: versionProvider(),
            lastPromptedVersion: lastVersion,
            lastPromptedAt: lastDate,
            now: nowProvider(),
            isReviewerDemo: isReviewerDemo,
            isAutomatedTestRun: automatedTestProvider(),
            isCompetingPromptActive: competingPromptActiveProvider()
        )
    }

    private func recordPrompt(version: String, at date: Date) {
        guard !version.isEmpty else { return }
        defaults.set(version, forKey: DefaultsKey.lastPromptedVersion)
        defaults.set(date.timeIntervalSince1970, forKey: DefaultsKey.lastPromptedTimestamp)
    }

    @MainActor
    private static func presentInActiveWindowScene() -> Bool {
#if canImport(UIKit)
        let activeScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let activeScene else { return false }
        AppStore.requestReview(in: activeScene)
        return true
#else
        return false
#endif
    }
}
