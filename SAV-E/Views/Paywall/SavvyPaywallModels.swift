import CryptoKit
import Foundation
import Observation
import StoreKit
import UserNotifications

/// Why the Savvy Pro paywall was presented.
nonisolated enum SavvyPaywallTrigger: Equatable, Sendable {
    /// Presented from onboarding offer, passive Passport entry, saved-place cap, or daily AI limit.
    case onboardingOffer
    case passport
    case savedPlaceLimit(currentCount: Int)
    case dailyAILimitReached(limit: Int = SAVEProAccessPolicy.freeDailyAILimit)
}

/// Shared onboarding backlog self-qualification contract written by `OnboardingView`
/// under `UserDefaults.standard` key `"savvy.onboarding.backlogTier"`.
nonisolated enum SavvyOnboardingBacklogTier: String, Equatable, Sendable, CaseIterable {
    case under20 = "under20"
    case twentyToHundred = "twentyToHundred"
    case hundredPlus = "hundredPlus"

    static let userDefaultsKey = "savvy.onboarding.backlogTier"

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        guard let raw = defaults.string(forKey: userDefaultsKey) else { return nil }
        return Self(rawValue: raw)
    }
}

// MARK: - Day-5 Local Trial Reminder Scheduling

/// Localized notification payload for the Day-5 free-trial reminder.
nonisolated struct SavvyTrialReminderCopy: Equatable, Sendable {
    let title: String
    let body: String

    static func make(
        trialDays: Int,
        reminderDay: Int,
        language: AppLanguage
    ) -> Self {
        let daysRemaining = max(1, trialDays - reminderDay)
        return Self(
            title: language.localized(
                english: "Your Savvy Pro trial renews in \(daysRemaining) days",
                traditionalChinese: "你的 Savvy Pro 試用將於 \(daysRemaining) 天後續訂",
                simplifiedChinese: "你的 Savvy Pro 试用将于 \(daysRemaining) 天后续订",
                japanese: "Savvy Pro の無料トライアルはあと\(daysRemaining)日で更新されます",
                korean: "Savvy Pro 무료 체험이 \(daysRemaining)일 후 갱신됩니다"
            ),
            body: language.localized(
                english: "Your \(trialDays)-day Savvy Pro free trial renews in \(daysRemaining) days. Manage or cancel anytime in Apple Settings.",
                traditionalChinese: "你的 \(trialDays) 天 Savvy Pro 免費試用將於 \(daysRemaining) 天後續訂，隨時可在 Apple 設定中管理或取消。",
                simplifiedChinese: "你的 \(trialDays) 天 Savvy Pro 免费试用将于 \(daysRemaining) 天后续订，随时可在 Apple 设置中管理或取消。",
                japanese: "\(trialDays)日間の Savvy Pro 無料トライアルはあと\(daysRemaining)日で更新されます。Apple の「設定」からいつでも管理・キャンセルできます。",
                korean: "\(trialDays)일 Savvy Pro 무료 체험이 \(daysRemaining)일 후 갱신됩니다. Apple 설정에서 언제든 관리하거나 취소할 수 있어요."
            )
        )
    }
}

/// Pure notification request factory and constants for the Day-5 trial reminder.
nonisolated enum SavvyTrialReminderScheduler {
    static let reminderIdentifier = "savvy.trial.day5.reminder"
    static let secondsPerDay: TimeInterval = 86_400

    /// Returns the exact seconds offset for the trial reminder (`reminderDay * 86_400`),
    /// or relative to `expirationDate` when resolving a delayed approval (e.g. Ask to Buy).
    /// For a 7-day trial starting now, `reminderDay` is Day 5 -> `5 * 86_400` (`432_000` seconds).
    static func reminderOffsetSeconds(
        for trialDays: Int,
        expirationDate: Date? = nil,
        now: Date = Date()
    ) -> TimeInterval? {
        guard let reminderDay = SavvyPaywallPlan.trialReminderDay(for: trialDays) else {
            return nil
        }
        let defaultOffset = TimeInterval(reminderDay) * secondsPerDay
        if let expirationDate {
            let leadTime = TimeInterval(max(1, trialDays - reminderDay)) * secondsPerDay
            let remainingUntilExpiration = expirationDate.timeIntervalSince(now)
            let maxExpectedTrialWindow = TimeInterval(trialDays + 1) * secondsPerDay
            guard remainingUntilExpiration > 60,
                  remainingUntilExpiration <= maxExpectedTrialWindow else {
                return nil
            }
            let relativeOffset = remainingUntilExpiration - leadTime
            return relativeOffset > 60 ? relativeOffset : nil
        }
        return defaultOffset
    }

    static func makeNotificationRequest(
        trialDays: Int,
        language: AppLanguage,
        expirationDate: Date? = nil,
        now: Date = Date()
    ) -> UNNotificationRequest? {
        guard let reminderDay = SavvyPaywallPlan.trialReminderDay(for: trialDays),
              let offsetSeconds = reminderOffsetSeconds(
                  for: trialDays,
                  expirationDate: expirationDate,
                  now: now
              ),
              offsetSeconds > 0 else {
            return nil
        }

        let copy = SavvyTrialReminderCopy.make(
            trialDays: trialDays,
            reminderDay: reminderDay,
            language: language
        )
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: offsetSeconds,
            repeats: false
        )
        return UNNotificationRequest(
            identifier: reminderIdentifier,
            content: content,
            trigger: trigger
        )
    }
}

/// Persisted Day-5 trial reminder intent for:
/// 1. `.pending` purchases (e.g. Ask to Buy) awaiting approval via `Transaction.updates`
///    or entitlement reconciliation (`awaitingNotificationPermission == false`).
/// 2. Confirmed trial purchases where local notification permission was denied at purchase time,
///    preserving `trialExpirationDate` so returning from iOS Settings retries scheduling relative
///    to the original trial dates (`awaitingNotificationPermission == true`).
nonisolated struct SavvyPendingTrialReminderIntent: Codable, Equatable, Sendable {
    let productID: String
    let trialDays: Int
    let languageRawValue: String
    let owner: String?
    let trialExpirationDate: Date?
    let awaitingNotificationPermission: Bool

    init(
        productID: String,
        trialDays: Int,
        languageRawValue: String,
        owner: String?,
        trialExpirationDate: Date? = nil,
        awaitingNotificationPermission: Bool = false
    ) {
        self.productID = productID
        self.trialDays = trialDays
        self.languageRawValue = languageRawValue
        self.owner = owner
        self.trialExpirationDate = trialExpirationDate
        self.awaitingNotificationPermission = awaitingNotificationPermission
    }

    var language: AppLanguage {
        AppLanguage(rawValue: languageRawValue) ?? .english
    }
}

nonisolated enum SavvyPendingTrialReminderIntentStore {
    static let defaultsKeyPrefix = "savvy.trial.pending_reminder_intent.v2."

    @MainActor private static var foregroundPaywallHostCount = 0
    @MainActor private static var inFlightRetryKeys: Set<String> = []

    @MainActor
    static var hasActiveForegroundPaywallHost: Bool {
        foregroundPaywallHostCount > 0
    }

    @MainActor
    static func registerForegroundPaywallHost() {
        foregroundPaywallHostCount += 1
    }

    @MainActor
    static func unregisterForegroundPaywallHost() {
        foregroundPaywallHostCount = max(0, foregroundPaywallHostCount - 1)
    }

    static func normalizedOwner(_ owner: String?) -> String? {
        guard let trimmed = owner?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Owner-scoped SHA-256 `UserDefaults` key mirroring `SaveStoreKitService.pendingProductsKey(for:)`.
    /// Fails closed (`nil`) for signed-out sessions so one account's pending reminder intent
    /// can never leak to or be clobbered by another account.
    static func defaultsKey(for owner: String?) -> String? {
        guard let normalized = normalizedOwner(owner) else { return nil }
        let digest = SHA256.hash(data: Data("savvy:pending-trial-reminder:\(normalized)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return defaultsKeyPrefix + String(hex.prefix(24))
    }

    static func save(
        _ intent: SavvyPendingTrialReminderIntent,
        userDefaults: UserDefaults = .standard
    ) {
        guard let normalized = normalizedOwner(intent.owner),
              let key = defaultsKey(for: normalized) else {
            return
        }
        let scopedIntent = SavvyPendingTrialReminderIntent(
            productID: intent.productID,
            trialDays: intent.trialDays,
            languageRawValue: intent.languageRawValue,
            owner: normalized,
            trialExpirationDate: intent.trialExpirationDate,
            awaitingNotificationPermission: intent.awaitingNotificationPermission
        )
        if let encoded = try? JSONEncoder().encode(scopedIntent) {
            userDefaults.set(encoded, forKey: key)
        }
    }

    static func load(
        owner: String?,
        userDefaults: UserDefaults = .standard
    ) -> SavvyPendingTrialReminderIntent? {
        guard let normalized = normalizedOwner(owner),
              let key = defaultsKey(for: normalized),
              let data = userDefaults.data(forKey: key),
              let intent = try? JSONDecoder().decode(SavvyPendingTrialReminderIntent.self, from: data),
              normalizedOwner(intent.owner) == normalized else {
            return nil
        }
        return intent
    }

    static func clear(
        owner: String?,
        userDefaults: UserDefaults = .standard
    ) {
        guard let key = defaultsKey(for: owner) else { return }
        userDefaults.removeObject(forKey: key)
    }

    static func consumeIfMatching(
        productID: String,
        owner: String,
        userDefaults: UserDefaults = .standard
    ) -> SavvyPendingTrialReminderIntent? {
        guard let normalized = normalizedOwner(owner),
              let intent = load(owner: normalized, userDefaults: userDefaults),
              !intent.awaitingNotificationPermission,
              intent.productID == productID,
              normalizedOwner(intent.owner) == normalized else {
            return nil
        }
        clear(owner: normalized, userDefaults: userDefaults)
        return intent
    }

    @MainActor
    @discardableResult
    static func fulfillIfMatching(
        productID: String,
        owner: String,
        expirationDate: Date?,
        now: Date = Date(),
        userDefaults: UserDefaults = .standard,
        scheduler: any SavvyTrialReminderScheduling = LiveSavvyTrialReminderScheduler()
    ) async -> Bool {
        guard let intent = consumeIfMatching(
            productID: productID,
            owner: owner,
            userDefaults: userDefaults
        ) else {
            return false
        }
        let effectiveExpiration = expirationDate
            ?? now.addingTimeInterval(TimeInterval(intent.trialDays) * SavvyTrialReminderScheduler.secondsPerDay)
        let scheduled = await scheduler.scheduleReminder(
            trialDays: intent.trialDays,
            language: intent.language,
            expirationDate: effectiveExpiration,
            now: now
        )
        if !scheduled,
           SavvyTrialReminderScheduler.reminderOffsetSeconds(
               for: intent.trialDays,
               expirationDate: effectiveExpiration,
               now: now
           ) != nil {
            // Preserve the approved trial's expiration so enabling notifications later still schedules it.
            save(
                SavvyPendingTrialReminderIntent(
                    productID: intent.productID,
                    trialDays: intent.trialDays,
                    languageRawValue: intent.languageRawValue,
                    owner: owner,
                    trialExpirationDate: effectiveExpiration,
                    awaitingNotificationPermission: true
                ),
                userDefaults: userDefaults
            )
        }
        return scheduled
    }

    /// Retries scheduling a confirmed trial's reminder when returning to the foreground
    /// after enabling notifications in iOS Settings, strictly scoped to `owner` and
    /// guarded against concurrent duplicate scheduling.
    @MainActor
    @discardableResult
    static func retryAwaitingPermissionIfNeeded(
        owner: String?,
        now: Date = Date(),
        userDefaults: UserDefaults = .standard,
        scheduler: any SavvyTrialReminderScheduling = LiveSavvyTrialReminderScheduler()
    ) async -> Bool {
        guard let normalized = normalizedOwner(owner),
              let key = defaultsKey(for: normalized),
              !inFlightRetryKeys.contains(key),
              let intent = load(owner: normalized, userDefaults: userDefaults),
              intent.awaitingNotificationPermission else {
            return false
        }
        inFlightRetryKeys.insert(key)
        defer { inFlightRetryKeys.remove(key) }

        guard SavvyTrialReminderScheduler.reminderOffsetSeconds(
            for: intent.trialDays,
            expirationDate: intent.trialExpirationDate,
            now: now
        ) != nil else {
            clear(owner: normalized, userDefaults: userDefaults)
            return false
        }
        let scheduled = await scheduler.scheduleReminder(
            trialDays: intent.trialDays,
            language: intent.language,
            expirationDate: intent.trialExpirationDate,
            now: now
        )
        if scheduled {
            clear(owner: normalized, userDefaults: userDefaults)
        }
        return scheduled
    }
}

/// Injectable boundary for scheduling or cancelling the Day-5 local trial reminder.
@MainActor
protocol SavvyTrialReminderScheduling {
    @discardableResult
    func scheduleReminder(trialDays: Int, language: AppLanguage) async -> Bool
    @discardableResult
    func scheduleReminder(
        trialDays: Int,
        language: AppLanguage,
        expirationDate: Date?,
        now: Date
    ) async -> Bool
    func cancelReminder() async
}

extension SavvyTrialReminderScheduling {
    @discardableResult
    func scheduleReminder(
        trialDays: Int,
        language: AppLanguage,
        expirationDate: Date?,
        now: Date
    ) async -> Bool {
        await scheduleReminder(trialDays: trialDays, language: language)
    }
}

/// Production `UNUserNotificationCenter` implementation for Day-5 trial reminders.
@MainActor
final class LiveSavvyTrialReminderScheduler: SavvyTrialReminderScheduling {
    private let authorizationStatusProvider: @MainActor () async -> UNAuthorizationStatus
    private let requestAuthorizationHandler: @MainActor (UNAuthorizationOptions) async throws -> Bool
    private let addRequestHandler: @MainActor (UNNotificationRequest) async throws -> Void
    private let removePendingHandler: @MainActor ([String]) -> Void

    init(
        authorizationStatus: (@MainActor () async -> UNAuthorizationStatus)? = nil,
        requestAuthorization: (@MainActor (UNAuthorizationOptions) async throws -> Bool)? = nil,
        addRequest: (@MainActor (UNNotificationRequest) async throws -> Void)? = nil,
        removePending: (@MainActor ([String]) -> Void)? = nil
    ) {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.authorizationStatusProvider = authorizationStatus ?? {
            guard !isUnitTestHost else { return .denied }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return settings.authorizationStatus
        }
        self.requestAuthorizationHandler = requestAuthorization ?? { options in
            guard !isUnitTestHost else { return false }
            return try await UNUserNotificationCenter.current().requestAuthorization(options: options)
        }
        self.addRequestHandler = addRequest ?? { request in
            guard !isUnitTestHost else { return }
            try await UNUserNotificationCenter.current().add(request)
        }
        self.removePendingHandler = removePending ?? { identifiers in
            guard !isUnitTestHost else { return }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        }
    }

    @discardableResult
    func scheduleReminder(trialDays: Int, language: AppLanguage) async -> Bool {
        await scheduleReminder(
            trialDays: trialDays,
            language: language,
            expirationDate: nil,
            now: Date()
        )
    }

    @discardableResult
    func scheduleReminder(
        trialDays: Int,
        language: AppLanguage,
        expirationDate: Date?,
        now: Date
    ) async -> Bool {
        guard let request = SavvyTrialReminderScheduler.makeNotificationRequest(
            trialDays: trialDays,
            language: language,
            expirationDate: expirationDate,
            now: now
        ) else {
            await cancelReminder()
            return false
        }

        let status = await authorizationStatusProvider()
        switch status {
        case .notDetermined:
            let granted = (try? await requestAuthorizationHandler([.alert, .sound])) ?? false
            guard granted else {
                await cancelReminder()
                return false
            }
        case .authorized, .provisional, .ephemeral:
            break
        case .denied:
            await cancelReminder()
            return false
        @unknown default:
            await cancelReminder()
            return false
        }

        removePendingHandler([SavvyTrialReminderScheduler.reminderIdentifier])
        do {
            try await addRequestHandler(request)
            return true
        } catch {
            return false
        }
    }

    func cancelReminder() async {
        removePendingHandler([SavvyTrialReminderScheduler.reminderIdentifier])
    }
}

/// Display-ready subscription option derived dynamically from StoreKit 2 `Product`.
///
/// Prices, monthly equivalents, savings percentages, and introductory trial lengths
/// are computed from StoreKit `Decimal` values and format styles — never hardcoded
/// in production UI.
nonisolated struct SavvyPaywallPlan: Identifiable, Equatable, Sendable {
    enum RenewalUnit: Equatable, Sendable {
        case day
        case week
        case month
        case year
    }

    let id: String
    let isAnnual: Bool
    let displayPrice: String
    let zeroDisplayPrice: String?
    let monthlyEquivalentPrice: String?
    let savingsPercent: Int?
    let freeTrialDays: Int?
    let renewalPeriodCount: Int
    let renewalPeriodUnit: RenewalUnit
    let isBestValue: Bool

    init(
        id: String,
        isAnnual: Bool,
        displayPrice: String,
        zeroDisplayPrice: String? = nil,
        monthlyEquivalentPrice: String?,
        savingsPercent: Int?,
        freeTrialDays: Int?,
        renewalPeriodCount: Int,
        renewalPeriodUnit: RenewalUnit,
        isBestValue: Bool
    ) {
        self.id = id
        self.isAnnual = isAnnual
        self.displayPrice = displayPrice
        self.zeroDisplayPrice = zeroDisplayPrice
        self.monthlyEquivalentPrice = monthlyEquivalentPrice
        self.savingsPercent = savingsPercent
        self.freeTrialDays = freeTrialDays.flatMap { $0 > 0 ? $0 : nil }
        self.renewalPeriodCount = renewalPeriodCount
        self.renewalPeriodUnit = renewalPeriodUnit
        self.isBestValue = isBestValue
    }

    /// Localized compact period suffix (`/yr`, `/mo`, `/wk`, `/day`).
    func shortPeriodSuffix(language: AppLanguage) -> String {
        switch renewalPeriodUnit {
        case .year:
            return language.localized(
                english: "/yr",
                traditionalChinese: "/年",
                simplifiedChinese: "/年",
                japanese: "/年",
                korean: "/년"
            )
        case .month:
            return language.localized(
                english: "/mo",
                traditionalChinese: "/月",
                simplifiedChinese: "/月",
                japanese: "/月",
                korean: "/월"
            )
        case .week:
            return language.localized(
                english: "/wk",
                traditionalChinese: "/週",
                simplifiedChinese: "/周",
                japanese: "/週",
                korean: "/주"
            )
        case .day:
            return language.localized(
                english: "/day",
                traditionalChinese: "/天",
                simplifiedChinese: "/天",
                japanese: "/日",
                korean: "/일"
            )
        }
    }

    // MARK: - Pricing & Trial Math

    /// Computes `annualPrice / 12` rounded to 2 decimal places using standard half-up
    /// rounding. Returns `nil` for non-positive, NaN, or sub-cent prices.
    static func monthlyEquivalentDecimal(annualPrice: Decimal) -> Decimal? {
        guard !annualPrice.isNaN, annualPrice > 0 else { return nil }
        var raw = annualPrice / Decimal(12)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &raw, 2, .plain)
        guard rounded > 0 else { return nil }
        return rounded
    }

    /// Formats the monthly equivalent using StoreKit's exact currency format style.
    static func formattedMonthlyEquivalent(
        annualPrice: Decimal,
        formatStyle: Decimal.FormatStyle.Currency
    ) -> String? {
        guard let monthly = monthlyEquivalentDecimal(annualPrice: annualPrice) else {
            return nil
        }
        return monthly.formatted(formatStyle)
    }

    /// Formats `0` in the storefront's exact currency with zero fractional digits (e.g. `"$0"`, `"NT$0"`, `"¥0"`).
    static func formattedZeroPrice(formatStyle: Decimal.FormatStyle.Currency) -> String {
        Decimal(0).formatted(formatStyle.precision(.fractionLength(0)))
    }

    /// Computes whole-number savings percentage of `annualPrice` vs. `12 × monthlyPrice`.
    /// Returns `nil` unless both prices are positive finite numbers and the annual plan
    /// yields a genuine `1...99%` savings.
    static func savingsPercent(annualPrice: Decimal, monthlyPrice: Decimal) -> Int? {
        guard !annualPrice.isNaN, !monthlyPrice.isNaN,
              annualPrice > 0, monthlyPrice > 0 else {
            return nil
        }
        let annualizedMonthly = monthlyPrice * Decimal(12)
        guard annualizedMonthly > annualPrice else { return nil }

        var rawPercent = ((annualizedMonthly - annualPrice) / annualizedMonthly) * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &rawPercent, 0, .plain)
        let percent = NSDecimalNumber(decimal: rounded).intValue
        guard percent > 0, percent < 100 else { return nil }
        return percent
    }

    /// Converts an introductory free-trial subscription period into approximate days.
    static func freeTrialDays(periodCount: Int, unit: RenewalUnit) -> Int? {
        guard periodCount > 0 else { return nil }
        switch unit {
        case .day:
            return periodCount
        case .week:
            return periodCount * 7
        case .month:
            return periodCount * 30
        case .year:
            return periodCount * 365
        }
    }

    /// Enforces StoreKit 2 intro-offer eligibility: ineligible users NEVER receive trial days.
    static func resolvedFreeTrialDays(
        introOfferDays: Int?,
        isEligibleForIntroOffer: Bool
    ) -> Int? {
        guard isEligibleForIntroOffer, let introOfferDays, introOfferDays > 0 else {
            return nil
        }
        return introOfferDays
    }

    /// Computes the transparent reminder milestone day (`trialDays - 2`, clamped to `>= 1`)
    /// for a positive free-trial duration (e.g. Day 5 for a 7-day trial).
    static func trialReminderDay(for trialDays: Int) -> Int? {
        guard trialDays > 0 else { return nil }
        return max(1, trialDays - 2)
    }

    /// Stable ordering that always places the annual plan before monthly options.
    static func sortAnnualFirst(_ plans: [SavvyPaywallPlan]) -> [SavvyPaywallPlan] {
        plans.enumerated()
            .sorted { lhs, rhs in
                let lhsAnnual = lhs.element.isAnnual || lhs.element.id == SAVEProAccessPolicy.ProductID.annual
                let rhsAnnual = rhs.element.isAnnual || rhs.element.id == SAVEProAccessPolicy.ProductID.annual
                if lhsAnnual != rhsAnnual {
                    return lhsAnnual
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Builds a plan from raw decimal price inputs and a currency format style.
    /// Shared by both StoreKit mapping and `#if DEBUG` fixtures/tests.
    static func make(
        id: String,
        price: Decimal,
        displayPrice: String,
        formatStyle: Decimal.FormatStyle.Currency,
        renewalPeriodCount: Int,
        renewalPeriodUnit: RenewalUnit,
        freeTrialDays: Int?,
        isEligibleForIntroOffer: Bool = true,
        monthlyReferencePrice: Decimal?
    ) -> SavvyPaywallPlan {
        let isAnnual = id == SAVEProAccessPolicy.ProductID.annual
            || (renewalPeriodUnit == .year && renewalPeriodCount == 1)
        let monthlyEquivalent = isAnnual
            ? formattedMonthlyEquivalent(annualPrice: price, formatStyle: formatStyle)
            : nil
        let savings = isAnnual
            ? monthlyReferencePrice.flatMap { savingsPercent(annualPrice: price, monthlyPrice: $0) }
            : nil
        let effectiveTrialDays = resolvedFreeTrialDays(
            introOfferDays: freeTrialDays,
            isEligibleForIntroOffer: isEligibleForIntroOffer
        )

        return SavvyPaywallPlan(
            id: id,
            isAnnual: isAnnual,
            displayPrice: displayPrice,
            zeroDisplayPrice: formattedZeroPrice(formatStyle: formatStyle),
            monthlyEquivalentPrice: monthlyEquivalent,
            savingsPercent: savings,
            freeTrialDays: effectiveTrialDays,
            renewalPeriodCount: max(renewalPeriodCount, 1),
            renewalPeriodUnit: renewalPeriodUnit,
            isBestValue: isAnnual
        )
    }

    /// Maps StoreKit 2 `Product` instances into sorted `SavvyPaywallPlan` values,
    /// stripping introductory trial offers whenever `introOfferEligibility[product.id]` is not `true`.
    static func from(
        products: [Product],
        introOfferEligibility: [String: Bool]
    ) -> [SavvyPaywallPlan] {
        let monthlyReference = products.first { product in
            if product.id == SAVEProAccessPolicy.ProductID.monthly { return true }
            if let period = product.subscription?.subscriptionPeriod {
                return period.unit == .month && period.value == 1
            }
            return false
        }?.price

        let plans = products.map { product -> SavvyPaywallPlan in
            let subscriptionPeriod = product.subscription?.subscriptionPeriod
            let periodUnit: RenewalUnit
            let periodCount: Int

            if let subscriptionPeriod {
                periodCount = max(subscriptionPeriod.value, 1)
                periodUnit = Self.renewalUnit(from: subscriptionPeriod.unit)
            } else if product.id == SAVEProAccessPolicy.ProductID.annual {
                periodCount = 1
                periodUnit = .year
            } else {
                periodCount = 1
                periodUnit = .month
            }

            let isEligible = introOfferEligibility[product.id] ?? false
            let introTrialDays: Int?
            if isEligible,
               let intro = product.subscription?.introductoryOffer,
               intro.paymentMode == .freeTrial {
                let introUnit = Self.renewalUnit(from: intro.period.unit)
                introTrialDays = freeTrialDays(
                    periodCount: intro.period.value * max(intro.periodCount, 1),
                    unit: introUnit
                )
            } else {
                introTrialDays = nil
            }

            return SavvyPaywallPlan.make(
                id: product.id,
                price: product.price,
                displayPrice: product.displayPrice,
                formatStyle: product.priceFormatStyle,
                renewalPeriodCount: periodCount,
                renewalPeriodUnit: periodUnit,
                freeTrialDays: introTrialDays,
                isEligibleForIntroOffer: isEligible,
                monthlyReferencePrice: monthlyReference
            )
        }

        return sortAnnualFirst(plans)
    }

    /// Async convenience factory that queries real StoreKit 2 intro-offer eligibility per product.
    static func from(products: [Product]) async -> [SavvyPaywallPlan] {
        var eligibility: [String: Bool] = [:]
        for product in products {
            eligibility[product.id] = await product.subscription?.isEligibleForIntroOffer ?? false
        }
        return from(products: products, introOfferEligibility: eligibility)
    }

    private static func renewalUnit(from unit: Product.SubscriptionPeriod.Unit) -> RenewalUnit {
        switch unit {
        case .day:
            return .day
        case .week:
            return .week
        case .month:
            return .month
        case .year:
            return .year
        @unknown default:
            return .month
        }
    }
}

/// Errors surfaced when subscription plans cannot be retrieved from StoreKit.
nonisolated enum SavvyPaywallLoadError: LocalizedError, Equatable, Sendable {
    case storeUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .storeUnavailable(let message):
            return message
        }
    }
}

/// StoreKit + entitlement boundary consumed by `SavvyPaywallViewModel`.
@MainActor
protocol SavvyPaywallStoreClient {
    var currentTier: SaveProTier { get }
    var isPurchasingAvailable: Bool { get }
    func loadPlans() async throws -> [SavvyPaywallPlan]
    func purchase(productID: String) async -> SaveStoreKitService.PurchaseOutcome
    func restorePurchases() async -> SaveStoreKitService.PurchaseOutcome
    func hasPendingPurchase(productID: String, owner: String?) -> Bool
}

extension SavvyPaywallStoreClient {
    func hasPendingPurchase(productID: String, owner: String?) -> Bool {
        false
    }
}

/// Production bridge over `SaveStoreKitService.shared`, `SaveEntitlementStore.shared`,
/// and `SAVEProAccessPolicy`.
///
/// Never grants Pro locally: `.success` is returned only when StoreKit and backend
/// verification succeed, followed by an authoritative `SaveEntitlementStore.refresh()`.
@MainActor
final class LiveSavvyPaywallStoreClient: SavvyPaywallStoreClient {
    private let storeKit: SaveStoreKitService
    private let entitlements: SaveEntitlementStore
    private let purchasingAvailableProvider: () -> Bool

    init(
        storeKit: SaveStoreKitService = .shared,
        entitlements: SaveEntitlementStore = .shared,
        purchasingAvailable: @escaping () -> Bool = { SAVEProAccessPolicy.purchasingIsAvailable }
    ) {
        self.storeKit = storeKit
        self.entitlements = entitlements
        self.purchasingAvailableProvider = purchasingAvailable
    }

    var currentTier: SaveProTier {
        entitlements.tier
    }

    var isPurchasingAvailable: Bool {
        purchasingAvailableProvider()
    }

    func loadPlans() async throws -> [SavvyPaywallPlan] {
        await storeKit.loadProducts()
        if storeKit.products.isEmpty, let error = storeKit.lastError {
            throw SavvyPaywallLoadError.storeUnavailable(error)
        }
        var introOfferEligibility: [String: Bool] = [:]
        for product in storeKit.products {
            introOfferEligibility[product.id] = await product.subscription?.isEligibleForIntroOffer ?? false
        }
        return SavvyPaywallPlan.from(
            products: storeKit.products,
            introOfferEligibility: introOfferEligibility
        )
    }

    func purchase(productID: String) async -> SaveStoreKitService.PurchaseOutcome {
        guard isPurchasingAvailable else { return .unavailable }
        guard let product = storeKit.products.first(where: { $0.id == productID }) else {
            return .unavailable
        }
        let outcome = await storeKit.purchase(product)
        if outcome == .success {
            await entitlements.refresh()
        }
        return outcome
    }

    func restorePurchases() async -> SaveStoreKitService.PurchaseOutcome {
        guard isPurchasingAvailable else { return .unavailable }
        let outcome = await storeKit.restorePurchases()
        if outcome == .success {
            await entitlements.refresh()
        }
        return outcome
    }

    func hasPendingPurchase(productID: String, owner: String?) -> Bool {
        guard let owner else { return false }
        return storeKit.hasPendingPurchase(productID: productID, owner: owner)
    }
}

#if DEBUG
/// Deterministic QA & SwiftUI Preview client supporting all paywall lifecycle states.
@MainActor
enum SavvyPaywallPreviewClient: SavvyPaywallStoreClient, Equatable {
    case loaded
    case loadedIneligible
    case loading
    case unavailable
    case purchased

    var currentTier: SaveProTier {
        self == .purchased ? .pro : .free
    }

    var isPurchasingAvailable: Bool {
        self != .unavailable
    }

    func loadPlans() async throws -> [SavvyPaywallPlan] {
        switch self {
        case .loaded, .purchased:
            return Self.samplePlans(isEligibleForIntroOffer: true)
        case .loadedIneligible:
            return Self.samplePlans(isEligibleForIntroOffer: false)
        case .loading:
            try await Task.sleep(for: .seconds(600))
            return Self.samplePlans()
        case .unavailable:
            throw SavvyPaywallLoadError.storeUnavailable("Plans are unavailable right now.")
        }
    }

    func purchase(productID: String) async -> SaveStoreKitService.PurchaseOutcome {
        switch self {
        case .loaded, .loadedIneligible, .purchased:
            return .success
        case .loading:
            return .pending
        case .unavailable:
            return .unavailable
        }
    }

    func restorePurchases() async -> SaveStoreKitService.PurchaseOutcome {
        switch self {
        case .loaded, .loadedIneligible, .purchased:
            return .success
        case .loading:
            return .pending
        case .unavailable:
            return .unavailable
        }
    }

    static func samplePlans(
        currencyCode: String = "USD",
        locale: Locale = Locale(identifier: "en_US"),
        isEligibleForIntroOffer: Bool = true
    ) -> [SavvyPaywallPlan] {
        let annualPrice = Decimal(sign: .plus, exponent: -2, significand: 3999)
        let monthlyPrice = Decimal(sign: .plus, exponent: -2, significand: 699)
        let formatStyle = Decimal.FormatStyle.Currency(code: currencyCode, locale: locale)

        let annual = SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.annual,
            price: annualPrice,
            displayPrice: annualPrice.formatted(formatStyle),
            formatStyle: formatStyle,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .year,
            freeTrialDays: 7,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            monthlyReferencePrice: monthlyPrice
        )
        let monthly = SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.monthly,
            price: monthlyPrice,
            displayPrice: monthlyPrice.formatted(formatStyle),
            formatStyle: formatStyle,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .month,
            freeTrialDays: nil,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            monthlyReferencePrice: monthlyPrice
        )
        return SavvyPaywallPlan.sortAnnualFirst([annual, monthly])
    }
}
#endif

/// Observable state machine for `SavvyPaywallView`.
@MainActor
@Observable
final class SavvyPaywallViewModel {
    enum State: Equatable {
        case loading
        case loaded(plans: [SavvyPaywallPlan], selectedPlanID: String)
        case purchasing(plans: [SavvyPaywallPlan], selectedPlanID: String)
        case purchased
        case unavailable(String)
    }

    enum BannerKind: Equatable {
        case info
        case warning
        case error
    }

    struct StatusBanner: Equatable {
        let kind: BannerKind
        let english: String
        let traditionalChinese: String
        let simplifiedChinese: String
        let japanese: String
        let korean: String

        func localized(for language: AppLanguage) -> String {
            language.localized(
                english: english,
                traditionalChinese: traditionalChinese,
                simplifiedChinese: simplifiedChinese,
                japanese: japanese,
                korean: korean
            )
        }
    }

    struct FailedTrialReminderRetry: Equatable, Sendable {
        let productID: String
        let trialDays: Int
        let language: AppLanguage
        let trialExpirationDate: Date
        let owner: String?

        init(
            productID: String,
            trialDays: Int,
            language: AppLanguage,
            trialExpirationDate: Date,
            owner: String? = nil
        ) {
            self.productID = productID
            self.trialDays = trialDays
            self.language = language
            self.trialExpirationDate = trialExpirationDate
            self.owner = owner
        }
    }

    let trigger: SavvyPaywallTrigger
    private let client: any SavvyPaywallStoreClient
    private let analytics: SaveFunnelAnalytics
    private let reminderScheduler: any SavvyTrialReminderScheduling
    private let userDefaults: UserDefaults
    private let currentOwner: () -> String?
    private let now: () -> Date
    private let hasPresetPreviewState: Bool
    private var hasTrackedViewed = false
    private var hasTrackedDismissed = false
    private var isRetryingReminder = false

    private(set) var state: State
    private(set) var statusBanner: StatusBanner?
    private(set) var isRestoring = false
    /// Preserved trial dates when scheduling the enabled Day-5 local notification failed
    /// (e.g. notification permission denied), enabling automatic foreground retry after
    /// returning from iOS Settings relative to the original trial dates.
    private(set) var failedTrialReminderRetry: FailedTrialReminderRetry?
    private(set) var reminderRescheduledSucceeded = false
    /// Day-5 trial reminder toggle state. Defaults ON for trial-eligible plans; ignored & hidden when ineligible or on Monthly.
    var isTrialReminderEnabled: Bool = true

    var reminderScheduleFailed: Bool {
        failedTrialReminderRetry != nil
    }

    init(
        trigger: SavvyPaywallTrigger,
        client: (any SavvyPaywallStoreClient)? = nil,
        analytics: SaveFunnelAnalytics = .shared,
        reminderScheduler: (any SavvyTrialReminderScheduling)? = nil,
        userDefaults: UserDefaults = .standard,
        currentOwner: @escaping () -> String? = { SaveEntitlementSession.current.owner },
        now: @escaping () -> Date = Date.init,
        previewState: State? = nil
    ) {
        self.trigger = trigger
        self.client = client ?? LiveSavvyPaywallStoreClient()
        self.analytics = analytics
        self.reminderScheduler = reminderScheduler ?? LiveSavvyTrialReminderScheduler()
        self.userDefaults = userDefaults
        self.currentOwner = currentOwner
        self.now = now
        if let previewState {
            self.state = previewState
            self.hasPresetPreviewState = true
        } else {
            self.state = .loading
            self.hasPresetPreviewState = false
        }
    }

    var shouldAutoDismissAfterPurchase: Bool {
        state == .purchased && !reminderScheduleFailed
    }

    // MARK: - Derived State

    var plans: [SavvyPaywallPlan] {
        switch state {
        case .loaded(let plans, _), .purchasing(let plans, _):
            return plans
        case .loading, .purchased, .unavailable:
            return []
        }
    }

    var selectedPlanID: String? {
        switch state {
        case .loaded(_, let id), .purchasing(_, let id):
            return id
        case .loading, .purchased, .unavailable:
            return nil
        }
    }

    var selectedPlan: SavvyPaywallPlan? {
        guard let selectedPlanID else { return nil }
        return plans.first(where: { $0.id == selectedPlanID })
    }

    var activeTrialDays: Int? {
        guard let trialDays = selectedPlan?.freeTrialDays, trialDays > 0 else { return nil }
        return trialDays
    }

    /// True only when the currently selected plan carries a real, eligible introductory free trial.
    var isSelectedPlanTrialEligible: Bool {
        activeTrialDays != nil
    }

    var onboardingBacklogTier: SavvyOnboardingBacklogTier? {
        SavvyOnboardingBacklogTier.load(from: userDefaults)
    }

    var isPurchasing: Bool {
        if case .purchasing = state { return true }
        return false
    }

    /// Close button and interactive swipe dismissal are disabled only during an active purchase.
    var isDismissDisabled: Bool {
        isPurchasing
    }

    var isPurchasingAvailable: Bool {
        client.isPurchasingAvailable
    }

    // MARK: - Trigger-Aware Copy

    func headline(language: AppLanguage) -> String {
        if case .onboardingOffer = trigger {
            switch onboardingBacklogTier {
            case .hundredPlus:
                return language.localized(
                    english: "Turn 100+ saved posts into your map",
                    traditionalChinese: "把 100+ 篇收藏，全部放進地圖",
                    simplifiedChinese: "把 100+ 篇收藏，全部放进地图",
                    japanese: "100件以上の保存を、自分の地図へ",
                    korean: "100곳 넘는 저장 리스트를 내 지도로"
                )
            case .twentyToHundred:
                return language.localized(
                    english: "Map all 20–100 spots without a cap",
                    traditionalChinese: "20–100 間口袋名單，一次收進地圖",
                    simplifiedChinese: "20–100 家口袋名单，一次收进地图",
                    japanese: "20〜100件の行きたい店を、上限なしで地図に",
                    korean: "20–100곳의 리스트를 제한 없이 지도에"
                )
            case .under20, nil:
                break
            }
        }
        return language.localized(
            english: "Save every place you love",
            traditionalChinese: "想去的地方，全部存下",
            simplifiedChinese: "想去的地方，全部存下",
            japanese: "好きな場所を、ぜんぶ保存",
            korean: "좋아하는 곳을 모두 저장하세요"
        )
    }

    func subtitle(language: AppLanguage) -> String {
        let limit = SAVEProAccessPolicy.freeSavedPlaceLimit
        switch trigger {
        case .onboardingOffer:
            switch onboardingBacklogTier {
            case .hundredPlus:
                return language.localized(
                    english: "You have 100+ spots waiting — Free holds \(limit). Unlock unlimited places for your full backlog.",
                    traditionalChinese: "你有 100+ 間口袋名單等著整理，免費版上限 \(limit) 間。升級即可無限收藏。",
                    simplifiedChinese: "你有 100+ 家口袋名单等着整理，免费版上限 \(limit) 家。升级即可无限收藏。",
                    japanese: "100件以上の気になるお店が待っています。無料枠は \(limit) 件まで — 無制限に保存しましょう。",
                    korean: "저장해 둔 100곳 이상이 기다리고 있어요. 무료는 \(limit)곳까지 — 무제한으로 열어 보세요."
                )
            case .twentyToHundred:
                return language.localized(
                    english: "Free holds \(limit) places — unlock unlimited saves for your 20–100 spot backlog.",
                    traditionalChinese: "免費版上限 \(limit) 間，升級即可完整收錄你累積的 20–100 間口袋名單。",
                    simplifiedChinese: "免费版上限 \(limit) 家，升级即可完整收录你积累的 20–100 家口袋名单。",
                    japanese: "無料枠は \(limit) 件まで。溜まった 20〜100 件の保存を無制限に地図へ整理できます。",
                    korean: "무료는 \(limit)곳까지 저장됩니다. 모아 둔 20–100곳을 무제한으로 정리해 보세요."
                )
            case .under20:
                return language.localized(
                    english: "Start free with \(limit) places, or unlock unlimited saves as your map grows.",
                    traditionalChinese: "免費版可存 \(limit) 個地點，或升級解鎖無限收藏，讓地圖隨靈感擴展。",
                    simplifiedChinese: "免费版可存 \(limit) 个地点，或升级解锁无限收藏，让地图随灵感扩展。",
                    japanese: "無料版は \(limit) 件まで保存可能。アップグレードでこれからの保存も無制限に。",
                    korean: "무료로 \(limit)곳까지 시작하거나 업그레이드해 앞으로의 저장도 무제한으로 확장해 보세요."
                )
            case nil:
                return language.localized(
                    english: "Free includes \(limit) places. Upgrade for unlimited saves across every city.",
                    traditionalChinese: "免費版可存 \(limit) 個地點，升級即可無限收藏每座城市的口袋名單。",
                    simplifiedChinese: "免费版可存 \(limit) 个地点，升级即可无限收藏每座城市的口袋名单。",
                    japanese: "無料版は \(limit) 件まで保存できます。アップグレードでどの街のスポットも無制限に。",
                    korean: "무료 플랜은 \(limit)곳까지 저장할 수 있어요. 업그레이드해 모든 도시의 장소를 무제한 저장하세요."
                )
            }
        case .passport:
            return language.localized(
                english: "Free includes \(limit) saved places & \(SAVEProAccessPolicy.freeDailyAILimit) Savvy AI/day. Upgrade anytime for unlimited access.",
                traditionalChinese: "免費版可收藏 \(limit) 個地點、每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次 Savvy AI，隨時升級無限解鎖。",
                simplifiedChinese: "免费版可收藏 \(limit) 个地点、每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次 Savvy AI，随时升级无限解锁。",
                japanese: "無料版には \(limit) 件の保存と1日 \(SAVEProAccessPolicy.freeDailyAILimit) 回の Savvy AI が含まれます。いつでも無制限へアップグレードできます。",
                korean: "무료 플랜에는 장소 \(limit)곳과 하루 Savvy AI \(SAVEProAccessPolicy.freeDailyAILimit)회가 포함됩니다. 언제든 업그레이드해 무제한으로 이용하세요."
            )
        case .savedPlaceLimit:
            return language.localized(
                english: "Your new spot is safely parked in To review. Upgrade to add it to your map.",
                traditionalChinese: "新地點已安全暫存在「待確認」，升級即可加進你的地圖。",
                simplifiedChinese: "新地点已安全暂存在“待确认”，升级即可加进你的地图。",
                japanese: "新しいスポットは「確認待ち」に安全に保管されています。アップグレードして地図に追加しましょう。",
                korean: "새 장소는 ‘검토 대기’에 안전하게 보관되었어요. 업그레이드해 지도에 추가해 보세요."
            )
        case .dailyAILimitReached(let limit):
            let effectiveLimit = limit > 0 ? limit : SAVEProAccessPolicy.freeDailyAILimit
            return language.localized(
                english: "You've used today's \(effectiveLimit) free Savvy AI assists. Upgrade to Savvy Pro for unlimited trip planning.",
                traditionalChinese: "今日免費 \(effectiveLimit) 次 Savvy AI 已用完，升級 Savvy Pro 即可無限討論行程與推薦。",
                simplifiedChinese: "今日免费 \(effectiveLimit) 次 Savvy AI 已用完，升级 Savvy Pro 即可无限讨论行程与推荐。",
                japanese: "本日の無料 Savvy AI（\(effectiveLimit) 回）を使い切りました。Savvy Pro で無制限にプラン相談できます。",
                korean: "오늘의 무료 Savvy AI \(effectiveLimit)회를 모두 사용했어요. Savvy Pro로 업그레이드해 무제한으로 일정을 계획해 보세요."
            )
        }
    }

    func limitBadgeText(language: AppLanguage) -> String? {
        switch trigger {
        case .savedPlaceLimit(let currentCount):
            let displayCount = currentCount > 0 ? currentCount : SAVEProAccessPolicy.freeSavedPlaceLimit
            return language.localized(
                english: "\(displayCount) / \(SAVEProAccessPolicy.freeSavedPlaceLimit) free places",
                traditionalChinese: "已使用 \(displayCount) / \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個免費名額",
                simplifiedChinese: "已使用 \(displayCount) / \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个免费名额",
                japanese: "無料枠 \(displayCount) / \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件を使用中",
                korean: "무료 저장 \(displayCount) / \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 사용 중"
            )
        case .dailyAILimitReached(let limit):
            let effectiveLimit = limit > 0 ? limit : SAVEProAccessPolicy.freeDailyAILimit
            return language.localized(
                english: "\(effectiveLimit) / \(effectiveLimit) daily AI used",
                traditionalChinese: "今日 AI 額度 \(effectiveLimit) / \(effectiveLimit)",
                simplifiedChinese: "今日 AI 额度 \(effectiveLimit) / \(effectiveLimit)",
                japanese: "本日の AI 利用 \(effectiveLimit) / \(effectiveLimit)",
                korean: "오늘 AI 사용량 \(effectiveLimit) / \(effectiveLimit)"
            )
        case .onboardingOffer, .passport:
            return nil
        }
    }

    func primaryCTATitle(language: AppLanguage) -> String {
        if let trialDays = selectedPlan?.freeTrialDays, trialDays > 0 {
            return language.localized(
                english: "Start \(trialDays)-day free trial",
                traditionalChinese: "開始 \(trialDays) 天免費試用",
                simplifiedChinese: "开始 \(trialDays) 天免费试用",
                japanese: "\(trialDays)日間の無料トライアルを始める",
                korean: "\(trialDays)일 무료 체험 시작"
            )
        }
        if let plan = selectedPlan {
            let priceWithUnit = "\(plan.displayPrice)\(plan.shortPeriodSuffix(language: language))"
            return language.localized(
                english: "Continue · \(priceWithUnit)",
                traditionalChinese: "繼續 · \(priceWithUnit)",
                simplifiedChinese: "继续 · \(priceWithUnit)",
                japanese: "続ける · \(priceWithUnit)",
                korean: "계속하기 · \(priceWithUnit)"
            )
        }
        return language.localized(
            english: "Continue",
            traditionalChinese: "繼續",
            simplifiedChinese: "继续",
            japanese: "続ける",
            korean: "계속하기"
        )
    }

    // MARK: - Actions

    func trackViewedIfNeeded() {
        guard !hasPresetPreviewState, !hasTrackedViewed else { return }
        hasTrackedViewed = true
        analytics.trackPaywallViewed(
            trigger: trigger,
            savedPlaceCount: trigger.analyticsSavedPlaceCount,
            freeLimit: SAVEProAccessPolicy.freeSavedPlaceLimit
        )
    }

    func trackDismissedIfNeeded() {
        guard !hasPresetPreviewState, !hasTrackedDismissed, state != .purchased else { return }
        hasTrackedDismissed = true
        analytics.trackPaywallDismissed(trigger: trigger)
    }

    func loadIfNeeded() async {
        guard !hasPresetPreviewState else { return }
        switch state {
        case .loaded, .purchasing, .purchased:
            return
        case .loading, .unavailable:
            await load()
        }
    }

    func load() async {
        guard !isPurchasing else { return }
        if client.currentTier == .pro {
            statusBanner = nil
            state = .purchased
            return
        }

        statusBanner = nil
        state = .loading

        do {
            let fetched = try await client.loadPlans()
            guard !Task.isCancelled else { return }

            if client.currentTier == .pro {
                state = .purchased
                return
            }

            let sorted = SavvyPaywallPlan.sortAnnualFirst(fetched)
            guard let defaultPlan = sorted.first(where: { $0.id == SAVEProAccessPolicy.ProductID.annual })
                ?? sorted.first(where: \.isAnnual)
                ?? sorted.first else {
                state = .unavailable("Plans are unavailable right now.")
                return
            }

            state = .loaded(plans: sorted, selectedPlanID: defaultPlan.id)
        } catch is CancellationError {
            return
        } catch let loadError as SavvyPaywallLoadError {
            let message = loadError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            state = .unavailable(message.isEmpty ? "Plans are unavailable right now." : message)
        } catch {
            state = .unavailable("Plans are unavailable right now.")
        }
    }

    func retry() async {
        guard !isPurchasing, state != .purchased else { return }
        await load()
    }

    func selectPlan(_ planID: String) {
        guard case .loaded(let plans, let currentID) = state,
              plans.contains(where: { $0.id == planID }) else {
            return
        }
        if currentID != planID {
            state = .loaded(plans: plans, selectedPlanID: planID)
            statusBanner = nil
        }
    }

    func handleTrialReminderToggleChanged(_ enabled: Bool) async {
        isTrialReminderEnabled = enabled
        if !enabled {
            SavvyPendingTrialReminderIntentStore.clear(
                owner: currentOwner(),
                userDefaults: userDefaults
            )
            await reminderScheduler.cancelReminder()
        }
    }

    @discardableResult
    func purchaseSelected(language: AppLanguage = .english) async -> Bool {
        guard case .loaded(let plans, let selectedPlanID) = state, !isRestoring else {
            return false
        }
        guard client.isPurchasingAvailable else {
            statusBanner = Self.purchasingUnavailableBanner
            return false
        }

        statusBanner = nil
        failedTrialReminderRetry = nil
        reminderRescheduledSucceeded = false
        state = .purchasing(plans: plans, selectedPlanID: selectedPlanID)

        let selectedPlan = plans.first(where: { $0.id == selectedPlanID })
        let trialDays = selectedPlan?.freeTrialDays
        let hasFreeTrial = (trialDays ?? 0) > 0
        analytics.trackTrialOrPurchaseStarted(
            productID: selectedPlanID,
            trigger: trigger,
            hasFreeTrial: hasFreeTrial
        )

        let purchasingOwner = currentOwner()
        let outcome = await client.purchase(productID: selectedPlanID)
        switch outcome {
        case .success:
            if isTrialReminderEnabled, let trialDays, trialDays > 0 {
                let purchasedAt = now()
                let trialExpirationDate = purchasedAt.addingTimeInterval(
                    TimeInterval(trialDays) * SavvyTrialReminderScheduler.secondsPerDay
                )
                let scheduled = await reminderScheduler.scheduleReminder(
                    trialDays: trialDays,
                    language: language,
                    expirationDate: trialExpirationDate,
                    now: purchasedAt
                )
                if scheduled {
                    failedTrialReminderRetry = nil
                    SavvyPendingTrialReminderIntentStore.clear(
                        owner: purchasingOwner,
                        userDefaults: userDefaults
                    )
                } else {
                    failedTrialReminderRetry = FailedTrialReminderRetry(
                        productID: selectedPlanID,
                        trialDays: trialDays,
                        language: language,
                        trialExpirationDate: trialExpirationDate,
                        owner: purchasingOwner
                    )
                    SavvyPendingTrialReminderIntentStore.save(
                        SavvyPendingTrialReminderIntent(
                            productID: selectedPlanID,
                            trialDays: trialDays,
                            languageRawValue: language.rawValue,
                            owner: purchasingOwner,
                            trialExpirationDate: trialExpirationDate,
                            awaitingNotificationPermission: true
                        ),
                        userDefaults: userDefaults
                    )
                }
            } else {
                SavvyPendingTrialReminderIntentStore.clear(
                    owner: purchasingOwner,
                    userDefaults: userDefaults
                )
                await reminderScheduler.cancelReminder()
                failedTrialReminderRetry = nil
            }
            statusBanner = nil
            state = .purchased
            return true
        case .userCancelled:
            await reminderScheduler.cancelReminder()
            statusBanner = nil
            state = .loaded(plans: plans, selectedPlanID: selectedPlanID)
            return false
        case .pending:
            await reminderScheduler.cancelReminder()
            if isTrialReminderEnabled, let trialDays, trialDays > 0 {
                SavvyPendingTrialReminderIntentStore.save(
                    SavvyPendingTrialReminderIntent(
                        productID: selectedPlanID,
                        trialDays: trialDays,
                        languageRawValue: language.rawValue,
                        owner: purchasingOwner
                    ),
                    userDefaults: userDefaults
                )
            } else {
                SavvyPendingTrialReminderIntentStore.clear(
                    owner: purchasingOwner,
                    userDefaults: userDefaults
                )
            }
            statusBanner = StatusBanner(
                kind: .info,
                english: "Waiting for approval. Savvy Pro will unlock once confirmed.",
                traditionalChinese: "等待核准中。核准後將自動開通 Savvy Pro。",
                simplifiedChinese: "等待批准中。批准后将自动开通 Savvy Pro。",
                japanese: "承認待ちです。確認され次第 Savvy Pro が有効になります。",
                korean: "승인 대기 중입니다. 확인되면 Savvy Pro가 자동으로 열립니다."
            )
            state = .loaded(plans: plans, selectedPlanID: selectedPlanID)
            return false
        case .failed(let message):
            await reminderScheduler.cancelReminder()
            if client.hasPendingPurchase(productID: selectedPlanID, owner: purchasingOwner),
               isTrialReminderEnabled,
               let trialDays,
               trialDays > 0 {
                let existing = SavvyPendingTrialReminderIntentStore.load(
                    owner: purchasingOwner,
                    userDefaults: userDefaults
                )
                if existing == nil || existing?.awaitingNotificationPermission == true {
                    SavvyPendingTrialReminderIntentStore.save(
                        SavvyPendingTrialReminderIntent(
                            productID: selectedPlanID,
                            trialDays: trialDays,
                            languageRawValue: language.rawValue,
                            owner: purchasingOwner
                        ),
                        userDefaults: userDefaults
                    )
                }
            }
            statusBanner = Self.localizedFailureBanner(
                rawMessage: message,
                isRestore: false
            )
            state = .loaded(plans: plans, selectedPlanID: selectedPlanID)
            return false
        case .unavailable:
            await reminderScheduler.cancelReminder()
            statusBanner = Self.purchasingUnavailableBanner
            state = .loaded(plans: plans, selectedPlanID: selectedPlanID)
            return false
        }
    }

    /// Retries scheduling the enabled trial reminder after the user enables notifications
    /// in iOS Settings and returns to the app, preserving the original trial expiration date
    /// and guarding against concurrent duplicate scheduling or cross-account execution.
    @discardableResult
    func retryFailedTrialReminderIfNeeded() async -> Bool {
        guard !isRetryingReminder, let retry = failedTrialReminderRetry else { return false }
        let activeOwner = SavvyPendingTrialReminderIntentStore.normalizedOwner(currentOwner())
        if let retryOwner = SavvyPendingTrialReminderIntentStore.normalizedOwner(retry.owner),
           retryOwner != activeOwner {
            return false
        }
        isRetryingReminder = true
        defer { isRetryingReminder = false }

        let targetOwner = retry.owner ?? activeOwner
        let currentDate = now()
        guard SavvyTrialReminderScheduler.reminderOffsetSeconds(
            for: retry.trialDays,
            expirationDate: retry.trialExpirationDate,
            now: currentDate
        ) != nil else {
            failedTrialReminderRetry = nil
            SavvyPendingTrialReminderIntentStore.clear(
                owner: targetOwner,
                userDefaults: userDefaults
            )
            return false
        }
        let scheduled = await reminderScheduler.scheduleReminder(
            trialDays: retry.trialDays,
            language: retry.language,
            expirationDate: retry.trialExpirationDate,
            now: currentDate
        )
        if scheduled {
            failedTrialReminderRetry = nil
            reminderRescheduledSucceeded = true
            SavvyPendingTrialReminderIntentStore.clear(
                owner: targetOwner,
                userDefaults: userDefaults
            )
        }
        return scheduled
    }

    @discardableResult
    func restorePurchases() async -> Bool {
        guard !isPurchasing, !isRestoring, state != .purchased else { return false }
        guard client.isPurchasingAvailable else {
            statusBanner = StatusBanner(
                kind: .info,
                english: "Nothing to restore yet. Savvy Pro isn’t available for purchase yet.",
                traditionalChinese: "目前沒有可恢復的購買，Savvy Pro 尚未開放訂閱。",
                simplifiedChinese: "目前没有可恢复的购买，Savvy Pro 尚未开放订阅。",
                japanese: "復元できる購入はありません。Savvy Pro はまだ購入できません。",
                korean: "복원할 구매 내역이 없습니다. Savvy Pro는 아직 구매할 수 없어요."
            )
            return false
        }

        isRestoring = true
        statusBanner = nil
        defer { isRestoring = false }

        let restoringOwner = currentOwner()
        let outcome = await client.restorePurchases()
        switch outcome {
        case .success:
            if let awaitingIntent = SavvyPendingTrialReminderIntentStore.load(
                owner: restoringOwner,
                userDefaults: userDefaults
            ),
               awaitingIntent.awaitingNotificationPermission,
               let expirationDate = awaitingIntent.trialExpirationDate {
                failedTrialReminderRetry = FailedTrialReminderRetry(
                    productID: awaitingIntent.productID,
                    trialDays: awaitingIntent.trialDays,
                    language: awaitingIntent.language,
                    trialExpirationDate: expirationDate,
                    owner: restoringOwner
                )
            }
            statusBanner = nil
            state = .purchased
            return true
        case .failed(let message):
            statusBanner = Self.localizedFailureBanner(
                rawMessage: message,
                isRestore: true
            )
            return false
        case .unavailable:
            statusBanner = StatusBanner(
                kind: .info,
                english: "Nothing to restore yet.",
                traditionalChinese: "目前沒有可恢復的購買。",
                simplifiedChinese: "目前没有可恢复的购买。",
                japanese: "復元できる購入はありません。",
                korean: "복원할 구매 내역이 없습니다."
            )
            return false
        case .pending:
            statusBanner = StatusBanner(
                kind: .info,
                english: "Waiting for approval. Savvy Pro will unlock once confirmed.",
                traditionalChinese: "等待核准中。核准後將自動開通 Savvy Pro。",
                simplifiedChinese: "等待批准中。批准后将自动开通 Savvy Pro。",
                japanese: "承認待ちです。確認され次第 Savvy Pro が有効になります。",
                korean: "승인 대기 중입니다. 확인되면 Savvy Pro가 자동으로 열립니다."
            )
            return false
        case .userCancelled:
            statusBanner = nil
            return false
        }
    }

    private static func localizedFailureBanner(rawMessage: String, isRestore: Bool) -> StatusBanner {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        let fallbackEnglish = isRestore
            ? "Restore could not be completed. Please try again."
            : "Purchase could not be completed."
        let englishText = trimmed.isEmpty ? fallbackEnglish : trimmed

        if lowered.contains("sign in to savvy") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: isRestore ? "請先登入 Savvy 再恢復購買。" : "請先登入 Savvy 再進行訂閱。",
                simplifiedChinese: isRestore ? "请先登录 Savvy 再恢复购买。" : "请先登录 Savvy 再进行订阅。",
                japanese: isRestore ? "購入を復元する前に Savvy にサインインしてください。" : "購入する前に Savvy にサインインしてください。",
                korean: isRestore ? "구매를 복원하기 전에 Savvy에 로그인해 주세요." : "구독하기 전에 Savvy에 로그인해 주세요."
            )
        }
        if lowered.contains("another savvy account") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "此訂閱屬於另一個 Savvy 帳號。請登入當時購買的帳號後再恢復購買。",
                simplifiedChinese: "此订阅属于另一个 Savvy 账号。请登录当时购买的账号后再恢复购买。",
                japanese: "このサブスクリプションは別の Savvy アカウントに紐づいています。購入したアカウントでサインインし、復元してください。",
                korean: "이 구독은 다른 Savvy 계정에 연결되어 있어요. 구매한 계정으로 로그인한 뒤 복원해 주세요."
            )
        }
        if lowered.contains("not linked to a savvy account") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "此購買尚未綁定 Savvy 帳號，請聯繫客服協助處理，無須重複購買。",
                simplifiedChinese: "此购买尚未绑定 Savvy 账号，请联系客服协助处理，无需重复购买。",
                japanese: "この購入は Savvy アカウントに連携されていません。重複購入せずサポートへご連絡ください。",
                korean: "이 구매는 Savvy 계정에 연결되어 있지 않습니다. 중복 결제하지 마시고 고객지원에 문의해 주세요."
            )
        }
        if lowered.contains("no active savvy pro subscription") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "這個 Apple 帳號沒有找到有效中的 Savvy Pro 訂閱。",
                simplifiedChinese: "这个 Apple 账号未找到有效中的 Savvy Pro 订阅。",
                japanese: "この Apple Account で有効な Savvy Pro サブスクリプションが見つかりませんでした。",
                korean: "이 Apple 계정에서 활성화된 Savvy Pro 구독을 찾지 못했어요."
            )
        }
        if lowered.contains("account changed") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "你的 Savvy 帳號已切換。請登入購買時的帳號後再恢復購買。",
                simplifiedChinese: "你的 Savvy 账号已切换。请登录购买时的账号后再恢复购买。",
                japanese: "Savvy アカウントが変更されました。購入したアカウントでサインインしてから復元してください。",
                korean: "Savvy 계정이 변경되었어요. 구매한 계정으로 로그인한 뒤 복원해 주세요."
            )
        }
        if lowered.contains("could not verify") || lowered.contains("could not activate") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "目前無法驗證這筆購買，請稍後點擊「恢復購買」再試一次。",
                simplifiedChinese: "目前无法验证这笔购买，请稍后点击“恢复购买”再试一次。",
                japanese: "購入を確認できませんでした。少ししてから「購入を復元」をお試しください。",
                korean: "구매를 확인하지 못했어요. 잠시 후 ‘구매 복원’을 다시 시도해 주세요."
            )
        }
        if lowered.contains("not active") {
            return StatusBanner(
                kind: .error,
                english: englishText,
                traditionalChinese: "此訂閱目前未啟用，請檢查你的 Apple 訂閱設定。",
                simplifiedChinese: "此订阅当前未生效，请检查你的 Apple 订阅设置。",
                japanese: "このサブスクリプションは有効ではありません。Apple のサブスクリプション設定をご確認ください。",
                korean: "이 구독은 현재 활성 상태가 아닙니다. Apple 구독 설정을 확인해 주세요."
            )
        }
        return StatusBanner(
            kind: .error,
            english: englishText,
            traditionalChinese: isRestore ? "無法完成恢復購買，請再試一次。" : "無法完成購買，請再試一次。",
            simplifiedChinese: isRestore ? "无法完成恢复购买，请再试一次。" : "无法完成购买，请再试一次。",
            japanese: isRestore ? "購入の復元を完了できませんでした。もう一度お試しください。" : "購入を完了できませんでした。もう一度お試しください。",
            korean: isRestore ? "구매 복원을 완료할 수 없습니다. 다시 시도해 주세요." : "구매를 완료할 수 없습니다. 다시 시도해 주세요."
        )
    }

    private static var purchasingUnavailableBanner: StatusBanner {
        StatusBanner(
            kind: .warning,
            english: "Savvy Pro isn't available for purchase yet. Your \(SAVEProAccessPolicy.freeSavedPlaceLimit) free places are ready to use.",
            traditionalChinese: "Savvy Pro 尚未開放購買，你可以先免費收藏 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點。",
            simplifiedChinese: "Savvy Pro 尚未开放购买，你可以先免费收藏 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点。",
            japanese: "Savvy Pro はまだ購入できません。まずは無料枠の \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件をご利用いただけます。",
            korean: "Savvy Pro는 아직 구매할 수 없습니다. 무료 저장 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳을 먼저 이용해 보세요."
        )
    }
}
