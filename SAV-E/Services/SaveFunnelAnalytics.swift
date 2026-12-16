import CryptoKit
import Foundation

/// Minimal, zero-dependency, fail-open 5-step funnel telemetry for Savvy iOS.
///
/// Tracks:
/// 1. `app_first_open` (deduplicated once per install)
/// 2. `onboarding_completed`
/// 3. `first_place_saved` (deduplicated once per account/install on first confirmed Map Stamp)
/// 4. `paywall_viewed` / `paywall_dismissed` / `trial_or_purchase_started`
/// 5. `purchase_completed` / `purchase_failed` / `restore_completed`
///
/// Privacy & safety invariants:
/// - Never transmits PII (emails, names, place names, addresses, coordinates, auth tokens).
/// - Account identifiers are one-way SHA-256 hashed locally before leaving the device.
/// - Dispatches asynchronously with a short timeout; offline/server/config failures are silently ignored.
nonisolated enum SaveFunnelEvent: Equatable, Sendable {
    case appFirstOpen
    case onboardingCompleted(sourceApp: String? = nil, backlogTier: String? = nil)
    case firstPlaceSaved(source: String? = nil)

    /// Backwards-compatible shorthand for call sites that omit onboarding metadata.
    static let onboardingCompleted: SaveFunnelEvent = .onboardingCompleted(
        sourceApp: nil,
        backlogTier: nil
    )

    private static let allowedOnboardingSourceApps: Set<String> = [
        "instagram",
        "threads",
        "xiaohongshu",
        "maps",
    ]

    private static let allowedOnboardingBacklogTiers: Set<String> = [
        "under20",
        "twentyToHundred",
        "hundredPlus",
    ]
    case paywallViewed(
        trigger: String,
        savedPlaceCount: Int? = nil,
        freeLimit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit
    )
    case paywallDismissed(trigger: String)
    case trialOrPurchaseStarted(
        productID: String,
        trigger: String,
        hasFreeTrial: Bool
    )
    case purchaseCompleted(
        productID: String,
        isRestore: Bool
    )
    case purchaseFailed(
        productID: String,
        reason: String
    )
    case restoreCompleted(
        productID: String?,
        success: Bool
    )

    var name: String {
        switch self {
        case .appFirstOpen:
            return "app_first_open"
        case .onboardingCompleted:
            return "onboarding_completed"
        case .firstPlaceSaved:
            return "first_place_saved"
        case .paywallViewed:
            return "paywall_viewed"
        case .paywallDismissed:
            return "paywall_dismissed"
        case .trialOrPurchaseStarted:
            return "trial_or_purchase_started"
        case .purchaseCompleted:
            return "purchase_completed"
        case .purchaseFailed:
            return "purchase_failed"
        case .restoreCompleted:
            return "restore_completed"
        }
    }

    var properties: [String: SaveFunnelPropertyValue] {
        switch self {
        case .appFirstOpen:
            return [:]
        case .onboardingCompleted(let sourceApp, let backlogTier):
            var props: [String: SaveFunnelPropertyValue] = [:]
            if let sanitizedSource = Self.sanitizeAllowlisted(
                sourceApp,
                allowed: Self.allowedOnboardingSourceApps
            ) {
                props["source_app"] = .string(sanitizedSource)
            }
            if let sanitizedBacklog = Self.sanitizeAllowlisted(
                backlogTier,
                allowed: Self.allowedOnboardingBacklogTiers
            ) {
                props["backlog_tier"] = .string(sanitizedBacklog)
            }
            return props
        case .firstPlaceSaved(let source):
            if let sanitized = Self.sanitize(source) {
                return ["source": .string(sanitized)]
            }
            return [:]
        case .paywallViewed(let trigger, let savedPlaceCount, let freeLimit):
            var props: [String: SaveFunnelPropertyValue] = [
                "trigger": .string(Self.sanitize(trigger) ?? "unknown"),
                "free_limit": .int(max(0, freeLimit)),
            ]
            if let savedPlaceCount {
                props["saved_place_count"] = .int(max(0, savedPlaceCount))
            }
            return props
        case .paywallDismissed(let trigger):
            return [
                "trigger": .string(Self.sanitize(trigger) ?? "unknown"),
            ]
        case .trialOrPurchaseStarted(let productID, let trigger, let hasFreeTrial):
            return [
                "product_id": .string(Self.sanitize(productID) ?? "unknown"),
                "trigger": .string(Self.sanitize(trigger) ?? "unknown"),
                "has_free_trial": .bool(hasFreeTrial),
            ]
        case .purchaseCompleted(let productID, let isRestore):
            return [
                "product_id": .string(Self.sanitize(productID) ?? "unknown"),
                "is_restore": .bool(isRestore),
            ]
        case .purchaseFailed(let productID, let reason):
            return [
                "product_id": .string(Self.sanitize(productID) ?? "unknown"),
                "reason": .string(Self.sanitize(reason) ?? "unknown"),
            ]
        case .restoreCompleted(let productID, let success):
            var props: [String: SaveFunnelPropertyValue] = [
                "success": .bool(success),
            ]
            if let productID = Self.sanitize(productID) {
                props["product_id"] = .string(productID)
            }
            return props
        }
    }

    private static func sanitize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(128))
    }

    private static func sanitizeAllowlisted(_ raw: String?, allowed: Set<String>) -> String? {
        guard let sanitized = sanitize(raw), allowed.contains(sanitized) else { return nil }
        return sanitized
    }
}

nonisolated enum SaveFunnelPropertyValue: Equatable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)

    var jsonValue: Any {
        switch self {
        case .string(let value): return value
        case .int(let value): return value
        case .bool(let value): return value
        }
    }
}

extension SavvyPaywallTrigger {
    /// Stable low-cardinality analytics key for funnel reporting.
    nonisolated var analyticsKey: String {
        switch self {
        case .onboardingOffer:
            return "onboarding_offer"
        case .passport:
            return "passport"
        case .savedPlaceLimit:
            return "saved_place_limit"
        case .dailyAILimitReached:
            return "daily_ai_limit"
        }
    }

    nonisolated var analyticsSavedPlaceCount: Int? {
        if case .savedPlaceLimit(let currentCount) = self {
            return currentCount
        }
        return nil
    }
}

nonisolated struct SaveFunnelAnalyticsConfiguration: Sendable {
    let postHogAPIKey: String?
    let postHogHost: String
    let backendMirrorURL: URL?
    let appVersion: String
    let buildNumber: String
    let localeIdentifier: String
    let requestTimeout: TimeInterval

    init(
        postHogAPIKey: String?,
        postHogHost: String = SAVEProductionConfig.defaultPostHogHost,
        backendMirrorURL: URL? = nil,
        appVersion: String = "unknown",
        buildNumber: String = "0",
        localeIdentifier: String = "en",
        requestTimeout: TimeInterval = 8
    ) {
        self.postHogAPIKey = SAVEProductionConfig.normalizedConfigValue(postHogAPIKey)
        self.postHogHost = SAVEProductionConfig.removingTrailingSlashes(from: postHogHost)
        self.backendMirrorURL = backendMirrorURL
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.localeIdentifier = localeIdentifier
        self.requestTimeout = requestTimeout
    }

    static func live(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Self {
        let isRunningUnitTests = environment["XCTestConfigurationFilePath"] != nil
        let appVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown"
        let buildNumber = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        let localeID = Locale.preferredLanguages.first ?? Locale.current.identifier
        return Self(
            postHogAPIKey: isRunningUnitTests ? nil : SAVEProductionConfig.resolvedPostHogAPIKey(bundle: bundle, environment: environment),
            postHogHost: SAVEProductionConfig.resolvedPostHogHost(bundle: bundle, environment: environment),
            backendMirrorURL: isRunningUnitTests ? nil : SAVEProductionConfig.funnelAnalyticsMirrorURL(bundle: bundle, environment: environment),
            appVersion: appVersion,
            buildNumber: buildNumber,
            localeIdentifier: localeID
        )
    }

    var postHogCaptureURL: URL? {
        guard postHogAPIKey != nil else { return nil }
        guard let url = URL(string: "\(postHogHost)/capture/"),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }
}

nonisolated final class SaveFunnelAnalytics: @unchecked Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> Void

    static let shared = SaveFunnelAnalytics()

    private static let anonymousIDDefaultsKey = "savvy.funnel.anonymous_id.v1"
    private static let appFirstOpenSentKey = "savvy.funnel.sent.app_first_open.v1"
    private static let firstPlaceSavedPrefix = "savvy.funnel.sent.first_place_saved.v1."
    private static let identifiedAccountPrefix = "savvy.funnel.identified.v1."

    private let lock = NSLock()
    private var activeAccountID: String?
    private let userDefaults: UserDefaults
    private let configurationProvider: @Sendable () -> SaveFunnelAnalyticsConfiguration
    private let transport: Transport
    private let now: @Sendable () -> Date

    init(
        userDefaults: UserDefaults = .standard,
        configuration: SaveFunnelAnalyticsConfiguration? = nil,
        transport: Transport? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.userDefaults = userDefaults
        if let configuration {
            self.configurationProvider = { configuration }
        } else {
            self.configurationProvider = { SaveFunnelAnalyticsConfiguration.live() }
        }
        self.transport = transport ?? { request in
            _ = try await URLSession.shared.data(for: request)
        }
        self.now = now
    }

    /// Updates the active signed-in account ID used when callers omit `accountID`
    /// (for example `SavvyPaywallViewModel`), without dispatching an identify event.
    func setActiveAccountID(_ accountID: String?) {
        lock.lock()
        let trimmed = accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        activeAccountID = (trimmed?.isEmpty == false) ? trimmed : nil
        lock.unlock()
    }

    /// Links the anonymous install ID (`inst_…`) to the hashed authenticated account
    /// ID (`acct_…`) via PostHog `$identify` and backend mirror `session_identified`,
    /// deduplicated once per hashed account on this install.
    @discardableResult
    func identify(accountID: String) -> Bool {
        let requests = prepareIdentifyRequests(for: accountID)
        guard let requests else { return false }
        guard !requests.isEmpty else { return true }

        let send = transport
        Task(priority: .utility) {
            for request in requests {
                do {
                    try await send(request)
                } catch {
                    // Fail-open: never block UI, never crash offline, never log secrets.
                }
            }
        }
        return true
    }

    /// Awaits transport completion for `identify(accountID:)`. Intended for unit tests.
    @discardableResult
    func identifyAndFlush(accountID: String) async -> Bool {
        guard let requests = prepareIdentifyRequests(for: accountID) else {
            return false
        }
        for request in requests {
            do {
                try await transport(request)
            } catch {
                // Fail-open: swallow transport failures silently.
            }
        }
        return true
    }

    // MARK: - Public Tracking API

    /// Fire-and-forget non-blocking funnel event tracking.
    ///
    /// - Returns: `true` if the event passed deduplication and was accepted for dispatch,
    ///   `false` if it was deduplicated (e.g., `app_first_open` or `first_place_saved` already sent).
    @discardableResult
    func track(_ event: SaveFunnelEvent, accountID: String? = nil) -> Bool {
        let requests = prepareRequests(for: event, accountID: accountID)
        guard let requests else { return false }
        guard !requests.isEmpty else { return true }

        let send = transport
        Task(priority: .utility) {
            for request in requests {
                do {
                    try await send(request)
                } catch {
                    // Fail-open: never block UI, never crash offline, never log secrets.
                }
            }
        }
        return true
    }

    /// Awaits transport completion. Intended for deterministic unit tests.
    @discardableResult
    func trackAndFlush(_ event: SaveFunnelEvent, accountID: String? = nil) async -> Bool {
        guard let requests = prepareRequests(for: event, accountID: accountID) else {
            return false
        }
        for request in requests {
            do {
                try await transport(request)
            } catch {
                // Fail-open: swallow transport failures silently.
            }
        }
        return true
    }

    // MARK: - Typed Convenience Helpers for Paywall & App Lifecycle

    @discardableResult
    func trackPaywallViewed(
        trigger: SavvyPaywallTrigger,
        savedPlaceCount: Int? = nil,
        freeLimit: Int = SAVEProAccessPolicy.freeSavedPlaceLimit,
        accountID: String? = nil
    ) -> Bool {
        track(
            .paywallViewed(
                trigger: trigger.analyticsKey,
                savedPlaceCount: savedPlaceCount ?? trigger.analyticsSavedPlaceCount,
                freeLimit: freeLimit
            ),
            accountID: accountID
        )
    }

    @discardableResult
    func trackPaywallDismissed(
        trigger: SavvyPaywallTrigger,
        accountID: String? = nil
    ) -> Bool {
        track(.paywallDismissed(trigger: trigger.analyticsKey), accountID: accountID)
    }

    @discardableResult
    func trackTrialOrPurchaseStarted(
        productID: String,
        trigger: SavvyPaywallTrigger,
        hasFreeTrial: Bool,
        accountID: String? = nil
    ) -> Bool {
        track(
            .trialOrPurchaseStarted(
                productID: productID,
                trigger: trigger.analyticsKey,
                hasFreeTrial: hasFreeTrial
            ),
            accountID: accountID
        )
    }

    // MARK: - Payload Formatting (Exposed Internally for Verification)

    static func postHogCaptureBody(
        apiKey: String,
        event: SaveFunnelEvent,
        distinctID: String,
        timestampISO8601: String,
        baseProperties: [String: Any]
    ) -> Data? {
        var mergedProperties = baseProperties
        mergedProperties["$lib"] = "savvy-ios-funnel"
        for (key, value) in event.properties {
            mergedProperties[key] = value.jsonValue
        }

        let payload: [String: Any] = [
            "api_key": apiKey,
            "event": event.name,
            "distinct_id": distinctID,
            "timestamp": timestampISO8601,
            "properties": mergedProperties,
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func backendMirrorBody(
        event: SaveFunnelEvent,
        distinctID: String,
        timestampISO8601: String,
        baseProperties: [String: Any]
    ) -> Data? {
        var mergedProperties = baseProperties
        for (key, value) in event.properties {
            mergedProperties[key] = value.jsonValue
        }

        let payload: [String: Any] = [
            "event": event.name,
            "distinct_id": distinctID,
            "timestamp": timestampISO8601,
            "properties": mergedProperties,
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func hashedAccountIdentifier(_ rawAccountID: String) -> String? {
        let trimmed = rawAccountID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data("savvy:funnel:\(trimmed)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "acct_\(hex.prefix(24))"
    }

    // MARK: - Private

    private func prepareIdentifyRequests(for rawAccountID: String) -> [URLRequest]? {
        let installID: String
        let hashedAccount: String

        lock.lock()
        defer { lock.unlock() }

        let trimmed = rawAccountID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hashed = Self.hashedAccountIdentifier(trimmed) else { return nil }
        activeAccountID = trimmed
        installID = lockedInstallID()
        hashedAccount = hashed

        let identifiedKey = Self.identifiedAccountPrefix + hashedAccount
        if userDefaults.bool(forKey: identifiedKey) {
            return nil
        }
        userDefaults.set(true, forKey: identifiedKey)

        let config = configurationProvider()
        let timestampISO8601 = Self.iso8601String(from: now())
        let baseProperties: [String: Any] = [
            "app_version": config.appVersion,
            "build_number": config.buildNumber,
            "platform": "ios",
            "locale": config.localeIdentifier,
            "install_id": installID,
        ]

        var requests: [URLRequest] = []
        if let apiKey = config.postHogAPIKey,
           let captureURL = config.postHogCaptureURL {
            var postHogProps = baseProperties
            postHogProps["$lib"] = "savvy-ios-funnel"
            postHogProps["$anon_distinct_id"] = installID
            let payload: [String: Any] = [
                "api_key": apiKey,
                "event": "$identify",
                "distinct_id": hashedAccount,
                "timestamp": timestampISO8601,
                "properties": postHogProps,
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                var request = URLRequest(url: captureURL)
                request.httpMethod = "POST"
                request.timeoutInterval = config.requestTimeout
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
                requests.append(request)
            }
        }

        if let mirrorURL = config.backendMirrorURL {
            let payload: [String: Any] = [
                "event": "session_identified",
                "distinct_id": hashedAccount,
                "timestamp": timestampISO8601,
                "properties": baseProperties,
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                var request = URLRequest(url: mirrorURL)
                request.httpMethod = "POST"
                request.timeoutInterval = config.requestTimeout
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
                requests.append(request)
            }
        }

        return requests
    }

    /// Returns `nil` when deduplicated; returns `[URLRequest]` (possibly empty when no endpoint is configured) otherwise.
    private func prepareRequests(for event: SaveFunnelEvent, accountID: String?) -> [URLRequest]? {
        let distinctID: String
        let accepted: Bool

        lock.lock()
        defer { lock.unlock() }

        let installID = lockedInstallID()
        let effectiveAccountID = accountID ?? activeAccountID
        let hashedAccount = effectiveAccountID.flatMap(Self.hashedAccountIdentifier)
        distinctID = hashedAccount ?? installID

        switch event {
        case .appFirstOpen:
            if userDefaults.bool(forKey: Self.appFirstOpenSentKey) {
                accepted = false
            } else {
                userDefaults.set(true, forKey: Self.appFirstOpenSentKey)
                accepted = true
            }
        case .firstPlaceSaved:
            let scopeKey = Self.firstPlaceSavedPrefix + (hashedAccount ?? installID)
            if userDefaults.bool(forKey: scopeKey) {
                accepted = false
            } else {
                userDefaults.set(true, forKey: scopeKey)
                accepted = true
            }
        case .onboardingCompleted,
             .paywallViewed,
             .paywallDismissed,
             .trialOrPurchaseStarted,
             .purchaseCompleted,
             .purchaseFailed,
             .restoreCompleted:
            accepted = true
        }

        guard accepted else { return nil }

        let config = configurationProvider()
        let timestampISO8601 = Self.iso8601String(from: now())
        let baseProperties: [String: Any] = [
            "app_version": config.appVersion,
            "build_number": config.buildNumber,
            "platform": "ios",
            "locale": config.localeIdentifier,
            "install_id": installID,
        ]

        var requests: [URLRequest] = []

        if let apiKey = config.postHogAPIKey,
           let captureURL = config.postHogCaptureURL,
           let body = Self.postHogCaptureBody(
               apiKey: apiKey,
               event: event,
               distinctID: distinctID,
               timestampISO8601: timestampISO8601,
               baseProperties: baseProperties
           ) {
            var request = URLRequest(url: captureURL)
            request.httpMethod = "POST"
            request.timeoutInterval = config.requestTimeout
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            requests.append(request)
        }

        if let mirrorURL = config.backendMirrorURL,
           let body = Self.backendMirrorBody(
               event: event,
               distinctID: distinctID,
               timestampISO8601: timestampISO8601,
               baseProperties: baseProperties
           ) {
            var request = URLRequest(url: mirrorURL)
            request.httpMethod = "POST"
            request.timeoutInterval = config.requestTimeout
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            requests.append(request)
        }

        return requests
    }

    private func lockedInstallID() -> String {
        if let existing = userDefaults.string(forKey: Self.anonymousIDDefaultsKey),
           !existing.isEmpty {
            return existing
        }
        let created = "inst_\(UUID().uuidString.lowercased())"
        userDefaults.set(created, forKey: Self.anonymousIDDefaultsKey)
        return created
    }

    private static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
