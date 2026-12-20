import Foundation
import UserNotifications
import XCTest
@testable import SAVE

final class SavvyPaywallTests: XCTestCase {

    // MARK: - Plan Pricing & Math Invariants

    func testMonthlyEquivalentDecimalRoundsHalfUpAndHandlesEdgeCases() {
        // $39.99 / 12 = 3.3325 -> 3.33
        XCTAssertEqual(
            SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: Decimal(string: "39.99")!),
            Decimal(string: "3.33")!
        )
        // $120 / 12 = 10
        XCTAssertEqual(
            SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: Decimal(120)),
            Decimal(10)
        )
        // $10.02 / 12 = 0.835 -> rounds half-up to 0.84
        XCTAssertEqual(
            SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: Decimal(string: "10.02")!),
            Decimal(string: "0.84")!
        )
        // Non-positive, NaN, and sub-cent annual prices yield nil
        XCTAssertNil(SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: 0))
        XCTAssertNil(SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: Decimal(-12)))
        XCTAssertNil(SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: .nan))
        XCTAssertNil(SavvyPaywallPlan.monthlyEquivalentDecimal(annualPrice: Decimal(string: "0.01")!))
    }

    func testFormattedMonthlyEquivalentUsesProvidedCurrencyFormatStyle() {
        let usd = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        XCTAssertEqual(
            SavvyPaywallPlan.formattedMonthlyEquivalent(
                annualPrice: Decimal(string: "39.99")!,
                formatStyle: usd
            ),
            "$3.33"
        )

        let jpy = Decimal.FormatStyle.Currency(code: "JPY", locale: Locale(identifier: "ja_JP"))
        XCTAssertEqual(
            SavvyPaywallPlan.formattedMonthlyEquivalent(
                annualPrice: Decimal(4800),
                formatStyle: jpy
            ),
            "¥400"
        )

        XCTAssertNil(
            SavvyPaywallPlan.formattedMonthlyEquivalent(annualPrice: 0, formatStyle: usd)
        )
    }

    func testSavingsPercentCalculationRoundingAndEdgeCases() {
        // $39.99 annual vs $6.99/mo ($83.88/yr) -> 52.32% -> 52%
        XCTAssertEqual(
            SavvyPaywallPlan.savingsPercent(
                annualPrice: Decimal(string: "39.99")!,
                monthlyPrice: Decimal(string: "6.99")!
            ),
            52
        )
        // Exact 50%
        XCTAssertEqual(
            SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(60), monthlyPrice: Decimal(10)),
            50
        )
        // Half-up rounding: 60.60 / 120 = 50.5% -> 51%
        XCTAssertEqual(
            SavvyPaywallPlan.savingsPercent(
                annualPrice: Decimal(string: "59.40")!,
                monthlyPrice: Decimal(10)
            ),
            51
        )
        // Equal annualized price (120 == 12 * 10) -> nil
        XCTAssertNil(
            SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(120), monthlyPrice: Decimal(10))
        )
        // Annual more expensive than 12 * monthly -> nil
        XCTAssertNil(
            SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(150), monthlyPrice: Decimal(10))
        )
        // Zero, negative, and NaN inputs -> nil
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: 0, monthlyPrice: Decimal(10)))
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(40), monthlyPrice: 0))
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(-10), monthlyPrice: Decimal(10)))
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(40), monthlyPrice: Decimal(-5)))
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: .nan, monthlyPrice: Decimal(10)))
        XCTAssertNil(SavvyPaywallPlan.savingsPercent(annualPrice: Decimal(40), monthlyPrice: .nan))
        // Sub-0.5% discount that rounds to 0 -> nil
        XCTAssertNil(
            SavvyPaywallPlan.savingsPercent(
                annualPrice: Decimal(string: "119.90")!,
                monthlyPrice: Decimal(10)
            )
        )
        // Discount that rounds to 100% on a paid plan -> nil (never falsely claim 100% off)
        XCTAssertNil(
            SavvyPaywallPlan.savingsPercent(
                annualPrice: Decimal(string: "0.01")!,
                monthlyPrice: Decimal(100)
            )
        )
    }

    func testFreeTrialDaysConversion() {
        XCTAssertEqual(SavvyPaywallPlan.freeTrialDays(periodCount: 3, unit: .day), 3)
        XCTAssertEqual(SavvyPaywallPlan.freeTrialDays(periodCount: 1, unit: .week), 7)
        XCTAssertEqual(SavvyPaywallPlan.freeTrialDays(periodCount: 2, unit: .week), 14)
        XCTAssertEqual(SavvyPaywallPlan.freeTrialDays(periodCount: 1, unit: .month), 30)
        XCTAssertEqual(SavvyPaywallPlan.freeTrialDays(periodCount: 1, unit: .year), 365)
        XCTAssertNil(SavvyPaywallPlan.freeTrialDays(periodCount: 0, unit: .day))
        XCTAssertNil(SavvyPaywallPlan.freeTrialDays(periodCount: -3, unit: .day))
    }

    func testSortAnnualFirstPlacesAnnualBeforeMonthlyAndPreservesRelativeOrder() {
        let monthly = Self.makeMonthlyPlan()
        let annual = Self.makeAnnualPlan()
        let extraMonthly = SavvyPaywallPlan(
            id: "savvy.pro.monthly.alt",
            isAnnual: false,
            displayPrice: "$7.99",
            monthlyEquivalentPrice: nil,
            savingsPercent: nil,
            freeTrialDays: nil,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .month,
            isBestValue: false
        )

        let sorted = SavvyPaywallPlan.sortAnnualFirst([monthly, extraMonthly, annual])
        XCTAssertEqual(sorted.map(\.id), [annual.id, monthly.id, extraMonthly.id])
    }

    func testPlanMakeComputesAnnualMetadataAndOmitsMonthlyEquivalentOnMonthlyPlan() {
        let format = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        let annualPrice = Decimal(string: "39.99")!
        let monthlyPrice = Decimal(string: "6.99")!

        let annual = SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.annual,
            price: annualPrice,
            displayPrice: annualPrice.formatted(format),
            formatStyle: format,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .year,
            freeTrialDays: 3,
            monthlyReferencePrice: monthlyPrice
        )
        let monthly = SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.monthly,
            price: monthlyPrice,
            displayPrice: monthlyPrice.formatted(format),
            formatStyle: format,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .month,
            freeTrialDays: nil,
            monthlyReferencePrice: monthlyPrice
        )

        XCTAssertTrue(annual.isAnnual)
        XCTAssertTrue(annual.isBestValue)
        XCTAssertEqual(annual.displayPrice, "$39.99")
        XCTAssertEqual(annual.monthlyEquivalentPrice, "$3.33")
        XCTAssertEqual(annual.savingsPercent, 52)
        XCTAssertEqual(annual.freeTrialDays, 3)

        XCTAssertFalse(monthly.isAnnual)
        XCTAssertFalse(monthly.isBestValue)
        XCTAssertEqual(monthly.displayPrice, "$6.99")
        XCTAssertNil(monthly.monthlyEquivalentPrice)
        XCTAssertNil(monthly.savingsPercent)
        XCTAssertNil(monthly.freeTrialDays)
    }

    // MARK: - Trigger Copy & Commercial Truth

    @MainActor
    func testTriggerAwareCopyReflectsSavedPlaceLimitAndCommercialTruth() {
        let limit = SAVEProAccessPolicy.freeSavedPlaceLimit
        let limitVM = SavvyPaywallViewModel(
            trigger: .savedPlaceLimit(currentCount: limit),
            client: MockPaywallStoreClient()
        )
        XCTAssertEqual(limitVM.headline(language: .english), "Save every place you love")
        XCTAssertEqual(limitVM.headline(language: .traditionalChinese), "想去的地方，全部存下")
        XCTAssertEqual(
            limitVM.subtitle(language: .english),
            "Your new spot is safely parked in To review. Upgrade to add it to your map."
        )
        XCTAssertEqual(
            limitVM.subtitle(language: .traditionalChinese),
            "新地點已安全暫存在「待確認」，升級即可加進你的地圖。"
        )
        XCTAssertEqual(limitVM.limitBadgeText(language: .english), "\(limit) / \(limit) free places")

        // Fallback to freeSavedPlaceLimit if currentCount is non-positive
        let zeroLimitVM = SavvyPaywallViewModel(
            trigger: .savedPlaceLimit(currentCount: 0),
            client: MockPaywallStoreClient()
        )
        XCTAssertEqual(zeroLimitVM.limitBadgeText(language: .english), "\(limit) / \(limit) free places")
        XCTAssertEqual(
            zeroLimitVM.subtitle(language: .english),
            "Your new spot is safely parked in To review. Upgrade to add it to your map."
        )

        let isolatedSuite = "savvy.paywall.default.onboarding.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: isolatedSuite)!
        defer { isolatedDefaults.removePersistentDomain(forName: isolatedSuite) }

        let onboardingVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(),
            userDefaults: isolatedDefaults
        )
        XCTAssertNil(onboardingVM.limitBadgeText(language: .english))
        XCTAssertTrue(onboardingVM.subtitle(language: .english).contains("\(limit)"))

        let passportVM = SavvyPaywallViewModel(
            trigger: .passport,
            client: MockPaywallStoreClient()
        )
        XCTAssertNil(passportVM.limitBadgeText(language: .english))
        XCTAssertTrue(passportVM.subtitle(language: .english).contains("\(limit)"))
        XCTAssertTrue(passportVM.subtitle(language: .english).contains("\(SAVEProAccessPolicy.freeDailyAILimit)"))

        let aiLimitVM = SavvyPaywallViewModel(
            trigger: .dailyAILimitReached(limit: SAVEProAccessPolicy.freeDailyAILimit),
            client: MockPaywallStoreClient()
        )
        XCTAssertEqual(aiLimitVM.limitBadgeText(language: .english), "10 / 10 daily AI used")
        XCTAssertEqual(aiLimitVM.limitBadgeText(language: .traditionalChinese), "今日 AI 額度 10 / 10")
        XCTAssertTrue(aiLimitVM.subtitle(language: .english).contains("10"))
        XCTAssertTrue(aiLimitVM.subtitle(language: .traditionalChinese).contains("10"))
    }

    @MainActor
    func testPrimaryCTATitleAdaptsToSelectedPlanFreeTrial() async {
        let client = MockPaywallStoreClient(plans: [Self.makeMonthlyPlan(), Self.makeAnnualPlan()])
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.selectedPlanID, SAVEProAccessPolicy.ProductID.annual)
        XCTAssertEqual(viewModel.primaryCTATitle(language: .english), "Start 7-day free trial")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .traditionalChinese), "開始 7 天免費試用")

        viewModel.selectPlan(SAVEProAccessPolicy.ProductID.monthly)
        XCTAssertEqual(viewModel.selectedPlanID, SAVEProAccessPolicy.ProductID.monthly)
        XCTAssertEqual(viewModel.primaryCTATitle(language: .english), "Continue · $6.99/mo")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .traditionalChinese), "繼續 · $6.99/月")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .simplifiedChinese), "继续 · $6.99/月")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .japanese), "続ける · $6.99/月")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .korean), "계속하기 · $6.99/월")
    }

    // MARK: - ViewModel State Machine Transitions

    @MainActor
    func testLoadSortsAnnualFirstAndPreselectsAnnual() async {
        let monthly = Self.makeMonthlyPlan()
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(plans: [monthly, annual])
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        XCTAssertEqual(viewModel.state, .loading)
        await viewModel.load()

        XCTAssertEqual(
            viewModel.state,
            .loaded(plans: [annual, monthly], selectedPlanID: annual.id)
        )
        XCTAssertFalse(viewModel.isDismissDisabled)
    }

    @MainActor
    func testLoadFallsBackToMonthlyWhenAnnualMissing() async {
        let monthly = Self.makeMonthlyPlan()
        let client = MockPaywallStoreClient(plans: [monthly])
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded(plans: [monthly], selectedPlanID: monthly.id))
    }

    @MainActor
    func testLoadTransitionsToUnavailableOnErrorOrEmptyPlansAndRecoversOnRetry() async {
        let client = MockPaywallStoreClient(
            loadError: SavvyPaywallLoadError.storeUnavailable("Network offline")
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .unavailable("Network offline"))

        // Empty plans also yield .unavailable
        client.loadError = nil
        client.plans = []
        await viewModel.retry()
        XCTAssertEqual(viewModel.state, .unavailable("Plans are unavailable right now."))

        // Successful retry transitions back to .loaded
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        client.plans = [monthly, annual]
        await viewModel.retry()
        XCTAssertEqual(
            viewModel.state,
            .loaded(plans: [annual, monthly], selectedPlanID: annual.id)
        )
        XCTAssertEqual(client.loadCalls, 3)
    }

    @MainActor
    func testAlreadyProUserImmediatelyResolvesToPurchasedWithoutLoadingPlans() async {
        let client = MockPaywallStoreClient(currentTier: .pro, plans: [Self.makeAnnualPlan()])
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .purchased)
        XCTAssertEqual(client.loadCalls, 0)
        XCTAssertFalse(viewModel.isDismissDisabled)
    }

    @MainActor
    func testSelectPlanIgnoresUnknownIDAndClearsStaleStatusBanner() async {
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        let client = MockPaywallStoreClient(
            plans: [annual, monthly],
            purchaseOutcome: .failed("Card declined")
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        _ = await viewModel.purchaseSelected()
        XCTAssertEqual(viewModel.statusBanner?.kind, .error)

        // Unknown plan ID is ignored and preserves current state & banner
        viewModel.selectPlan("savvy.pro.nonexistent")
        XCTAssertEqual(viewModel.selectedPlanID, annual.id)
        XCTAssertEqual(viewModel.statusBanner?.kind, .error)

        // Valid switch clears stale purchase error banner
        viewModel.selectPlan(monthly.id)
        XCTAssertEqual(viewModel.selectedPlanID, monthly.id)
        XCTAssertNil(viewModel.statusBanner)
    }

    @MainActor
    func testPurchaseSuccessLocksDismissWhilePurchasingThenEntersPurchased() async {
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        let client = MockPaywallStoreClient(plans: [annual, monthly], purchaseOutcome: .success)

        var observedPurchasingState = false
        var observedDismissDisabled = false
        var purchasedProductID: String?

        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)
        await viewModel.load()

        client.onPurchaseStarted = { productID in
            purchasedProductID = productID
            observedPurchasingState = viewModel.isPurchasing
            observedDismissDisabled = viewModel.isDismissDisabled
        }

        let succeeded = await viewModel.purchaseSelected()

        XCTAssertTrue(succeeded)
        XCTAssertEqual(purchasedProductID, annual.id)
        XCTAssertTrue(observedPurchasingState, "ViewModel must be in .purchasing during StoreKit purchase")
        XCTAssertTrue(observedDismissDisabled, "Dismiss must be disabled while purchasing")
        XCTAssertEqual(viewModel.state, .purchased)
        XCTAssertFalse(viewModel.isDismissDisabled)
        XCTAssertNil(viewModel.statusBanner)
    }

    @MainActor
    func testPurchaseUserCancelledReturnsToLoadedWithoutBanner() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(plans: [annual], purchaseOutcome: .userCancelled)
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        let succeeded = await viewModel.purchaseSelected()

        XCTAssertFalse(succeeded)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))
        XCTAssertNil(viewModel.statusBanner)
        XCTAssertFalse(viewModel.isDismissDisabled)
    }

    @MainActor
    func testPurchasePendingReturnsToLoadedWithInfoBannerAndNeverGrantsPro() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(plans: [annual], purchaseOutcome: .pending)
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        let succeeded = await viewModel.purchaseSelected()

        XCTAssertFalse(succeeded)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))
        XCTAssertEqual(viewModel.statusBanner?.kind, .info)
        XCTAssertFalse(viewModel.isDismissDisabled)
    }

    @MainActor
    func testPurchaseFailedReturnsToLoadedWithErrorBannerAndNeverGrantsPro() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(
            plans: [annual],
            purchaseOutcome: .failed("Apple could not verify this purchase.")
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        let succeeded = await viewModel.purchaseSelected()

        XCTAssertFalse(succeeded)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))
        XCTAssertEqual(viewModel.statusBanner?.kind, .error)
        XCTAssertEqual(
            viewModel.statusBanner?.localized(for: .english),
            "Apple could not verify this purchase."
        )
        XCTAssertFalse(viewModel.isDismissDisabled)
    }

    @MainActor
    func testPurchaseUnavailableFlagShowsWarningBannerWithoutCallingStoreKit() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(
            isPurchasingAvailable: false,
            plans: [annual],
            purchaseOutcome: .success
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        let succeeded = await viewModel.purchaseSelected()

        XCTAssertFalse(succeeded)
        XCTAssertEqual(client.purchaseCalls, 0)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))
        XCTAssertEqual(viewModel.statusBanner?.kind, .warning)
    }

    @MainActor
    func testPurchaseUnavailableOutcomeFromStoreRevertsToLoadedWithWarningBanner() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(
            isPurchasingAvailable: true,
            plans: [annual],
            purchaseOutcome: .unavailable
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        let succeeded = await viewModel.purchaseSelected()

        XCTAssertFalse(succeeded)
        XCTAssertEqual(client.purchaseCalls, 1)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))
        XCTAssertEqual(viewModel.statusBanner?.kind, .warning)
    }

    // MARK: - Restore Flow

    @MainActor
    func testRestorePurchasesFlowsAcrossOutcomesAndStates() async {
        let annual = Self.makeAnnualPlan()
        let client = MockPaywallStoreClient(
            plans: [annual],
            restoreOutcome: .failed("No active Savvy Pro subscription was found.")
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)
        await viewModel.load()

        let failedRestore = await viewModel.restorePurchases()
        XCTAssertFalse(failedRestore)
        XCTAssertFalse(viewModel.isRestoring)
        XCTAssertEqual(viewModel.statusBanner?.kind, .error)
        XCTAssertEqual(viewModel.state, .loaded(plans: [annual], selectedPlanID: annual.id))

        client.restoreOutcome = .unavailable
        let unavailableRestore = await viewModel.restorePurchases()
        XCTAssertFalse(unavailableRestore)
        XCTAssertEqual(viewModel.statusBanner?.kind, .info)

        client.restoreOutcome = .success
        let succeededRestore = await viewModel.restorePurchases()
        XCTAssertTrue(succeededRestore)
        XCTAssertFalse(viewModel.isRestoring)
        XCTAssertEqual(viewModel.state, .purchased)
        XCTAssertNil(viewModel.statusBanner)
    }

    @MainActor
    func testRestoreWhenPurchasingUnavailableShowsInfoBannerWithoutCallingStore() async {
        let client = MockPaywallStoreClient(
            isPurchasingAvailable: false,
            plans: [Self.makeAnnualPlan()],
            restoreOutcome: .success
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)
        await viewModel.load()

        let restored = await viewModel.restorePurchases()
        XCTAssertFalse(restored)
        XCTAssertEqual(client.restoreCalls, 0)
        XCTAssertEqual(viewModel.statusBanner?.kind, .info)
        XCTAssertNotEqual(viewModel.state, .purchased)
    }

    @MainActor
    func testRestoreWorksEvenFromUnavailableProductLoadState() async {
        let client = MockPaywallStoreClient(
            loadError: SavvyPaywallLoadError.storeUnavailable("Store offline"),
            restoreOutcome: .success
        )
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .unavailable("Store offline"))

        let restored = await viewModel.restorePurchases()
        XCTAssertTrue(restored)
        XCTAssertEqual(viewModel.state, .purchased)
    }

    // MARK: - Preview State & Preview Client

    @MainActor
    func testPresetPreviewStateIsNotOverwrittenByLoadIfNeeded() async {
        let client = MockPaywallStoreClient(plans: [Self.makeAnnualPlan()])
        let viewModel = SavvyPaywallViewModel(
            trigger: .passport,
            client: client,
            previewState: .unavailable("Preview offline")
        )

        await viewModel.loadIfNeeded()
        XCTAssertEqual(viewModel.state, .unavailable("Preview offline"))
        XCTAssertEqual(client.loadCalls, 0)
    }

#if DEBUG
    @MainActor
    func testPreviewClientCoversLoadedUnavailableAndPurchasedDeterministically() async {
        let loadedVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: SavvyPaywallPreviewClient.loaded
        )
        await loadedVM.loadIfNeeded()
        XCTAssertEqual(loadedVM.plans.count, 2)
        XCTAssertEqual(loadedVM.selectedPlanID, SAVEProAccessPolicy.ProductID.annual)
        XCTAssertEqual(loadedVM.selectedPlan?.savingsPercent, 52)
        XCTAssertEqual(loadedVM.selectedPlan?.freeTrialDays, 7)

        let unavailableVM = SavvyPaywallViewModel(
            trigger: .passport,
            client: SavvyPaywallPreviewClient.unavailable
        )
        await unavailableVM.loadIfNeeded()
        if case .unavailable = unavailableVM.state {
            // Expected
        } else {
            XCTFail("Expected .unavailable state, got \(unavailableVM.state)")
        }

        let purchasedVM = SavvyPaywallViewModel(
            trigger: .passport,
            client: SavvyPaywallPreviewClient.purchased
        )
        await purchasedVM.loadIfNeeded()
        XCTAssertEqual(purchasedVM.state, .purchased)
    }
#endif

    // MARK: - Current Brand Design System & Commercial Truth Guards

    func testPaywallUsesAdaptiveSaveBrandUIWithoutLegacyInkOrHardcodedPrices() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let iosRoot = testFileURL
            .deletingLastPathComponent() // SAVETests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ios
        let paywallDir = iosRoot.appendingPathComponent("SAV-E/Views/Paywall", isDirectory: true)

        let viewSource = try String(
            contentsOf: paywallDir.appendingPathComponent("SavvyPaywallView.swift"),
            encoding: .utf8
        )
        let componentsSource = try String(
            contentsOf: paywallDir.appendingPathComponent("SavvyPaywallComponents.swift"),
            encoding: .utf8
        )
        let modelsSource = try String(
            contentsOf: paywallDir.appendingPathComponent("SavvyPaywallModels.swift"),
            encoding: .utf8
        )
        let combined = [viewSource, componentsSource, modelsSource].joined(separator: "\n")

        // Must use Pure Edits Monochrome Light tokens (#FFFFFF canvas, #111111 ink/CTA, #FF4D6D rose-coral accent)
        XCTAssertTrue(viewSource.contains("Color.white"))
        XCTAssertTrue(viewSource.contains("Color(hex: \"111111\")"))
        XCTAssertTrue(viewSource.contains(".preferredColorScheme(.light)"))
        XCTAssertTrue(componentsSource.contains("Color(hex: \"FF4D6D\")"))
        XCTAssertTrue(componentsSource.contains("Color(hex: \"F2F2F5\")"))

        // Must never reference retired Ink Notebook / Atlas / Doodle tokens
        for forbidden in [
            "SaveInkPalette",
            "SaveInkType",
            "SaveInkRough",
            "SaveInkStampMark",
            "SaveInkSeed",
            "SaveAtlasPalette",
            "SaveAtlasType",
            "SaveDoodle"
        ] {
            XCTAssertFalse(
                combined.contains(forbidden),
                "Paywall source must not reference retired token: \(forbidden)"
            )
        }

        // Commercial truth: zero hardcoded storefront prices (prices must always come from StoreKit)
        for forbiddenCopy in ["$6.99", "$39.99"] {
            XCTAssertFalse(
                combined.localizedCaseInsensitiveContains(forbiddenCopy),
                "Paywall source must not contain hardcoded storefront price: \(forbiddenCopy)"
            )
        }
        // Build 243: Paywall highlights 100 free places + 10/day Savvy AI + Screenshot & Share-as-Prompt
        XCTAssertTrue(componentsSource.contains("SAVEProAccessPolicy.freeSavedPlaceLimit"))
        XCTAssertTrue(componentsSource.contains("SAVEProAccessPolicy.freeDailyAILimit"))

        // Required accessibility identifiers stay wired
        for identifier in [
            "savvyPaywall.root",
            "savvyPaywall.close",
            "savvyPaywall.loading",
            "savvyPaywall.cta",
            "savvyPaywall.continueFree",
            "savvyPaywall.purchasedDone",
            "savvyPaywall.retry",
            "savvyPaywall.legal",
            "savvyPaywall.restore",
            "savvyPaywall.trialTimeline",
            "savvyPaywall.trialReminderToggle"
        ] {
            XCTAssertTrue(
                combined.contains(identifier),
                "Paywall must expose accessibility identifier: \(identifier)"
            )
        }

        // P0/P1 invariants: StoreKit 2 intro eligibility, sticky dock, numericText transition, no dead dark branches
        XCTAssertTrue(modelsSource.contains("isEligibleForIntroOffer"))
        XCTAssertTrue(viewSource.contains(".safeAreaInset(edge: .bottom"))
        XCTAssertTrue(viewSource.contains(".contentTransition(.numericText())"))
        XCTAssertTrue(componentsSource.contains(".contentTransition(.numericText())"))
        XCTAssertFalse(viewSource.contains("colorScheme == .dark"))
        XCTAssertFalse(componentsSource.contains("colorScheme == .dark"))

        // v2 Full-Bleed Editorial invariants: real photography hero, zero dark-navy banner or comparison table
        XCTAssertTrue(componentsSource.contains("OnboardingNightCafe"))
        XCTAssertTrue(componentsSource.contains("BundledVenuePhotos"))
        XCTAssertTrue(viewSource.contains("SavvyPaywallEditorialHero"))
        XCTAssertTrue(viewSource.contains("SavvyPaywallPlanTile"))
        for bannedV1 in ["galleryNight", "tierComparisonStrip", "SavvyPaywallValueCard", "SavvyPaywallHeroVignette"] {
            XCTAssertFalse(
                combined.contains(bannedV1),
                "Paywall v2 must not keep v1 SaaS template construct: \(bannedV1)"
            )
        }
    }

    @MainActor
    func testRenewalDisclosureIncludesTrialAndBillingPeriodInBothLanguages() {
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()

        let annualEN = SavvyPaywallRenewalCopy.disclosure(for: annual, language: .english)
        XCTAssertTrue(annualEN.contains("7 days"))
        XCTAssertTrue(annualEN.contains(annual.displayPrice))
        XCTAssertTrue(annualEN.contains("Auto-renews"))
        XCTAssertTrue(annualEN.contains("Payment is charged to your Apple Account."))

        let annualZH = SavvyPaywallRenewalCopy.disclosure(for: annual, language: .traditionalChinese)
        XCTAssertTrue(annualZH.contains("7 天"))
        XCTAssertTrue(annualZH.contains(annual.displayPrice))
        XCTAssertTrue(annualZH.contains("款項將向你的 Apple 帳號收取。"))

        let monthlyEN = SavvyPaywallRenewalCopy.disclosure(for: monthly, language: .english)
        XCTAssertFalse(monthlyEN.contains("Free for"))
        XCTAssertTrue(monthlyEN.contains(monthly.displayPrice))
        XCTAssertTrue(monthlyEN.contains("month"))
        XCTAssertTrue(monthlyEN.contains("Payment is charged to your Apple Account."))

        let expectedAppleChargeTokens: [AppLanguage: String] = [
            .english: "Payment is charged to your Apple Account.",
            .traditionalChinese: "款項將向你的 Apple 帳號收取。",
            .simplifiedChinese: "款项将向你的 Apple 账号收取。",
            .japanese: "料金は Apple Account に請求されます。",
            .korean: "결제는 Apple 계정으로 청구됩니다."
        ]

        for language in AppLanguage.allCases {
            let expectedChargeToken = expectedAppleChargeTokens[language]!
            let annualText = SavvyPaywallRenewalCopy.disclosure(for: annual, language: language)
            XCTAssertTrue(annualText.contains(annual.displayPrice), "Annual disclosure missing price for \(language)")
            XCTAssertTrue(annualText.contains(expectedChargeToken), "Annual disclosure missing Apple Account charge disclosure for \(language): \(annualText)")

            let monthlyText = SavvyPaywallRenewalCopy.disclosure(for: monthly, language: language)
            XCTAssertTrue(monthlyText.contains(monthly.displayPrice), "Monthly disclosure missing price for \(language)")
            XCTAssertTrue(monthlyText.contains(expectedChargeToken), "Monthly disclosure missing Apple Account charge disclosure for \(language): \(monthlyText)")

            if language != .english {
                XCTAssertNotEqual(annualText, annualEN, "Annual disclosure must be localized for \(language)")
                XCTAssertNotEqual(monthlyText, monthlyEN, "Monthly disclosure must be localized for \(language)")

                let nodes = SavvyPaywallRenewalCopy.trialTimelineNodes(
                    for: annual,
                    reminderEnabled: true,
                    language: language
                )
                let enNodes = SavvyPaywallRenewalCopy.trialTimelineNodes(
                    for: annual,
                    reminderEnabled: true,
                    language: .english
                )
                XCTAssertEqual(nodes.count, 3)
                XCTAssertNotEqual(nodes.map(\.detail), enNodes.map(\.detail))
            }
        }

        // Guideline 3.1.2: both trial (across durations) and non-trial disclosures must state
        // the 24-hour cancellation window in all 5 locales.
        let expectedTrial24hTokens: [AppLanguage: String] = [
            .english: "24 hours",
            .traditionalChinese: "24 小時",
            .simplifiedChinese: "24 小时",
            .japanese: "24時間",
            .korean: "24시간",
        ]
        let expectedNonTrial24hTokens: [AppLanguage: String] = [
            .english: "24h",
            .traditionalChinese: "24 小時",
            .simplifiedChinese: "24 小时",
            .japanese: "24時間",
            .korean: "24시간",
        ]
        let format = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        for trialDays in [1, 3, 7, 14] {
            let trialPlan = SavvyPaywallPlan.make(
                id: SAVEProAccessPolicy.ProductID.annual,
                price: Decimal(string: "39.99")!,
                displayPrice: Decimal(string: "39.99")!.formatted(format),
                formatStyle: format,
                renewalPeriodCount: 1,
                renewalPeriodUnit: .year,
                freeTrialDays: trialDays,
                monthlyReferencePrice: Decimal(string: "6.99")!
            )
            for (language, token) in expectedTrial24hTokens {
                let disclosure = SavvyPaywallRenewalCopy.disclosure(for: trialPlan, language: language)
                XCTAssertTrue(
                    disclosure.contains(token),
                    "\(trialDays)d trial disclosure must mention 24h cancellation window (\(token)) for \(language); got: \(disclosure)"
                )
                XCTAssertTrue(disclosure.contains(trialPlan.displayPrice))
            }
        }
        for zeroOrNilTrial in [nil, 0] as [Int?] {
            let directPlan = SavvyPaywallPlan.make(
                id: SAVEProAccessPolicy.ProductID.monthly,
                price: Decimal(string: "6.99")!,
                displayPrice: Decimal(string: "6.99")!.formatted(format),
                formatStyle: format,
                renewalPeriodCount: 1,
                renewalPeriodUnit: .month,
                freeTrialDays: zeroOrNilTrial,
                monthlyReferencePrice: Decimal(string: "6.99")!
            )
            for (language, token) in expectedNonTrial24hTokens {
                let disclosure = SavvyPaywallRenewalCopy.disclosure(for: directPlan, language: language)
                XCTAssertTrue(
                    disclosure.contains(token),
                    "Non-trial disclosure must mention 24h cancellation window (\(token)) for \(language); got: \(disclosure)"
                )
                XCTAssertTrue(disclosure.contains(directPlan.displayPrice))
            }
        }
    }

    func testLegalURLsAndLocaleSyncQueryParameters() throws {
        XCTAssertEqual(SAVEProAccessPolicy.Legal.termsURL, "https://savvy.jeezlabs.io/terms")
        XCTAssertEqual(SAVEProAccessPolicy.Legal.privacyURL, "https://savvy.jeezlabs.io/privacy")
        XCTAssertEqual(SAVEProAccessPolicy.Legal.supportURL, "https://savvy.jeezlabs.io/support")
        XCTAssertEqual(
            SAVEProAccessPolicy.Legal.appleStandardEULAURL,
            "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
        )

        for language in AppLanguage.allCases {
            let expected = language.rawValue
            XCTAssertEqual(
                SAVEProAccessPolicy.Legal.termsURL(languageCode: expected)?.absoluteString,
                "https://savvy.jeezlabs.io/terms?lang=\(expected)"
            )
            XCTAssertEqual(
                SAVEProAccessPolicy.Legal.privacyURL(languageCode: expected)?.absoluteString,
                "https://savvy.jeezlabs.io/privacy?lang=\(expected)"
            )
            XCTAssertEqual(
                SAVEProAccessPolicy.Legal.supportURL(languageCode: expected)?.absoluteString,
                "https://savvy.jeezlabs.io/support?lang=\(expected)"
            )
        }

        // Table-driven normalization boundary matrix (mixed case, underscores, aliases, whitespace, invalid inputs).
        let normalizationCases: [(String?, String?)] = [
            ("zh-Hant", "zh-Hant"),
            ("  zh-Hant  ", "zh-Hant"),
            ("zh-TW", "zh-Hant"),
            ("zh_HK", "zh-Hant"),
            ("zh-MO", "zh-Hant"),
            ("zh-Hant-TW", "zh-Hant"),
            ("zh-Hans", "zh-Hans"),
            ("zh_CN", "zh-Hans"),
            ("zh-SG", "zh-Hans"),
            ("zh", "zh-Hans"),
            ("en", "en"),
            ("en_US", "en"),
            ("EN-gb", "en"),
            ("ja", "ja"),
            ("ja-JP", "ja"),
            ("jp", "ja"),
            ("ko", "ko"),
            ("ko_KR", "ko"),
            ("kr", "ko"),
            (nil, nil),
            ("", nil),
            ("   ", nil),
            ("fr-FR", nil),
            ("en<script>", nil),
        ]
        for (raw, expected) in normalizationCases {
            XCTAssertEqual(
                SAVEProAccessPolicy.Legal.canonicalWebLanguageCode(for: raw),
                expected,
                "Unexpected canonical code for \(String(describing: raw))"
            )
        }

        // Preserve existing query params + fragments, replace case-insensitive duplicate `lang`, and remain idempotent.
        let withParams = try XCTUnwrap(
            SAVEProAccessPolicy.Legal.localizedURL(
                "https://savvy.jeezlabs.io/privacy?ref=ios&LANG=en#deletion",
                languageCode: "zh-TW"
            )
        )
        XCTAssertEqual(withParams.absoluteString, "https://savvy.jeezlabs.io/privacy?ref=ios&lang=zh-Hant#deletion")
        let idempotent = SAVEProAccessPolicy.Legal.localizedURL(withParams.absoluteString, languageCode: "zh-Hant")
        XCTAssertEqual(idempotent, withParams)

        // Unknown/nil language preserves base URL without dangling `?`.
        XCTAssertEqual(
            SAVEProAccessPolicy.Legal.privacyURL(languageCode: nil)?.absoluteString,
            "https://savvy.jeezlabs.io/privacy"
        )
        XCTAssertEqual(
            SAVEProAccessPolicy.Legal.privacyURL(languageCode: "fr")?.absoluteString,
            "https://savvy.jeezlabs.io/privacy"
        )

        // Reject empty, relative, or non-HTTP(S) base URLs.
        for invalidBase in ["", "   ", "/privacy", "javascript:alert(1)", "file:///etc/passwd"] {
            XCTAssertNil(
                SAVEProAccessPolicy.Legal.localizedURL(invalidBase, languageCode: "en"),
                "Invalid base URL must return nil: \(invalidBase)"
            )
        }
    }

    func testPrivacyInfoManifestsDeclareAnalyticsPhotosAndAudio() throws {
        let iosRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let mainManifestURL = iosRoot.appendingPathComponent("SAV-E/Resources/PrivacyInfo.xcprivacy")
        let mainData = try Data(contentsOf: mainManifestURL)
        let mainPlist = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: mainData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(mainPlist["NSPrivacyTracking"] as? Bool, false)
        let mainTypes = try XCTUnwrap(mainPlist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let mainByType = Dictionary(
            uniqueKeysWithValues: mainTypes.compactMap { entry -> (String, [String: Any])? in
                guard let name = entry["NSPrivacyCollectedDataType"] as? String else { return nil }
                return (name, entry)
            }
        )

        let expectedMainManifestTable: [(type: String, linked: Bool, purposes: [String])] = [
            ("NSPrivacyCollectedDataTypeEmailAddress", true, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
            ("NSPrivacyCollectedDataTypeUserID", true, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
            ("NSPrivacyCollectedDataTypePreciseLocation", true, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
            ("NSPrivacyCollectedDataTypeOtherUserContent", true, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
            // Uploaded place-post photos are stored in friend_restaurant_ratings.photo_data
            // alongside the authenticated user_id, so Apple's privacy manifest requires Linked = true.
            ("NSPrivacyCollectedDataTypePhotosorVideos", true, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
            ("NSPrivacyCollectedDataTypeProductInteraction", false, ["NSPrivacyCollectedDataTypePurposeAnalytics"]),
            ("NSPrivacyCollectedDataTypeAudioData", false, ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]),
        ]
        XCTAssertEqual(
            Set(mainByType.keys),
            Set(expectedMainManifestTable.map(\.type)),
            "Main app PrivacyInfo.xcprivacy collected data types must stay in sync with expected manifest table"
        )
        for expected in expectedMainManifestTable {
            let entry = try XCTUnwrap(mainByType[expected.type], "Missing \(expected.type) in main PrivacyInfo.xcprivacy")
            XCTAssertEqual(
                entry["NSPrivacyCollectedDataTypeLinked"] as? Bool,
                expected.linked,
                "\(expected.type) Linked flag mismatch"
            )
            XCTAssertEqual(
                entry["NSPrivacyCollectedDataTypeTracking"] as? Bool,
                false,
                "\(expected.type) must never track"
            )
            XCTAssertEqual(
                entry["NSPrivacyCollectedDataTypePurposes"] as? [String],
                expected.purposes,
                "\(expected.type) purposes mismatch"
            )
        }

        let shareManifestURL = iosRoot.appendingPathComponent("SAV-EShareExtension/PrivacyInfo.xcprivacy")
        let shareData = try Data(contentsOf: shareManifestURL)
        let sharePlist = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: shareData, format: nil) as? [String: Any]
        )
        let shareTypes = try XCTUnwrap(sharePlist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertTrue(
            shareTypes.contains { ($0["NSPrivacyCollectedDataType"] as? String) == "NSPrivacyCollectedDataTypePhotosorVideos" },
            "SAV-EShareExtension PrivacyInfo.xcprivacy must declare PhotosorVideos for shared screenshots"
        )
    }

    @MainActor
    func testTrialTimelineNodesReflectReminderToggleAndHideWhenIneligibleAcrossLocales() {
        let annual = Self.makeAnnualPlan()
        let ineligibleAnnual = Self.makeAnnualPlan(isEligibleForIntroOffer: false)
        let monthly = Self.makeMonthlyPlan()

        // Ineligible annual and monthly plans must produce zero timeline nodes.
        for language in AppLanguage.allCases {
            XCTAssertTrue(
                SavvyPaywallRenewalCopy.trialTimelineNodes(
                    for: ineligibleAnnual,
                    reminderEnabled: true,
                    language: language
                ).isEmpty
            )
            XCTAssertTrue(
                SavvyPaywallRenewalCopy.trialTimelineNodes(
                    for: monthly,
                    reminderEnabled: true,
                    language: language
                ).isEmpty
            )
        }

        // When toggle is ON: 3 nodes with bell.badge.fill on Day 5 and $0 today + $39.99/yr renewal.
        let nodesOnEN = SavvyPaywallRenewalCopy.trialTimelineNodes(
            for: annual,
            reminderEnabled: true,
            language: .english
        )
        XCTAssertEqual(nodesOnEN.count, 3)
        XCTAssertEqual(nodesOnEN[0].dayLabel, "Today")
        XCTAssertEqual(nodesOnEN[0].detail, "Full access ($0 today)")
        XCTAssertEqual(nodesOnEN[1].dayLabel, "Day 5")
        XCTAssertEqual(nodesOnEN[1].symbol, "bell.badge.fill")
        XCTAssertEqual(nodesOnEN[1].detail, "Trial reminder")
        XCTAssertEqual(nodesOnEN[2].dayLabel, "Day 7")
        XCTAssertEqual(nodesOnEN[2].detail, "Renews at $39.99/yr · Cancel anytime")

        // When toggle is OFF: icon switches to calendar.badge.checkmark and NO reminder promise appears in any locale.
        let forbiddenReminderTokens = ["remind", "提醒", "リマインダー", "リマインド", "알림"]
        for language in AppLanguage.allCases {
            let nodesOn = SavvyPaywallRenewalCopy.trialTimelineNodes(
                for: annual,
                reminderEnabled: true,
                language: language
            )
            let nodesOff = SavvyPaywallRenewalCopy.trialTimelineNodes(
                for: annual,
                reminderEnabled: false,
                language: language
            )
            XCTAssertEqual(nodesOn.count, 3)
            XCTAssertEqual(nodesOff.count, 3)
            XCTAssertEqual(nodesOn[1].symbol, "bell.badge.fill")
            XCTAssertEqual(nodesOff[1].symbol, "calendar.badge.checkmark")
            XCTAssertTrue(nodesOn[2].detail.contains(annual.displayPrice))
            for token in forbiddenReminderTokens {
                XCTAssertFalse(
                    nodesOff[1].detail.localizedCaseInsensitiveContains(token),
                    "Timeline Day-5 node must not promise a reminder when toggled OFF (\(token)) in \(language): \(nodesOff[1].detail)"
                )
            }
        }
    }

    @MainActor
    func testBillingReassuranceCopyIsLocalizedAndHonestAcrossAllFiveLanguages() {
        let noPaymentEN = SavvyPaywallRenewalCopy.noPaymentDueCopy(language: .english)
        let directEN = SavvyPaywallRenewalCopy.directBillingReassurance(language: .english)
        XCTAssertEqual(noPaymentEN, "No payment due now")
        XCTAssertTrue(directEN.localizedCaseInsensitiveContains("cancel anytime"))
        XCTAssertTrue(directEN.localizedCaseInsensitiveContains("apple settings"))

        for language in AppLanguage.allCases {
            let noPayment = SavvyPaywallRenewalCopy.noPaymentDueCopy(language: language)
            let direct = SavvyPaywallRenewalCopy.directBillingReassurance(language: language)
            XCTAssertFalse(noPayment.isEmpty)
            XCTAssertFalse(direct.isEmpty)
            if language != .english {
                XCTAssertNotEqual(noPayment, noPaymentEN, "No-payment copy must be localized for \(language)")
                XCTAssertNotEqual(direct, directEN, "Direct billing reassurance must be localized for \(language)")
            }
        }
    }

    // MARK: - P0 Intro Offer Eligibility, Day-5 Local Notification & Backlog Personalization

    @MainActor
    func testIntroOfferIneligibilityStripsTrialAcrossPlansAndViewModel() async {
        let format = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        let annualPrice = Decimal(string: "39.99")!
        let monthlyPrice = Decimal(string: "6.99")!

        // Property check across multiple trial durations: ineligible always resolves to nil.
        for rawDays in [1, 3, 7, 14, 30] {
            XCTAssertEqual(
                SavvyPaywallPlan.resolvedFreeTrialDays(introOfferDays: rawDays, isEligibleForIntroOffer: true),
                rawDays
            )
            XCTAssertNil(
                SavvyPaywallPlan.resolvedFreeTrialDays(introOfferDays: rawDays, isEligibleForIntroOffer: false)
            )

            let ineligiblePlan = SavvyPaywallPlan.make(
                id: SAVEProAccessPolicy.ProductID.annual,
                price: annualPrice,
                displayPrice: annualPrice.formatted(format),
                formatStyle: format,
                renewalPeriodCount: 1,
                renewalPeriodUnit: .year,
                freeTrialDays: rawDays,
                isEligibleForIntroOffer: false,
                monthlyReferencePrice: monthlyPrice
            )
            XCTAssertNil(ineligiblePlan.freeTrialDays)
            XCTAssertEqual(ineligiblePlan.savingsPercent, 52)
            XCTAssertEqual(ineligiblePlan.monthlyEquivalentPrice, "$3.33")
        }

        let ineligibleAnnual = Self.makeAnnualPlan(isEligibleForIntroOffer: false)
        let monthly = Self.makeMonthlyPlan()
        let client = MockPaywallStoreClient(plans: [monthly, ineligibleAnnual])
        let viewModel = SavvyPaywallViewModel(trigger: .passport, client: client)

        await viewModel.load()
        XCTAssertEqual(viewModel.selectedPlanID, ineligibleAnnual.id)
        XCTAssertFalse(viewModel.isSelectedPlanTrialEligible)
        XCTAssertNil(viewModel.activeTrialDays)
        XCTAssertEqual(viewModel.primaryCTATitle(language: .english), "Continue · $39.99/yr")
        XCTAssertEqual(viewModel.primaryCTATitle(language: .traditionalChinese), "繼續 · $39.99/年")
        XCTAssertFalse(viewModel.primaryCTATitle(language: .english).localizedCaseInsensitiveContains("trial"))

        viewModel.selectPlan(monthly.id)
        XCTAssertFalse(viewModel.isSelectedPlanTrialEligible)
        XCTAssertEqual(viewModel.primaryCTATitle(language: .english), "Continue · $6.99/mo")
    }

    @MainActor
    func testDay5TrialReminderSchedulesOnEligiblePurchaseAndCancelsOtherwise() async throws {
        // 1. Pure notification request factory invariants across all 5 locales.
        XCTAssertEqual(SavvyTrialReminderScheduler.reminderIdentifier, "savvy.trial.day5.reminder")
        XCTAssertEqual(SavvyTrialReminderScheduler.reminderOffsetSeconds(for: 7), 5 * 86_400)
        XCTAssertNil(SavvyTrialReminderScheduler.reminderOffsetSeconds(for: 0))
        XCTAssertNil(SavvyTrialReminderScheduler.reminderOffsetSeconds(for: -7))
        XCTAssertNil(SavvyTrialReminderScheduler.makeNotificationRequest(trialDays: 0, language: .english))

        for language in AppLanguage.allCases {
            let request = try XCTUnwrap(
                SavvyTrialReminderScheduler.makeNotificationRequest(trialDays: 7, language: language)
            )
            XCTAssertEqual(request.identifier, "savvy.trial.day5.reminder")
            let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
            XCTAssertEqual(trigger.timeInterval, 5 * 86_400, accuracy: 0.01)
            XCTAssertFalse(trigger.repeats)
            XCTAssertFalse(request.content.title.isEmpty)
            XCTAssertFalse(request.content.body.isEmpty)
            XCTAssertTrue(request.content.body.contains("2"), "Body should state 2 days remaining in \(language)")
        }

        // 2. Toggle ON + trial-eligible Annual + .success -> schedules Day-5 reminder with active language.
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        let schedulerOn = MockTrialReminderScheduler()
        let vmOn = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual, monthly], purchaseOutcome: .success),
            reminderScheduler: schedulerOn
        )
        await vmOn.load()
        XCTAssertTrue(vmOn.isTrialReminderEnabled, "Day-5 reminder toggle must default ON")
        let boughtTrial = await vmOn.purchaseSelected(language: .traditionalChinese)
        XCTAssertTrue(boughtTrial)
        XCTAssertEqual(schedulerOn.scheduledCalls.count, 1)
        XCTAssertEqual(schedulerOn.scheduledCalls.first?.trialDays, 7)
        XCTAssertEqual(schedulerOn.scheduledCalls.first?.language, .traditionalChinese)
        XCTAssertEqual(schedulerOn.cancelCalls, 0)

        // 3. Toggle OFF + trial-eligible Annual + .success -> cancels pending, never schedules.
        let schedulerOff = MockTrialReminderScheduler()
        let vmOff = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual, monthly], purchaseOutcome: .success),
            reminderScheduler: schedulerOff
        )
        await vmOff.load()
        await vmOff.handleTrialReminderToggleChanged(false)
        XCTAssertFalse(vmOff.isTrialReminderEnabled)
        XCTAssertEqual(schedulerOff.cancelCalls, 1)
        let boughtNoReminder = await vmOff.purchaseSelected(language: .english)
        XCTAssertTrue(boughtNoReminder)
        XCTAssertTrue(schedulerOff.scheduledCalls.isEmpty)
        XCTAssertEqual(schedulerOff.cancelCalls, 2)

        // 4. Monthly (non-trial) + toggle ON + .success -> cancels pending, never schedules.
        let schedulerMonthly = MockTrialReminderScheduler()
        let vmMonthly = SavvyPaywallViewModel(
            trigger: .passport,
            client: MockPaywallStoreClient(plans: [annual, monthly], purchaseOutcome: .success),
            reminderScheduler: schedulerMonthly
        )
        await vmMonthly.load()
        vmMonthly.selectPlan(monthly.id)
        let boughtMonthly = await vmMonthly.purchaseSelected(language: .english)
        XCTAssertTrue(boughtMonthly)
        XCTAssertTrue(schedulerMonthly.scheduledCalls.isEmpty)
        XCTAssertEqual(schedulerMonthly.cancelCalls, 1)

        // 5. Ineligible Annual (freeTrialDays == nil) + toggle ON + .success -> cancels pending, never schedules.
        let schedulerIneligible = MockTrialReminderScheduler()
        let vmIneligible = SavvyPaywallViewModel(
            trigger: .passport,
            client: MockPaywallStoreClient(
                plans: [Self.makeAnnualPlan(isEligibleForIntroOffer: false), monthly],
                purchaseOutcome: .success
            ),
            reminderScheduler: schedulerIneligible
        )
        await vmIneligible.load()
        let boughtIneligible = await vmIneligible.purchaseSelected(language: .english)
        XCTAssertTrue(boughtIneligible)
        XCTAssertTrue(schedulerIneligible.scheduledCalls.isEmpty)
        XCTAssertEqual(schedulerIneligible.cancelCalls, 1)

        // 6. Purchase cancelled / failed / pending / unavailable -> cancels pending, never schedules.
        let nonSuccessOutcomes: [SaveStoreKitService.PurchaseOutcome] = [
            .userCancelled,
            .failed("Card declined"),
            .pending,
            .unavailable
        ]
        for outcome in nonSuccessOutcomes {
            let scheduler = MockTrialReminderScheduler()
            let vm = SavvyPaywallViewModel(
                trigger: .passport,
                client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: outcome),
                reminderScheduler: scheduler
            )
            await vm.load()
            let succeeded = await vm.purchaseSelected(language: .english)
            XCTAssertFalse(succeeded)
            XCTAssertTrue(scheduler.scheduledCalls.isEmpty, "Non-success outcome \(outcome) must never schedule a reminder")
            XCTAssertEqual(scheduler.cancelCalls, 1, "Non-success outcome \(outcome) must cancel pending reminder")
        }

        // 7. LiveSavvyTrialReminderScheduler authorization state machine (.notDetermined, .authorized, .denied).
        @MainActor
        final class LiveRecorder {
            var requestedOptions: [UNAuthorizationOptions] = []
            var addedRequests: [UNNotificationRequest] = []
            var removedIdentifiers: [[String]] = []
        }

        let grantedRecorder = LiveRecorder()
        let liveNotDeterminedGranted = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .notDetermined },
            requestAuthorization: { options in
                grantedRecorder.requestedOptions.append(options)
                return true
            },
            addRequest: { request in grantedRecorder.addedRequests.append(request) },
            removePending: { ids in grantedRecorder.removedIdentifiers.append(ids) }
        )
        let scheduled = await liveNotDeterminedGranted.scheduleReminder(trialDays: 7, language: .english)
        XCTAssertTrue(scheduled)
        XCTAssertEqual(grantedRecorder.requestedOptions, [[.alert, .sound]])
        XCTAssertEqual(grantedRecorder.removedIdentifiers, [["savvy.trial.day5.reminder"]])
        XCTAssertEqual(grantedRecorder.addedRequests.count, 1)
        XCTAssertEqual(grantedRecorder.addedRequests.first?.identifier, "savvy.trial.day5.reminder")

        let deniedRecorder = LiveRecorder()
        let liveDenied = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .denied },
            requestAuthorization: { options in
                deniedRecorder.requestedOptions.append(options)
                return true
            },
            addRequest: { request in deniedRecorder.addedRequests.append(request) },
            removePending: { ids in deniedRecorder.removedIdentifiers.append(ids) }
        )
        let deniedScheduled = await liveDenied.scheduleReminder(trialDays: 7, language: .english)
        XCTAssertFalse(deniedScheduled)
        XCTAssertTrue(deniedRecorder.requestedOptions.isEmpty)
        XCTAssertTrue(deniedRecorder.addedRequests.isEmpty)
        XCTAssertEqual(deniedRecorder.removedIdentifiers, [["savvy.trial.day5.reminder"]])

        let alreadyAuthRecorder = LiveRecorder()
        let liveAuthorized = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { options in
                alreadyAuthRecorder.requestedOptions.append(options)
                return true
            },
            addRequest: { request in alreadyAuthRecorder.addedRequests.append(request) },
            removePending: { ids in alreadyAuthRecorder.removedIdentifiers.append(ids) }
        )
        let authScheduled = await liveAuthorized.scheduleReminder(trialDays: 7, language: .japanese)
        XCTAssertTrue(authScheduled)
        XCTAssertTrue(alreadyAuthRecorder.requestedOptions.isEmpty)
        XCTAssertEqual(alreadyAuthRecorder.addedRequests.count, 1)
    }

    @MainActor
    func testReminderSchedulingFailurePreservesPurchaseAndPreventsSilentAutoDismiss() async throws {
        let suiteName = "savvy.paywall.reminder-fail.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let annual = Self.makeAnnualPlan()
        let deniedScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .denied },
            requestAuthorization: { _ in false },
            addRequest: { _ in },
            removePending: { _ in }
        )
        let vmDenied = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .success),
            reminderScheduler: deniedScheduler,
            userDefaults: defaults
        )
        await vmDenied.load()
        let succeededWhenDenied = await vmDenied.purchaseSelected(language: .english)
        XCTAssertTrue(succeededWhenDenied, "Denied notifications must never roll back a confirmed Pro purchase")
        XCTAssertEqual(vmDenied.state, .purchased)
        XCTAssertTrue(vmDenied.reminderScheduleFailed)
        XCTAssertFalse(vmDenied.shouldAutoDismissAfterPurchase)

        let grantedScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { _ in },
            removePending: { _ in }
        )
        let vmGranted = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .success),
            reminderScheduler: grantedScheduler,
            userDefaults: defaults
        )
        await vmGranted.load()
        let succeededWhenGranted = await vmGranted.purchaseSelected(language: .english)
        XCTAssertTrue(succeededWhenGranted)
        XCTAssertEqual(vmGranted.state, .purchased)
        XCTAssertFalse(vmGranted.reminderScheduleFailed)
        XCTAssertTrue(vmGranted.shouldAutoDismissAfterPurchase)
    }

    @MainActor
    func testPendingPurchasePersistsReminderIntentAndSchedulesRelativeToApprovedTrialExpiration() async throws {
        let suiteName = "savvy.paywall.pending-reminder.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let annual = Self.makeAnnualPlan()
        let scheduler = MockTrialReminderScheduler()
        let vm = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .pending),
            reminderScheduler: scheduler,
            userDefaults: defaults,
            currentOwner: { "owner-ask-to-buy" }
        )
        await vm.load()
        let immediateResult = await vm.purchaseSelected(language: .traditionalChinese)
        XCTAssertFalse(immediateResult)
        XCTAssertTrue(scheduler.scheduledCalls.isEmpty)

        // Pending intent is persisted with owner & language for eventual Transaction.updates approval.
        let persisted = try XCTUnwrap(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-ask-to-buy", userDefaults: defaults)
        )
        XCTAssertEqual(persisted.productID, annual.id)
        XCTAssertEqual(persisted.trialDays, 7)
        XCTAssertEqual(persisted.language, .traditionalChinese)
        XCTAssertEqual(persisted.owner, "owner-ask-to-buy")

        // A subsequent cancelled/failed/unavailable retry attempt must NOT erase an outstanding pending intent.
        for retryOutcome: SaveStoreKitService.PurchaseOutcome in [
            .userCancelled,
            .failed("Temporary error"),
            .unavailable,
        ] {
            let retryVM = SavvyPaywallViewModel(
                trigger: .onboardingOffer,
                client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: retryOutcome),
                reminderScheduler: scheduler,
                userDefaults: defaults,
                currentOwner: { "owner-ask-to-buy" }
            )
            await retryVM.load()
            _ = await retryVM.purchaseSelected(language: .english)
            XCTAssertEqual(
                SavvyPendingTrialReminderIntentStore.load(owner: "owner-ask-to-buy", userDefaults: defaults),
                persisted,
                "Subsequent \(retryOutcome) must preserve pending Ask-to-Buy reminder intent"
            )
        }

        // Another account must not consume or schedule this user's pending reminder intent.
        let wrongOwnerFulfilled = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
            productID: annual.id,
            owner: "owner-other",
            expirationDate: nil,
            userDefaults: defaults,
            scheduler: scheduler
        )
        XCTAssertFalse(wrongOwnerFulfilled)
        XCTAssertNotNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-ask-to-buy", userDefaults: defaults)
        )

        // Relative expiration math: approved 1 day into a 7-day trial (6 days remaining) -> schedules in 4 days (2 days before renewal).
        let approvalNow = Date(timeIntervalSince1970: 1_765_400_000)
        let expirationSixDaysOut = approvalNow.addingTimeInterval(6 * 86_400)
        XCTAssertEqual(
            SavvyTrialReminderScheduler.reminderOffsetSeconds(
                for: 7,
                expirationDate: expirationSixDaysOut,
                now: approvalNow
            ) ?? -1,
            4 * 86_400,
            accuracy: 0.5
        )
        // If fewer than 2 days remain at approval time, do not schedule an already-past reminder.
        XCTAssertNil(
            SavvyTrialReminderScheduler.reminderOffsetSeconds(
                for: 7,
                expirationDate: approvalNow.addingTimeInterval(1 * 86_400),
                now: approvalNow
            )
        )

        // End-to-end SaveStoreKitService.handleUpdatedTransaction wires approval -> consumes intent -> schedules relative reminder.
        var addedRequests: [UNNotificationRequest] = []
        let liveScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { request in addedRequests.append(request) },
            removePending: { _ in }
        )
        let session = SaveEntitlementSession(generation: 1, owner: "owner-ask-to-buy")
        let pro = SaveEntitlementResponse(
            tier: "pro",
            status: "active",
            productID: annual.id,
            expiresAt: "2099-01-01T00:00:00.000Z",
            environment: "Sandbox"
        )
        let storeKit = SaveStoreKitService(
            registerTransaction: { _ in pro },
            currentSession: { session },
            readEntitlements: { [] },
            observeUpdates: false,
            now: { approvalNow },
            userDefaults: defaults,
            onPendingPurchaseApproved: { productID, owner, expirationDate in
                _ = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
                    productID: productID,
                    owner: owner,
                    expirationDate: expirationDate,
                    now: approvalNow,
                    userDefaults: defaults,
                    scheduler: liveScheduler
                )
            }
        )
        storeKit.markPurchasePending(productID: annual.id, owner: "owner-ask-to-buy")
        let approvedTx = SaveStoreTransaction(
            productID: annual.id,
            signedRepresentation: "signed-pending-trial-tx",
            expirationDate: expirationSixDaysOut,
            revocationDate: nil,
            transactionID: 990_002,
            originalTransactionID: 990_002,
            finish: {}
        )
        await storeKit.handleUpdatedTransaction(approvedTx)

        XCTAssertNil(SavvyPendingTrialReminderIntentStore.load(owner: "owner-ask-to-buy", userDefaults: defaults))
        XCTAssertEqual(addedRequests.count, 1)
        let trigger = try XCTUnwrap(addedRequests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 4 * 86_400, accuracy: 1.0)
        XCTAssertTrue(addedRequests.first?.content.title.contains("Savvy Pro") == true)
    }

    @MainActor
    func testRetryFailedTrialReminderReschedulesRelativeToOriginalTrialDatesAfterPermissionGranted() async throws {
        let suiteName = "savvy.paywall.retry-reminder.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var currentNow = Date(timeIntervalSince1970: 1_765_500_000)
        let expectedTrialExpiration = currentNow.addingTimeInterval(7 * 86_400)
        var authStatus: UNAuthorizationStatus = .denied
        var addedRequests: [UNNotificationRequest] = []

        let scheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { authStatus },
            requestAuthorization: { _ in false },
            addRequest: { request in addedRequests.append(request) },
            removePending: { _ in }
        )

        let annual = Self.makeAnnualPlan()
        let vm = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .success),
            reminderScheduler: scheduler,
            userDefaults: defaults,
            currentOwner: { "owner-settings-retry" },
            now: { currentNow }
        )
        await vm.load()
        let purchased = await vm.purchaseSelected(language: .english)
        XCTAssertTrue(purchased)
        XCTAssertEqual(vm.state, .purchased)
        XCTAssertTrue(vm.reminderScheduleFailed)
        XCTAssertFalse(vm.reminderRescheduledSucceeded)
        XCTAssertFalse(vm.shouldAutoDismissAfterPurchase)
        XCTAssertTrue(addedRequests.isEmpty)

        // Persisted intent preserves original trial expiration for app-level foreground retry too.
        let persisted = try XCTUnwrap(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-settings-retry", userDefaults: defaults)
        )
        XCTAssertTrue(persisted.awaitingNotificationPermission)
        XCTAssertEqual(persisted.trialExpirationDate?.timeIntervalSince1970 ?? 0, expectedTrialExpiration.timeIntervalSince1970, accuracy: 0.5)

        // Returning from Settings while still denied keeps retry state intact without scheduling.
        let stillDeniedRetry = await vm.retryFailedTrialReminderIfNeeded()
        XCTAssertFalse(stillDeniedRetry)
        XCTAssertTrue(vm.reminderScheduleFailed)
        XCTAssertFalse(vm.reminderRescheduledSucceeded)
        XCTAssertTrue(addedRequests.isEmpty)

        // User enables notifications in iOS Settings 1 day later and returns to Savvy -> schedules 4d out (2d before original 7d end).
        currentNow = currentNow.addingTimeInterval(1 * 86_400)
        authStatus = .authorized
        let recovered = await vm.retryFailedTrialReminderIfNeeded()
        XCTAssertTrue(recovered)
        XCTAssertFalse(vm.reminderScheduleFailed)
        XCTAssertTrue(vm.reminderRescheduledSucceeded)
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-settings-retry", userDefaults: defaults)
        )
        XCTAssertEqual(addedRequests.count, 1)
        let trigger = try XCTUnwrap(addedRequests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 4 * 86_400, accuracy: 1.0)

        // Standalone app-level foreground retry after paywall dismissal also respects original trial dates.
        var appLevelRequests: [UNNotificationRequest] = []
        let appScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { request in appLevelRequests.append(request) },
            removePending: { _ in }
        )
        let dismissedAt = Date(timeIntervalSince1970: 1_765_600_000)
        let originalExpiry = dismissedAt.addingTimeInterval(7 * 86_400)
        SavvyPendingTrialReminderIntentStore.save(
            SavvyPendingTrialReminderIntent(
                productID: annual.id,
                trialDays: 7,
                languageRawValue: AppLanguage.japanese.rawValue,
                owner: "owner-settings-retry",
                trialExpirationDate: originalExpiry,
                awaitingNotificationPermission: true
            ),
            userDefaults: defaults
        )
        let appRecovered = await SavvyPendingTrialReminderIntentStore.retryAwaitingPermissionIfNeeded(
            owner: "owner-settings-retry",
            now: dismissedAt.addingTimeInterval(2 * 86_400),
            userDefaults: defaults,
            scheduler: appScheduler
        )
        XCTAssertTrue(appRecovered)
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-settings-retry", userDefaults: defaults)
        )
        XCTAssertEqual(appLevelRequests.count, 1)
        let appTrigger = try XCTUnwrap(appLevelRequests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(appTrigger.timeInterval, 3 * 86_400, accuracy: 1.0)
    }

    @MainActor
    func testPendingReminderFulfilledDuringEntitlementReconciliationAfterSignOutAndReSignIn() async throws {
        let suiteName = "savvy.paywall.reconcile-pending.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let annual = Self.makeAnnualPlan()
        let approvalNow = Date(timeIntervalSince1970: 1_765_700_000)
        let expirationSixDaysOut = approvalNow.addingTimeInterval(6 * 86_400)

        // 1. User requests Ask-to-Buy trial purchase while signed in as owner-reconcile.
        var activeSession = SaveEntitlementSession(generation: 1, owner: "owner-reconcile")
        let vm = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .pending),
            reminderScheduler: MockTrialReminderScheduler(),
            userDefaults: defaults,
            currentOwner: { activeSession.owner }
        )
        await vm.load()
        _ = await vm.purchaseSelected(language: .traditionalChinese)
        XCTAssertNotNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-reconcile", userDefaults: defaults)
        )

        var addedRequests: [UNNotificationRequest] = []
        let liveScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { request in addedRequests.append(request) },
            removePending: { _ in }
        )
        let pro = SaveEntitlementResponse(
            tier: "pro",
            status: "active",
            productID: annual.id,
            expiresAt: "2099-01-01T00:00:00.000Z",
            environment: "Sandbox"
        )
        let approvedTx = SaveStoreTransaction(
            productID: annual.id,
            signedRepresentation: "signed-reconciled-pending-tx",
            expirationDate: expirationSixDaysOut,
            revocationDate: nil,
            transactionID: 991_001,
            originalTransactionID: 991_001,
            finish: {}
        )
        var trackedCompletions: [(String, Bool, String?)] = []
        let storeKit = SaveStoreKitService(
            registerTransaction: { _ in pro },
            currentSession: { activeSession },
            readEntitlements: { [approvedTx] },
            observeUpdates: false,
            now: { approvalNow },
            userDefaults: defaults,
            onPurchaseCompletedAnalytics: { productID, isRestore, accountID in
                trackedCompletions.append((productID, isRestore, accountID))
            },
            onPendingPurchaseApproved: { productID, owner, expirationDate in
                _ = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
                    productID: productID,
                    owner: owner,
                    expirationDate: expirationDate,
                    now: approvalNow,
                    userDefaults: defaults,
                    scheduler: liveScheduler
                )
            }
        )
        storeKit.markPurchasePending(productID: annual.id, owner: "owner-reconcile")

        // 2. Transaction update arrives while user is signed out -> ignored without dropping intent.
        activeSession = SaveEntitlementSession(generation: 2, owner: nil)
        await storeKit.handleUpdatedTransaction(approvedTx)
        XCTAssertTrue(addedRequests.isEmpty)
        XCTAssertNotNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-reconcile", userDefaults: defaults)
        )

        // 3. User signs back in -> refreshEntitlements() runs reconcileEntitlements -> activates Pro & fulfills reminder!
        activeSession = SaveEntitlementSession(generation: 3, owner: "owner-reconcile")
        await storeKit.refreshEntitlements()

        XCTAssertEqual(storeKit.serverVerifiedTier, .pro)
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-reconcile", userDefaults: defaults)
        )
        XCTAssertEqual(addedRequests.count, 1)
        let trigger = try XCTUnwrap(addedRequests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 4 * 86_400, accuracy: 1.0)
        XCTAssertEqual(trackedCompletions.count, 1)

        // 4. Subsequent refresh does not double-schedule or double-track.
        await storeKit.refreshEntitlements()
        XCTAssertEqual(addedRequests.count, 1)
        XCTAssertEqual(trackedCompletions.count, 1)
    }

    @MainActor
    func testExpiredTrialExpirationDateReturnsNilAndClearsStaleRetryIntentWithoutRestartingClock() async throws {
        let suiteName = "savvy.paywall.expired-trial.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let expiredDates: [Date] = [
            now.addingTimeInterval(-3 * 86_400),
            now.addingTimeInterval(-60),
            now,
            now.addingTimeInterval(60),
        ]
        for expired in expiredDates {
            XCTAssertNil(
                SavvyTrialReminderScheduler.reminderOffsetSeconds(
                    for: 7,
                    expirationDate: expired,
                    now: now
                ),
                "Expired or <=60s expirationDate \(expired) must return nil instead of falling back to 5-day defaultOffset"
            )
            XCTAssertNil(
                SavvyTrialReminderScheduler.makeNotificationRequest(
                    trialDays: 7,
                    language: .english,
                    expirationDate: expired,
                    now: now
                )
            )
        }

        // Persisted awaiting-permission intent whose trial already expired clears without scheduling.
        var addedRequests: [UNNotificationRequest] = []
        let authorizedScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { request in addedRequests.append(request) },
            removePending: { _ in }
        )
        SavvyPendingTrialReminderIntentStore.save(
            SavvyPendingTrialReminderIntent(
                productID: SAVEProAccessPolicy.ProductID.annual,
                trialDays: 7,
                languageRawValue: AppLanguage.english.rawValue,
                owner: "owner-expired",
                trialExpirationDate: now.addingTimeInterval(-2 * 86_400),
                awaitingNotificationPermission: true
            ),
            userDefaults: defaults
        )
        let scheduled = await SavvyPendingTrialReminderIntentStore.retryAwaitingPermissionIfNeeded(
            owner: "owner-expired",
            now: now,
            userDefaults: defaults,
            scheduler: authorizedScheduler
        )
        XCTAssertFalse(scheduled)
        XCTAssertTrue(addedRequests.isEmpty, "Expired trial must never restart a fresh 5-day reminder clock")
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-expired", userDefaults: defaults)
        )

        // Paid renewal expiration dates beyond the trial window (e.g. 365-day annual renewal after delayed restore)
        // must also return nil and clear stale pending intent instead of scheduling a misleading trial reminder.
        let paidRenewalDates: [Date] = [
            now.addingTimeInterval(30 * 86_400),
            now.addingTimeInterval(365 * 86_400),
        ]
        for paidRenewal in paidRenewalDates {
            XCTAssertNil(
                SavvyTrialReminderScheduler.reminderOffsetSeconds(
                    for: 7,
                    expirationDate: paidRenewal,
                    now: now
                ),
                "Paid renewal expirationDate \(paidRenewal) outside trial window must return nil"
            )
            XCTAssertNil(
                SavvyTrialReminderScheduler.makeNotificationRequest(
                    trialDays: 7,
                    language: .english,
                    expirationDate: paidRenewal,
                    now: now
                )
            )
        }
        SavvyPendingTrialReminderIntentStore.save(
            SavvyPendingTrialReminderIntent(
                productID: SAVEProAccessPolicy.ProductID.annual,
                trialDays: 7,
                languageRawValue: AppLanguage.english.rawValue,
                owner: "owner-paid-renewal"
            ),
            userDefaults: defaults
        )
        let paidFulfilled = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
            productID: SAVEProAccessPolicy.ProductID.annual,
            owner: "owner-paid-renewal",
            expirationDate: now.addingTimeInterval(365 * 86_400),
            now: now,
            userDefaults: defaults,
            scheduler: authorizedScheduler
        )
        XCTAssertFalse(paidFulfilled)
        XCTAssertTrue(addedRequests.isEmpty, "Paid annual renewal must never trigger a stale Day-5 free-trial reminder")
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-paid-renewal", userDefaults: defaults)
        )
    }

    @MainActor
    func testBackendActivationFailurePreservesReminderIntentAndFulfillsOnRestoreRecovery() async throws {
        let suiteName = "savvy.paywall.backend-fail-recovery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let annual = Self.makeAnnualPlan()
        let attemptNow = Date(timeIntervalSince1970: 1_766_100_000)
        let expirationSixDaysOut = attemptNow.addingTimeInterval(6 * 86_400)
        let session = SaveEntitlementSession(generation: 1, owner: "owner-backend-fail")

        var backendAvailable = false
        var addedRequests: [UNNotificationRequest] = []
        let liveScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .authorized },
            requestAuthorization: { _ in true },
            addRequest: { request in addedRequests.append(request) },
            removePending: { _ in }
        )
        let pro = SaveEntitlementResponse(
            tier: "pro",
            status: "active",
            productID: annual.id,
            expiresAt: "2099-01-01T00:00:00.000Z",
            environment: "Sandbox"
        )
        let verifiedAppleTx = SaveStoreTransaction(
            productID: annual.id,
            signedRepresentation: "signed-backend-failed-tx",
            expirationDate: expirationSixDaysOut,
            revocationDate: nil,
            transactionID: 992_001,
            originalTransactionID: 992_001,
            finish: {}
        )
        let storeKit = SaveStoreKitService(
            registerTransaction: { _ in
                guard backendAvailable else { throw URLError(.notConnectedToInternet) }
                return pro
            },
            currentSession: { session },
            readEntitlements: { [verifiedAppleTx] },
            synchronizePurchases: {},
            purchasingAvailable: { true },
            observeUpdates: false,
            now: { attemptNow },
            userDefaults: defaults,
            onPendingPurchaseApproved: { productID, owner, expirationDate in
                _ = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
                    productID: productID,
                    owner: owner,
                    expirationDate: expirationDate,
                    now: attemptNow,
                    userDefaults: defaults,
                    scheduler: liveScheduler
                )
            }
        )

        // 1. Pre-Apple StoreKit failure (no verified transaction -> not marked pending) must NOT persist bogus reminder intent.
        let preAppleFailVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(
                plans: [annual],
                purchaseOutcome: .failed("Purchase could not be completed."),
                hasPendingPurchaseProvider: { productID, owner in
                    owner.map { storeKit.hasPendingPurchase(productID: productID, owner: $0) } ?? false
                }
            ),
            reminderScheduler: liveScheduler,
            userDefaults: defaults,
            currentOwner: { session.owner }
        )
        await preAppleFailVM.load()
        let preApplePurchased = await preAppleFailVM.purchaseSelected(language: .english)
        XCTAssertFalse(preApplePurchased)
        XCTAssertFalse(storeKit.hasPendingPurchase(productID: annual.id, owner: "owner-backend-fail"))
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-backend-fail", userDefaults: defaults)
        )

        // 2. Apple verifies trial purchase, but backend activation throws -> StoreKit marks pending & VM returns .failed while preserving reminder intent.
        let initialActivation = await storeKit.activatePurchasedTransaction(verifiedAppleTx, for: session)
        guard case .failed = initialActivation else {
            return XCTFail("Expected .failed when backend is unreachable, got \(initialActivation)")
        }
        XCTAssertTrue(storeKit.hasPendingPurchase(productID: annual.id, owner: "owner-backend-fail"))

        let vm = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(
                plans: [annual],
                purchaseOutcome: initialActivation,
                hasPendingPurchaseProvider: { productID, owner in
                    owner.map { storeKit.hasPendingPurchase(productID: productID, owner: $0) } ?? false
                }
            ),
            reminderScheduler: liveScheduler,
            userDefaults: defaults,
            currentOwner: { session.owner }
        )
        await vm.load()
        let purchased = await vm.purchaseSelected(language: .english)
        XCTAssertFalse(purchased)
        XCTAssertTrue(addedRequests.isEmpty)

        let preserved = try XCTUnwrap(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-backend-fail", userDefaults: defaults)
        )
        XCTAssertEqual(preserved.productID, annual.id)
        XCTAssertEqual(preserved.trialDays, 7)
        XCTAssertEqual(preserved.owner, session.owner)
        XCTAssertFalse(preserved.awaitingNotificationPermission)

        // 3. Backend recovers -> user taps Restore Purchases -> activates Pro and fulfills reminder relative to transaction expirationDate!
        backendAvailable = true
        let restoreOutcome = await storeKit.restorePurchases()
        XCTAssertEqual(restoreOutcome, .success)
        XCTAssertEqual(storeKit.serverVerifiedTier, .pro)
        XCTAssertFalse(storeKit.hasPendingPurchase(productID: annual.id, owner: "owner-backend-fail"))
        XCTAssertNil(
            SavvyPendingTrialReminderIntentStore.load(owner: "owner-backend-fail", userDefaults: defaults)
        )
        XCTAssertEqual(addedRequests.count, 1)
        let trigger = try XCTUnwrap(addedRequests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 4 * 86_400, accuracy: 1.0)

        // 4. Ownership conflict must NOT mark pending for the non-owning account.
        let conflictStoreKit = SaveStoreKitService(
            registerTransaction: { _ in throw SaveSubscriptionRegistrationError.ownershipConflict },
            currentSession: { session },
            readEntitlements: { [verifiedAppleTx] },
            observeUpdates: false,
            now: { attemptNow },
            userDefaults: defaults
        )
        let conflictOutcome = await conflictStoreKit.activatePurchasedTransaction(verifiedAppleTx, for: session)
        guard case .failed = conflictOutcome else {
            return XCTFail("Expected .failed on ownership conflict, got \(conflictOutcome)")
        }
        XCTAssertFalse(conflictStoreKit.hasPendingPurchase(productID: annual.id, owner: "owner-backend-fail"))
    }

    @MainActor
    func testTrialReminderStateMachineExhaustiveCrossAccountRestoreAndConcurrentRetryMatrix() async throws {
        let suiteName = "savvy.paywall.state-machine-matrix.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let ownerA = "owner-account-alpha"
        let ownerB = "owner-account-beta"
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        let baseNow = Date(timeIntervalSince1970: 1_766_200_000)

        // Key scoping invariant: distinct owners hash to distinct UserDefaults keys; signed-out fails closed.
        let keyA = try XCTUnwrap(SavvyPendingTrialReminderIntentStore.defaultsKey(for: ownerA))
        let keyB = try XCTUnwrap(SavvyPendingTrialReminderIntentStore.defaultsKey(for: ownerB))
        XCTAssertNotEqual(keyA, keyB)
        XCTAssertNil(SavvyPendingTrialReminderIntentStore.defaultsKey(for: nil))
        XCTAssertNil(SavvyPendingTrialReminderIntentStore.defaultsKey(for: "   "))

        final class RecordingScheduler: SavvyTrialReminderScheduling {
            var calls: [(Int, AppLanguage, Date?)] = []
            var shouldSucceed = true
            func scheduleReminder(trialDays: Int, language: AppLanguage) async -> Bool {
                calls.append((trialDays, language, nil))
                return shouldSucceed
            }
            func scheduleReminder(trialDays: Int, language: AppLanguage, expirationDate: Date?, now: Date) async -> Bool {
                calls.append((trialDays, language, expirationDate))
                return shouldSucceed
            }
            func cancelReminder() async {}
        }

        // --- Matrix 1: Leak #1 (Foreground retry on wrong account / signed out) & Leak #2 (Restore on wrong account) ---
        let leakScheduler = RecordingScheduler()
        let ownerAExpiry = baseNow.addingTimeInterval(6 * 86_400)
        SavvyPendingTrialReminderIntentStore.save(
            SavvyPendingTrialReminderIntent(
                productID: annual.id,
                trialDays: 7,
                languageRawValue: AppLanguage.japanese.rawValue,
                owner: ownerA,
                trialExpirationDate: ownerAExpiry,
                awaitingNotificationPermission: true
            ),
            userDefaults: defaults
        )

        // Account B and signed-out foreground retries must NEVER schedule or clear Account A's intent.
        for foreignOwner: String? in [ownerB, nil, ""] {
            let retried = await SavvyPendingTrialReminderIntentStore.retryAwaitingPermissionIfNeeded(
                owner: foreignOwner,
                now: baseNow,
                userDefaults: defaults,
                scheduler: leakScheduler
            )
            XCTAssertFalse(retried, "Foreign owner \(String(describing: foreignOwner)) must not retry Account A's reminder")
            XCTAssertTrue(leakScheduler.calls.isEmpty)
            XCTAssertNotNil(SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults))
        }

        // Leak #2: Account B restoring Pro must NEVER inherit Account A's failedTrialReminderRetry UI banner.
        let accountBRestoreVM = SavvyPaywallViewModel(
            trigger: .passport,
            client: MockPaywallStoreClient(plans: [annual, monthly], restoreOutcome: .success),
            reminderScheduler: leakScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB }
        )
        await accountBRestoreVM.load()
        let restoredB = await accountBRestoreVM.restorePurchases()
        XCTAssertTrue(restoredB)
        XCTAssertNil(accountBRestoreVM.failedTrialReminderRetry)
        XCTAssertTrue(accountBRestoreVM.shouldAutoDismissAfterPurchase)
        XCTAssertNotNil(SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults))

        // Account A returning to foreground DOES recover its own reminder once and clears only Account A's key.
        let retriedA = await SavvyPendingTrialReminderIntentStore.retryAwaitingPermissionIfNeeded(
            owner: ownerA,
            now: baseNow,
            userDefaults: defaults,
            scheduler: leakScheduler
        )
        XCTAssertTrue(retriedA)
        XCTAssertEqual(leakScheduler.calls.count, 1)
        XCTAssertEqual(leakScheduler.calls.first?.1, .japanese)
        XCTAssertNil(SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults))

        // --- Matrix 2: Clobber #3 (Toggle-OFF / Monthly purchase / Pending-OFF by Account B) & Block #4 (Backend fail for Account B) ---
        let pendingIntentA = SavvyPendingTrialReminderIntent(
            productID: annual.id,
            trialDays: 7,
            languageRawValue: AppLanguage.traditionalChinese.rawValue,
            owner: ownerA
        )
        SavvyPendingTrialReminderIntentStore.save(pendingIntentA, userDefaults: defaults)

        // Account B flips toggle OFF -> Account A's Ask-to-Buy intent stays intact.
        let accountBToggleVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual, monthly]),
            reminderScheduler: leakScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB }
        )
        await accountBToggleVM.load()
        await accountBToggleVM.handleTrialReminderToggleChanged(false)
        XCTAssertEqual(
            SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults),
            pendingIntentA
        )

        // Account B buys Monthly (no trial) -> Account A's Ask-to-Buy intent stays intact.
        let accountBMonthlyVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual, monthly], purchaseOutcome: .success),
            reminderScheduler: leakScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB }
        )
        await accountBMonthlyVM.load()
        accountBMonthlyVM.selectPlan(monthly.id)
        _ = await accountBMonthlyVM.purchaseSelected(language: .english)
        XCTAssertEqual(
            SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults),
            pendingIntentA
        )

        // Account B hits .pending with toggle OFF -> Account A's Ask-to-Buy intent stays intact.
        let accountBPendingOffVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], purchaseOutcome: .pending),
            reminderScheduler: leakScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB }
        )
        await accountBPendingOffVM.load()
        accountBPendingOffVM.isTrialReminderEnabled = false
        _ = await accountBPendingOffVM.purchaseSelected(language: .english)
        XCTAssertEqual(
            SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults),
            pendingIntentA
        )

        // Block #4: Account B hits backend activation failure while Account A has Ask-to-Buy pending -> BOTH owners preserve independent intents!
        let accountBBackendFailVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(
                plans: [annual],
                purchaseOutcome: .failed("Activation temporarily failed"),
                hasPendingPurchaseProvider: { productID, owner in
                    productID == annual.id && owner == ownerB
                }
            ),
            reminderScheduler: leakScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB }
        )
        await accountBBackendFailVM.load()
        _ = await accountBBackendFailVM.purchaseSelected(language: .korean)
        XCTAssertEqual(
            SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults),
            pendingIntentA,
            "Account B backend failure must not overwrite Account A's Ask-to-Buy intent"
        )
        let savedB = try XCTUnwrap(SavvyPendingTrialReminderIntentStore.load(owner: ownerB, userDefaults: defaults))
        XCTAssertEqual(savedB.owner, ownerB)
        XCTAssertEqual(savedB.language, .korean)
        XCTAssertFalse(savedB.awaitingNotificationPermission)

        // --- Matrix 3: Restore with denied notifications sets shouldAutoDismissAfterPurchase == false ---
        let deniedScheduler = LiveSavvyTrialReminderScheduler(
            authorizationStatus: { .denied },
            requestAuthorization: { _ in false },
            addRequest: { _ in XCTFail("Denied permission must not add notification") },
            removePending: { _ in }
        )
        let fulfilledWhileDenied = await SavvyPendingTrialReminderIntentStore.fulfillIfMatching(
            productID: annual.id,
            owner: ownerB,
            expirationDate: baseNow.addingTimeInterval(6 * 86_400),
            now: baseNow,
            userDefaults: defaults,
            scheduler: deniedScheduler
        )
        XCTAssertFalse(fulfilledWhileDenied)
        let awaitingB = try XCTUnwrap(SavvyPendingTrialReminderIntentStore.load(owner: ownerB, userDefaults: defaults))
        XCTAssertTrue(awaitingB.awaitingNotificationPermission)

        let restoreDeniedVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], restoreOutcome: .success),
            reminderScheduler: deniedScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB },
            now: { baseNow }
        )
        await restoreDeniedVM.load()
        let restoredWithDeniedPerm = await restoreDeniedVM.restorePurchases()
        XCTAssertTrue(restoredWithDeniedPerm)
        XCTAssertEqual(restoreDeniedVM.state, .purchased)
        XCTAssertTrue(restoreDeniedVM.reminderScheduleFailed)
        XCTAssertFalse(
            restoreDeniedVM.shouldAutoDismissAfterPurchase,
            "Restore recovering a trial with denied notifications must NOT auto-dismiss before showing Settings banner"
        )

        // Verify SavvyPaywallView.handleRestore() guards onPurchaseSuccess with shouldAutoDismissAfterPurchase.
        let paywallViewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SAV-E/Views/Paywall/SavvyPaywallView.swift")
        let paywallViewSource = try String(contentsOf: paywallViewURL, encoding: .utf8)
        let handleRestoreRange = try XCTUnwrap(paywallViewSource.range(of: "private func handleRestore()"))
        let handleRestoreBody = String(paywallViewSource[handleRestoreRange.lowerBound...])
        XCTAssertTrue(
            handleRestoreBody.contains("if viewModel.shouldAutoDismissAfterPurchase"),
            "SavvyPaywallView.handleRestore() must check viewModel.shouldAutoDismissAfterPurchase before calling onPurchaseSuccess"
        )
        XCTAssertFalse(
            paywallViewSource.contains("willEnterForegroundNotification"),
            "SavvyPaywallView must not attach duplicate willEnterForegroundNotification alongside scenePhase"
        )

        // --- Matrix 4: Concurrent foreground retries deduplicate to strictly 1 scheduleReminder() call ---
        final class SuspendedRetryScheduler: SavvyTrialReminderScheduling {
            var scheduleCount = 0
            private var continuation: CheckedContinuation<Bool, Never>?
            func scheduleReminder(trialDays: Int, language: AppLanguage) async -> Bool {
                await scheduleReminder(trialDays: trialDays, language: language, expirationDate: nil, now: Date())
            }
            func scheduleReminder(trialDays: Int, language: AppLanguage, expirationDate: Date?, now: Date) async -> Bool {
                scheduleCount += 1
                return await withCheckedContinuation { cont in
                    continuation = cont
                }
            }
            func resumeAll(with value: Bool) {
                continuation?.resume(returning: value)
                continuation = nil
            }
            func cancelReminder() async {}
        }

        let suspendedScheduler = SuspendedRetryScheduler()
        let concurrentVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: MockPaywallStoreClient(plans: [annual], restoreOutcome: .success),
            reminderScheduler: suspendedScheduler,
            userDefaults: defaults,
            currentOwner: { ownerB },
            now: { baseNow }
        )
        await concurrentVM.load()
        _ = await concurrentVM.restorePurchases()
        XCTAssertTrue(concurrentVM.reminderScheduleFailed)

        let firstRetryTask = Task { await concurrentVM.retryFailedTrialReminderIfNeeded() }
        await Task.yield()
        let secondRetryResult = await concurrentVM.retryFailedTrialReminderIfNeeded()
        XCTAssertFalse(secondRetryResult, "Second concurrent foreground retry must be rejected by in-flight guard")
        XCTAssertEqual(suspendedScheduler.scheduleCount, 1)
        suspendedScheduler.resumeAll(with: true)
        let firstRetryResult = await firstRetryTask.value
        XCTAssertTrue(firstRetryResult)
        XCTAssertEqual(suspendedScheduler.scheduleCount, 1)
        XCTAssertTrue(concurrentVM.reminderRescheduledSucceeded)
        XCTAssertNil(SavvyPendingTrialReminderIntentStore.load(owner: ownerB, userDefaults: defaults))

        // --- Matrix 5: Expired & paid-renewal dates across trialDays {1,2,3,7,14,30} never schedule ---
        for trialDays in [1, 2, 3, 7, 14, 30] {
            XCTAssertNil(
                SavvyTrialReminderScheduler.reminderOffsetSeconds(
                    for: trialDays,
                    expirationDate: baseNow.addingTimeInterval(-60),
                    now: baseNow
                )
            )
            XCTAssertNil(
                SavvyTrialReminderScheduler.reminderOffsetSeconds(
                    for: trialDays,
                    expirationDate: baseNow.addingTimeInterval(60),
                    now: baseNow
                )
            )
            XCTAssertNil(
                SavvyTrialReminderScheduler.reminderOffsetSeconds(
                    for: trialDays,
                    expirationDate: baseNow.addingTimeInterval(365 * 86_400),
                    now: baseNow
                )
            )
        }
        // Account A's original Ask-to-Buy intent survived the entire Account B lifecycle untouched!
        XCTAssertEqual(
            SavvyPendingTrialReminderIntentStore.load(owner: ownerA, userDefaults: defaults),
            pendingIntentA
        )
    }

    @MainActor
    func testOnboardingBacklogTierPersonalizationAndSavedPlaceLimitReassuranceAcrossLocales() throws {
        let suiteName = "savvy.paywall.backlog.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let limit = SAVEProAccessPolicy.freeSavedPlaceLimit

        // nil / unknown raw value loads as nil
        XCTAssertNil(SavvyOnboardingBacklogTier.load(from: defaults))
        defaults.set("unexpectedValue", forKey: SavvyOnboardingBacklogTier.userDefaultsKey)
        XCTAssertNil(SavvyOnboardingBacklogTier.load(from: defaults))
        defaults.removeObject(forKey: SavvyOnboardingBacklogTier.userDefaultsKey)

        let nilVM = SavvyPaywallViewModel(trigger: .onboardingOffer, client: MockPaywallStoreClient(), userDefaults: defaults)

        defaults.set("under20", forKey: SavvyOnboardingBacklogTier.userDefaultsKey)
        XCTAssertEqual(SavvyOnboardingBacklogTier.load(from: defaults), .under20)
        let under20Headlines = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.headline(language: $0)) })
        let under20Subtitles = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.subtitle(language: $0)) })

        defaults.set("twentyToHundred", forKey: SavvyOnboardingBacklogTier.userDefaultsKey)
        XCTAssertEqual(SavvyOnboardingBacklogTier.load(from: defaults), .twentyToHundred)
        let midHeadlines = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.headline(language: $0)) })
        let midSubtitles = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.subtitle(language: $0)) })

        defaults.set("hundredPlus", forKey: SavvyOnboardingBacklogTier.userDefaultsKey)
        XCTAssertEqual(SavvyOnboardingBacklogTier.load(from: defaults), .hundredPlus)
        let highHeadlines = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.headline(language: $0)) })
        let highSubtitles = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, nilVM.subtitle(language: $0)) })

        // Verify distinct, concrete backlog framing against the 15-place free cap across all 5 locales.
        for language in AppLanguage.allCases {
            XCTAssertTrue(under20Subtitles[language]!.contains("\(limit)"))
            XCTAssertTrue(midHeadlines[language]!.contains("20") && midHeadlines[language]!.contains("100"))
            XCTAssertTrue(midSubtitles[language]!.contains("\(limit)"))
            XCTAssertTrue(highHeadlines[language]!.contains("100"))
            XCTAssertTrue(highSubtitles[language]!.contains("100") && highSubtitles[language]!.contains("\(limit)"))
            XCTAssertNotEqual(midHeadlines[language], under20Headlines[language])
            XCTAssertNotEqual(highHeadlines[language], midHeadlines[language])
        }

        // Non-onboarding triggers must NOT be altered by backlog tier.
        let passportVM = SavvyPaywallViewModel(trigger: .passport, client: MockPaywallStoreClient(), userDefaults: defaults)
        XCTAssertEqual(passportVM.headline(language: .english), "Save every place you love")

        // .savedPlaceLimit explicitly reassures the new spot is safely parked in To review across all 5 locales.
        let expectedReviewTokens: [AppLanguage: String] = [
            .english: "To review",
            .traditionalChinese: "待確認",
            .simplifiedChinese: "待确认",
            .japanese: "確認待ち",
            .korean: "검토 대기"
        ]
        let limitVM = SavvyPaywallViewModel(
            trigger: .savedPlaceLimit(currentCount: limit),
            client: MockPaywallStoreClient(),
            userDefaults: defaults
        )
        XCTAssertEqual(limitVM.headline(language: .english), "Save every place you love")
        for (language, token) in expectedReviewTokens {
            let subtitle = limitVM.subtitle(language: language)
            XCTAssertTrue(
                subtitle.contains(token),
                ".savedPlaceLimit subtitle must reassure parked spot in \(token) for \(language); got: \(subtitle)"
            )
        }
    }

    func testStoreKitConfigurationHasSevenDayTrialAndFifteenPlaceCopy() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let iosRoot = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let storekitURL = iosRoot.appendingPathComponent("SAV-E/Resources/SAVEPro.storekit")
        let data = try Data(contentsOf: storekitURL)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        let subscriptions = try XCTUnwrap(groups.first?["subscriptions"] as? [[String: Any]])

        let annual = try XCTUnwrap(subscriptions.first(where: { ($0["productID"] as? String) == SAVEProAccessPolicy.ProductID.annual }))
        let intro = try XCTUnwrap(annual["introductoryOffer"] as? [String: Any])
        XCTAssertEqual(intro["paymentMode"] as? String, "free")
        XCTAssertEqual(intro["subscriptionPeriod"] as? String, "P7D")
        XCTAssertEqual(annual["displayPrice"] as? String, "39.99")

        let monthly = try XCTUnwrap(subscriptions.first(where: { ($0["productID"] as? String) == SAVEProAccessPolicy.ProductID.monthly }))
        XCTAssertEqual(monthly["displayPrice"] as? String, "6.99")

        let rawText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(rawText.contains("50 places"))
        XCTAssertTrue(rawText.contains("50 個地點"))
        XCTAssertFalse(rawText.contains("100 places"))
        XCTAssertFalse(rawText.contains("15 places"))
    }

    @MainActor
    func testPaywallViewModelTracksFunnelEventsOnceAndSkipsDismissAfterPurchase() async throws {
        let suiteName = "savvy.paywall.funnel.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        actor EventRecorder {
            private var names: [String] = []
            func append(_ name: String) { names.append(name) }
            func snapshot() -> [String] { names }
        }
        let recorder = EventRecorder()
        let delivered = XCTestExpectation(description: "Paywall events recorded")
        delivered.expectedFulfillmentCount = 4
        delivered.assertForOverFulfill = true
        let analytics = SaveFunnelAnalytics(
            userDefaults: defaults,
            configuration: SaveFunnelAnalyticsConfiguration(
                postHogAPIKey: "phc_test_key",
                postHogHost: "https://us.i.posthog.com"
            ),
            transport: { request in
                if let body = request.httpBody,
                   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let event = json["event"] as? String {
                    await recorder.append(event)
                    delivered.fulfill()
                }
            }
        )

        let annual = Self.makeAnnualPlan()
        let dismissClient = MockPaywallStoreClient(plans: [annual], purchaseOutcome: .userCancelled)
        let dismissVM = SavvyPaywallViewModel(
            trigger: .onboardingOffer,
            client: dismissClient,
            analytics: analytics
        )
        dismissVM.trackViewedIfNeeded()
        dismissVM.trackViewedIfNeeded() // deduped per presentation
        await dismissVM.load()
        _ = await dismissVM.purchaseSelected()
        dismissVM.trackDismissedIfNeeded()
        dismissVM.trackDismissedIfNeeded() // deduped per presentation

        // Purchased path must not emit paywall_dismissed
        let purchaseClient = MockPaywallStoreClient(plans: [annual], purchaseOutcome: .success)
        let purchaseVM = SavvyPaywallViewModel(
            trigger: .savedPlaceLimit(currentCount: SAVEProAccessPolicy.freeSavedPlaceLimit),
            client: purchaseClient,
            analytics: analytics
        )
        await purchaseVM.load()
        let succeeded = await purchaseVM.purchaseSelected()
        XCTAssertTrue(succeeded)
        purchaseVM.trackDismissedIfNeeded()

        let result = await XCTWaiter.fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(result, .completed)
        let events = await recorder.snapshot()

        XCTAssertEqual(events.filter { $0 == "paywall_viewed" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "paywall_dismissed" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "trial_or_purchase_started" }.count, 2)
    }

    @MainActor
    func testStoreKitProductFetchTimeoutTransitionsPaywallToUnavailableAndRecoversOnRetry() async {
        // 1. Even an uncooperative fetch that never finishes must time out promptly without hanging.
        var uncooperativeAttempts = 0
        do {
            let _: [String] = try await SaveStoreKitService.fetchProductsWithSingleRetry(
                delayNanoseconds: 1_000_000,
                attemptTimeoutNanoseconds: 40_000_000
            ) {
                uncooperativeAttempts += 1
                try await Task.sleep(nanoseconds: 10_000_000_000)
                return ["savvy.pro.annual"]
            }
            XCTFail("Expected SaveStoreKitProductLoadError.timedOut")
        } catch let error as SaveStoreKitProductLoadError {
            XCTAssertEqual(error, .timedOut)
            XCTAssertEqual(uncooperativeAttempts, 1, "Timeout on attempt 1 must fail fast without a second hang")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // 2. End-to-end SaveStoreKitService -> LiveSavvyPaywallStoreClient -> SavvyPaywallViewModel:
        //    stalled StoreKit transitions cleanly from .loading to .unavailable and releases isLoadingProducts.
        var storeKitAttempts = 0
        let stalledStoreKit = SaveStoreKitService(
            observeUpdates: false,
            fetchStoreProducts: {
                storeKitAttempts += 1
                try await Task.sleep(nanoseconds: 10_000_000_000)
                return []
            },
            productFetchTimeoutNanoseconds: 40_000_000
        )
        let entitlements = SaveEntitlementStore(
            storeKit: stalledStoreKit,
            currentSession: { SaveEntitlementSession(generation: 1, owner: "qa-timeout-user") },
            loadQuota: { throw URLError(.notConnectedToInternet) }
        )
        let liveClient = LiveSavvyPaywallStoreClient(
            storeKit: stalledStoreKit,
            entitlements: entitlements
        )
        let liveVM = SavvyPaywallViewModel(trigger: .onboardingOffer, client: liveClient)
        await liveVM.load()

        XCTAssertFalse(stalledStoreKit.isLoadingProducts, "Timed-out loadProducts() must clear isLoadingProducts so Try again works")
        XCTAssertNotNil(stalledStoreKit.lastError)
        XCTAssertEqual(storeKitAttempts, 1)
        if case .unavailable(let message) = liveVM.state {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected .unavailable after StoreKit timeout, got \(liveVM.state)")
        }

        // 3. Retrying after a timeout recovers cleanly when the next fetch returns products.
        var retryPhaseAttempts = 0
        let annual = Self.makeAnnualPlan()
        let monthly = Self.makeMonthlyPlan()
        let recoveryClient = TimeoutThenRecoverPaywallStoreClient(
            timeoutNanoseconds: 30_000_000,
            onAttempt: { attempt in
                retryPhaseAttempts = attempt
                if attempt == 1 {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                }
                return [monthly, annual]
            }
        )
        let recoveryVM = SavvyPaywallViewModel(trigger: .passport, client: recoveryClient)
        await recoveryVM.load()
        if case .unavailable = recoveryVM.state {
            // Expected after initial timeout
        } else {
            XCTFail("Expected .unavailable after first timed-out attempt, got \(recoveryVM.state)")
        }
        await recoveryVM.retry()
        XCTAssertEqual(retryPhaseAttempts, 2)
        XCTAssertEqual(
            recoveryVM.state,
            .loaded(plans: [annual, monthly], selectedPlanID: annual.id)
        )
    }

    @MainActor
    func testPaywallLayoutMetricsKeepLegalFooterAboveHomeIndicatorAcrossViewports() {
        let spaceMD = SaveSpace.md
        let spaceLG = SaveSpace.lg
        let deviceViewports: [(name: String, fullHeight: CGFloat, safeTop: CGFloat, safeBottom: CGFloat)] = [
            ("iPhone SE", 667, 20, 0),
            ("iPhone 14", 844, 47, 34),
            ("iPhone 15/16 Pro", 852, 59, 34),
            ("iPhone 18 Pro", 874, 62, 34),
            ("iPhone 16 Pro Max", 956, 62, 34),
            ("Sheet presentation", 780, 0, 0)
        ]

        for viewport in deviceViewports {
            let hero = SavvyPaywallLayoutMetrics.heroHeight(
                fullHeight: viewport.fullHeight,
                safeTop: viewport.safeTop
            )
            let bottomPadding = SavvyPaywallLayoutMetrics.bottomContentPadding(
                safeBottom: viewport.safeBottom
            )

            XCTAssertTrue(hero.isFinite, "\(viewport.name): heroHeight must be finite")
            XCTAssertGreaterThanOrEqual(hero, 176, "\(viewport.name): heroHeight minimum")
            XCTAssertLessThanOrEqual(hero, 236, "\(viewport.name): heroHeight cap keeps timeline + plans above sticky dock")
            XCTAssertGreaterThanOrEqual(
                hero,
                viewport.safeTop + 140,
                "\(viewport.name): heroHeight must clear status bar / Dynamic Island"
            )

            XCTAssertTrue(bottomPadding.isFinite, "\(viewport.name): bottomPadding must be finite")
            XCTAssertGreaterThanOrEqual(
                bottomPadding,
                viewport.safeBottom + spaceMD,
                "\(viewport.name): legal footer must keep >= SaveSpace.md breathing room above home indicator"
            )
            XCTAssertGreaterThanOrEqual(
                bottomPadding,
                spaceLG,
                "\(viewport.name): legal footer must keep >= SaveSpace.lg clearance on zero-safe-bottom surfaces"
            )
        }

        // Adversarial non-finite and negative geometry inputs stay finite and safe.
        for badValue: CGFloat in [-100, -1, 0, .nan, .infinity, -.infinity] {
            let hero = SavvyPaywallLayoutMetrics.heroHeight(fullHeight: badValue, safeTop: badValue)
            let bottom = SavvyPaywallLayoutMetrics.bottomContentPadding(safeBottom: badValue)
            XCTAssertTrue(hero.isFinite && hero >= 176 && hero <= 236)
            XCTAssertTrue(bottom.isFinite && bottom >= spaceLG)
        }
    }

    // MARK: - Helpers

    // MARK: - App Store Preflight Compliance (AI Consent & Reviewer Demo IAP)

    @MainActor
    func testAIConsentStoreDefaultsFalsePersistsTransitionsMirrorsAppGroupAndBlocksShareExtensionWhenRevoked() async throws {
        let suiteName = "savvy.ai.consent.test.\(UUID().uuidString)"
        let sharedSuiteName = "savvy.ai.consent.shared.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let sharedDefaults = try XCTUnwrap(UserDefaults(suiteName: sharedSuiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            sharedDefaults.removePersistentDomain(forName: sharedSuiteName)
        }

        let store = SaveAIConsentStore(
            userDefaults: defaults,
            sharedDefaults: sharedDefaults,
            allowUITestPregrant: false
        )
        XCTAssertFalse(store.hasConsented, "Third-party AI consent must default to false before explicit user opt-in")
        XCTAssertFalse(
            SaveSharedAIConsent.isGranted(in: sharedDefaults),
            "App Group mirror must default to false before consent"
        )

        // Unconsented AI calls must fail closed before reaching Google Gemini.
        let aiService = SaveAIService(
            apiKey: "unit-test-nonempty-key",
            session: .offlineForTesting,
            consentStore: store
        )
        do {
            _ = try await aiService.planDecision("Plan a day in Taipei")
            XCTFail("planDecision must throw SaveAIError.consentRequired when consent has not been granted")
        } catch let error as SaveAIError {
            XCTAssertEqual(error, .consentRequired)
        }

        // Unconsented Share Extension analysis must fail closed with zero network requests.
        ShareConsentTestURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareConsentTestURLProtocol.self]
        let shareClient = ShareAnalysisClient(
            session: URLSession(configuration: config),
            aiConsentCheck: { SaveSharedAIConsent.isGranted(in: UserDefaults(suiteName: sharedSuiteName)) }
        )
        let credential = ShareAnalysisCredential(
            token: "share-consent-test-token",
            ownerSubject: "did:privy:owner",
            expiresAt: Date().addingTimeInterval(3600),
            apiBaseURL: "https://api.example.test"
        )
        do {
            _ = try await shareClient.analyze(
                sourceURL: "https://www.instagram.com/p/ConsentTest/",
                caption: "Simple Kaffa Taipei",
                credential: credential
            )
            XCTFail("ShareAnalysisClient must block unconsented analysis")
        } catch ShareAnalysisError.aiConsentRequired {
            XCTAssertFalse(ShareAnalysisError.aiConsentRequired.offersImmediateRetry)
            XCTAssertFalse((ShareAnalysisError.aiConsentRequired.errorDescription ?? "").isEmpty)
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 0, "Unconsented share analysis must send zero HTTP requests")

        // Granting consent persists to both app defaults and App Group mirror, enabling share analysis.
        store.grantConsent()
        XCTAssertTrue(store.hasConsented)
        XCTAssertTrue(SaveSharedAIConsent.isGranted(in: sharedDefaults))
        let reloaded = SaveAIConsentStore(
            userDefaults: defaults,
            sharedDefaults: sharedDefaults,
            allowUITestPregrant: false
        )
        XCTAssertTrue(reloaded.hasConsented)

        let allowedResponse = try await shareClient.analyze(
            sourceURL: "https://www.instagram.com/p/ConsentTest/",
            caption: "Simple Kaffa Taipei",
            credential: credential
        )
        XCTAssertEqual(allowedResponse.ownerSubject, "did:privy:owner")
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 1)

        // Revoking consent clears both stores and immediately blocks subsequent Share Extension analysis.
        reloaded.revokeConsent()
        XCTAssertFalse(reloaded.hasConsented)
        XCTAssertFalse(SaveSharedAIConsent.isGranted(in: sharedDefaults))
        store.reloadFromStorage()
        XCTAssertFalse(store.hasConsented)

        do {
            _ = try await shareClient.analyze(
                sourceURL: "https://www.instagram.com/p/ConsentRevoked/",
                caption: "Simple Kaffa Taipei",
                credential: credential
            )
            XCTFail("ShareAnalysisClient must block analysis immediately after consent revocation")
        } catch ShareAnalysisError.aiConsentRequired {
            // Expected
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 1, "Revoked consent must prevent any further HTTP requests")

        // Granting consent in the Share Extension (writing only to App Group defaults)
        // must carry over into the main app even when app-local defaults previously held `false`.
        SaveSharedAIConsent.setGranted(true, in: sharedDefaults)
        store.reloadFromStorage()
        XCTAssertTrue(store.hasConsented, "Main app must pick up consent granted in the Share Extension")
        XCTAssertTrue(
            defaults.bool(forKey: SaveAIConsentStore.consentDefaultsKey),
            "App-local defaults must mirror App Group consent instead of overwriting it"
        )
        let coldLaunchAfterExtensionGrant = SaveAIConsentStore(
            userDefaults: defaults,
            sharedDefaults: sharedDefaults,
            allowUITestPregrant: false
        )
        XCTAssertTrue(coldLaunchAfterExtensionGrant.hasConsented)
        XCTAssertTrue(SaveSharedAIConsent.isGranted(in: sharedDefaults))

        // Verify ShareViewController enforces SaveSharedAIConsent and offers inline consent.
        let shareVCURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SAV-EShareExtension/ShareViewController.swift")
        let shareVCSource = try String(contentsOf: shareVCURL, encoding: .utf8)
        XCTAssertTrue(shareVCSource.contains("SaveSharedAIConsent.isGranted()"))
        XCTAssertTrue(shareVCSource.contains("ShareAnalysisError.aiConsentRequired"))
        XCTAssertTrue(shareVCSource.contains("SaveSharedAIConsent.setGranted(true)"))
        XCTAssertTrue(shareVCSource.contains("share.aiConsent.agree"))
        XCTAssertTrue(shareVCSource.contains("share.aiConsent.privacyLink"))
    }

    func testReferralSummaryDecodingAndFreeLimitHandoffResetsOnOwnerChange() throws {
        let json = """
        {
          "code": "SAVVY-AB23CD",
          "invited_count": 3,
          "credited_invites": 3,
          "max_invites": 5,
          "has_redeemed": true,
          "bonus_places": 40,
          "bonus_daily_ai": 8,
          "effective_free_place_limit": 55,
          "effective_free_daily_ai_limit": 18,
          "per_invite_places": 10,
          "per_invite_daily_ai": 2
        }
        """
        let decoded = try JSONDecoder().decode(
            SupabaseService.SaveReferralSummary.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(decoded.code, "SAVVY-AB23CD")
        XCTAssertEqual(decoded.creditedInvites, 3)
        XCTAssertEqual(decoded.maxInvites, 5)
        XCTAssertEqual(decoded.effectiveFreePlaceLimit, 55)
        XCTAssertEqual(decoded.effectiveFreeDailyAILimit, 18)

        let suite = "savvy.referral.handoff.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SavePlaceLimitHandoff.effectiveFreePlaceLimit(defaults: defaults), 50)
        SavePlaceLimitHandoff.syncActiveOwner("did:privy:owner-a", defaults: defaults)
        SavePlaceLimitHandoff.syncFreePlaceLimit(
            decoded.effectiveFreePlaceLimit,
            expectedOwner: "did:privy:owner-a",
            defaults: defaults
        )
        XCTAssertEqual(SavePlaceLimitHandoff.effectiveFreePlaceLimit(defaults: defaults), 55)

        // Switching accounts must reset cached bonus limit back to the base 50,
        // and stale in-flight syncs for owner-a must not overwrite owner-b's limit.
        SavePlaceLimitHandoff.syncActiveOwner("did:privy:owner-b", defaults: defaults)
        XCTAssertEqual(SavePlaceLimitHandoff.effectiveFreePlaceLimit(defaults: defaults), 50)
        SavePlaceLimitHandoff.syncFreePlaceLimit(
            decoded.effectiveFreePlaceLimit,
            expectedOwner: "did:privy:owner-a",
            defaults: defaults
        )
        XCTAssertEqual(SavePlaceLimitHandoff.effectiveFreePlaceLimit(defaults: defaults), 50)
    }

    @MainActor
    func testAssistantPOSTRequiresCurrentConsentAndPreservesQuestion() async throws {
        let suite = "savvy.assistant.consent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = SaveAIConsentStore(userDefaults: defaults, sharedDefaults: nil, allowUITestPregrant: false)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareConsentTestURLProtocol.self]
        let session = URLSession(configuration: config)
        defer {
            session.invalidateAndCancel()
            defaults.removePersistentDomain(forName: suite)
            ShareConsentTestURLProtocol.reset()
        }
        let service = SupabaseService(
            apiBaseURL: "https://api.example.test", session: session,
            accessTokenProvider: { "test-token" }, aiConsentCheck: { store.hasConsented }
        )
        let question = SaveAssistantQueryRequest(query: "Where to go in Crested Butte?", locale: "en", city: nil, places: [])
        ShareConsentTestURLProtocol.reset()
        ShareConsentTestURLProtocol.customHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            let data = ShareConsentTestURLProtocol.bodyData(from: request) ?? Data()
            XCTAssertEqual(try? JSONDecoder().decode(SaveAssistantQueryRequest.self, from: data), question)
            return (200, #"{"answer":"Received","matchedPlaceIds":[],"mode":"fallback"}"#)
        }
        for (granted, expectedCount) in [(false, 0), (true, 1), (false, 1)] {
            store.setConsent(granted)
            do {
                let response = try await service.queryAssistant(question)
                XCTAssertTrue(granted)
                XCTAssertEqual(response.answer, "Received")
            } catch SaveAIConsentError.consentRequired {
                XCTAssertFalse(granted)
            }
            XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, expectedCount)
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.recordedPaths, ["/v0/assistant/query"])
    }

    @MainActor
    func testUnifiedAIConsentGateGriefVectorsAndSeededPropertyInvariants() {
        var gate = UnifiedAIConsentGate()

        // Blank/whitespace queries never present consent.
        XCTAssertFalse(gate.enqueue(rawQuery: "   \n\t ", presenter: .search))
        XCTAssertNil(gate.pending)
        XCTAssertFalse(gate.isPresented(for: .search))
        XCTAssertFalse(gate.isPresented(for: .map))

        // Double-tap Ask overwrites pending with latest trimmed query; only one presenter is active.
        XCTAssertTrue(gate.enqueue(rawQuery: "  first question  ", presenter: .search, resetConversation: false, cityContext: .all))
        XCTAssertTrue(gate.enqueue(rawQuery: "  second question ", presenter: .search, resetConversation: true, cityContext: nil))
        XCTAssertTrue(gate.isPresented(for: .search))
        XCTAssertFalse(gate.isPresented(for: .map))
        XCTAssertEqual(gate.pending?.query, "second question")

        // Swipe-dismissing the non-owning presenter (.map) must not discard .search's request.
        gate.setPresented(false, for: .map)
        XCTAssertTrue(gate.isPresented(for: .search))

        // Swipe-dismissing the owning presenter discards the pending request cleanly.
        gate.setPresented(false, for: .search)
        XCTAssertNil(gate.pending)
        XCTAssertFalse(gate.isPresented(for: .search))

        // Double-tap Agree resumes the original question at most once.
        XCTAssertTrue(gate.enqueue(rawQuery: "crested butte spots", presenter: .search))
        let resumed = gate.consumeOnAgree(activePresenter: .search, sessionIsCurrent: true, hasConsented: true)
        XCTAssertEqual(resumed?.query, "crested butte spots")
        XCTAssertNil(gate.pending)
        XCTAssertNil(gate.consumeOnAgree(activePresenter: .search, sessionIsCurrent: true, hasConsented: true))

        // Presenter switch (.map -> .search or .search -> .map) clears stale consent request.
        XCTAssertTrue(gate.enqueue(rawQuery: "map ask", presenter: .map))
        XCTAssertTrue(gate.isPresented(for: .map))
        gate.syncActivePresenter(.search)
        XCTAssertNil(gate.pending)
        XCTAssertFalse(gate.isPresented(for: .map))
        XCTAssertFalse(gate.isPresented(for: .search))

        // Cross-presenter Agree without sync, stale session, or unconsented store refuses to resume and clears.
        XCTAssertTrue(gate.enqueue(rawQuery: "stale presenter", presenter: .map))
        XCTAssertNil(gate.consumeOnAgree(activePresenter: .search, sessionIsCurrent: true, hasConsented: true))
        XCTAssertNil(gate.pending)

        XCTAssertTrue(gate.enqueue(rawQuery: "stale session", presenter: .search))
        XCTAssertNil(gate.consumeOnAgree(activePresenter: .search, sessionIsCurrent: false, hasConsented: true))
        XCTAssertNil(gate.pending)

        XCTAssertTrue(gate.enqueue(rawQuery: "revoked consent", presenter: .search))
        XCTAssertNil(gate.consumeOnAgree(activePresenter: .search, sessionIsCurrent: true, hasConsented: false))
        XCTAssertNil(gate.pending)

        // Account change / root disappear / decline clears unconditionally.
        XCTAssertTrue(gate.enqueue(rawQuery: "mid-consent account switch", presenter: .search))
        gate.clear()
        XCTAssertNil(gate.pending)
        XCTAssertNil(gate.deferredMapResume)

        // Deferred .map resume vs immediate .search resume (prevents UIKit sheet-to-alert collision on .map).
        XCTAssertTrue(gate.enqueue(rawQuery: "Restaurants near me", presenter: .map, resetConversation: true, cityContext: .taipei))
        XCTAssertNil(gate.agree(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))
        XCTAssertNil(gate.pending)
        XCTAssertEqual(gate.deferredMapResume?.query, "Restaurants near me")
        // Double-tap Agree on .map must not drop or duplicate deferredMapResume.
        XCTAssertNil(gate.agree(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))
        // Programmatic dismissal binding callback with pending == nil must preserve deferredMapResume.
        gate.setPresented(false, for: .map)
        let deferredMap = gate.consumeDeferredMapResume(activePresenter: .map, sessionIsCurrent: true, hasConsented: true)
        XCTAssertEqual(deferredMap?.query, "Restaurants near me")
        XCTAssertEqual(deferredMap?.resetConversation, true)
        XCTAssertEqual(deferredMap?.cityContext, .taipei)
        XCTAssertNil(gate.consumeDeferredMapResume(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))

        // .search swaps consent in-place, so agree resumes immediately with no deferredMapResume.
        XCTAssertTrue(gate.enqueue(rawQuery: "Quiet cafes nearby", presenter: .search))
        let immediateSearch = gate.agree(activePresenter: .search, sessionIsCurrent: true, hasConsented: true)
        XCTAssertEqual(immediateSearch?.query, "Quiet cafes nearby")
        XCTAssertNil(gate.deferredMapResume)

        // Presenter switch (.map -> .search), consent revocation, or stale session cancels deferredMapResume.
        XCTAssertTrue(gate.enqueue(rawQuery: "nearby ramen", presenter: .map))
        XCTAssertNil(gate.agree(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))
        gate.syncActivePresenter(.search)
        XCTAssertNil(gate.deferredMapResume)
        XCTAssertNil(gate.consumeDeferredMapResume(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))

        XCTAssertTrue(gate.enqueue(rawQuery: "nearby ramen", presenter: .map))
        XCTAssertNil(gate.agree(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))
        XCTAssertNil(gate.consumeDeferredMapResume(activePresenter: .map, sessionIsCurrent: true, hasConsented: false))
        XCTAssertNil(gate.deferredMapResume)

        XCTAssertTrue(gate.enqueue(rawQuery: "nearby ramen", presenter: .map))
        XCTAssertNil(gate.agree(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))
        gate.clearDeferredMapResume()
        XCTAssertNil(gate.consumeDeferredMapResume(activePresenter: .map, sessionIsCurrent: true, hasConsented: true))

        // Deterministic seeded state-machine property test (500 steps).
        var rng: UInt64 = 0x5A77_7200_C0DE_1001
        func nextInt(_ upperBound: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(upperBound))
        }

        var activePresenter: UnifiedAIConsentGate.Presenter = .map
        var sessionIsCurrent = true
        var hasConsented = false
        var expectedEnqueuedToken: Int? = nil
        var resumedTokens = Set<Int>()

        for step in 0..<500 {
            switch nextInt(10) {
            case 0, 1:
                let token = step
                let raw = nextInt(5) == 0 ? "   " : "query-\(token)"
                let accepted = gate.enqueue(rawQuery: raw, presenter: activePresenter, resetConversation: step % 2 == 0)
                if accepted {
                    expectedEnqueuedToken = token
                }
            case 2:
                let target: UnifiedAIConsentGate.Presenter = nextInt(2) == 0 ? .map : .search
                let wasTarget = gate.pending?.presenter == target
                gate.setPresented(false, for: target)
                if wasTarget { expectedEnqueuedToken = nil }
            case 3:
                let target: UnifiedAIConsentGate.Presenter = nextInt(2) == 0 ? .map : .search
                let wasTarget = gate.pending?.presenter == target
                gate.dismiss(for: target)
                if wasTarget { expectedEnqueuedToken = nil }
            case 4:
                activePresenter = activePresenter == .map ? .search : .map
                gate.syncActivePresenter(activePresenter)
                if gate.pending == nil { expectedEnqueuedToken = nil }
            case 5:
                sessionIsCurrent.toggle()
            case 6:
                hasConsented.toggle()
            case 7:
                let hadPending = gate.pending
                let result = gate.consumeOnAgree(
                    activePresenter: activePresenter,
                    sessionIsCurrent: sessionIsCurrent,
                    hasConsented: hasConsented
                )
                XCTAssertNil(gate.pending, "consumeOnAgree must always clear pending at step \(step)")
                expectedEnqueuedToken = nil
                if let result {
                    XCTAssertTrue(sessionIsCurrent, "Must never resume when session is stale at step \(step)")
                    XCTAssertTrue(hasConsented, "Must never resume without consent at step \(step)")
                    XCTAssertEqual(result.presenter, activePresenter, "Must never resume cross-presenter at step \(step)")
                    XCTAssertEqual(result, hadPending)
                    let token = Int(result.query.replacingOccurrences(of: "query-", with: ""))!
                    XCTAssertTrue(resumedTokens.insert(token).inserted, "Query token \(token) resumed more than once")
                } else if let hadPending {
                    XCTAssertFalse(
                        sessionIsCurrent && hasConsented && hadPending.presenter == activePresenter,
                        "Valid pending request must resume when session, consent, and presenter match at step \(step)"
                    )
                }
            case 8:
                gate.clear()
                expectedEnqueuedToken = nil
            default:
                // Simulated setPresented(true) from SwiftUI is a no-op.
                gate.setPresented(true, for: activePresenter)
            }

            // Global invariants checked after every single step:
            let mapShown = gate.isPresented(for: .map)
            let searchShown = gate.isPresented(for: .search)
            XCTAssertFalse(mapShown && searchShown, "Both presenters cannot be presented simultaneously at step \(step)")
            if let pending = gate.pending {
                XCTAssertFalse(pending.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertEqual(mapShown, pending.presenter == .map)
                XCTAssertEqual(searchShown, pending.presenter == .search)
                if let expectedEnqueuedToken {
                    XCTAssertEqual(pending.query, "query-\(expectedEnqueuedToken)")
                }
            } else {
                XCTAssertFalse(mapShown)
                XCTAssertFalse(searchShown)
            }
        }
    }

    @MainActor
    func testIsolatedUITestConsentGuardFailsClosed() {
        #if DEBUG && targetEnvironment(simulator) && SAVVY_MAIN_APP
        let validID = UUID().uuidString
        let validArgs = [
            "--uitest-live-review-rail",
            "--uitest-review-demo-offline",
            "--uitest-require-ai-consent",
        ]
        let validEnv = ["SAVE_UI_TEST_STORAGE_ID": validID]

        XCTAssertTrue(
            SaveAIConsentStore.usesIsolatedUITestConsent(
                arguments: validArgs,
                environment: validEnv,
                hasNoActiveIdentity: true
            )
        )
        // Active authenticated session must fail closed.
        XCTAssertFalse(
            SaveAIConsentStore.usesIsolatedUITestConsent(
                arguments: validArgs,
                environment: validEnv,
                hasNoActiveIdentity: false
            )
        )
        // Missing --uitest-require-ai-consent must fail closed.
        XCTAssertFalse(
            SaveAIConsentStore.usesIsolatedUITestConsent(
                arguments: ["--uitest-live-review-rail", "--uitest-review-demo-offline"],
                environment: validEnv,
                hasNoActiveIdentity: true
            )
        )
        // Missing or malformed storage UUID must fail closed.
        XCTAssertFalse(
            SaveAIConsentStore.usesIsolatedUITestConsent(
                arguments: validArgs,
                environment: ["SAVE_UI_TEST_STORAGE_ID": "not-a-uuid"],
                hasNoActiveIdentity: true
            )
        )
        // Unknown --uitest-* flag must fail closed.
        XCTAssertFalse(
            SaveAIConsentStore.usesIsolatedUITestConsent(
                arguments: validArgs + ["--uitest-unknown-flag"],
                environment: validEnv,
                hasNoActiveIdentity: true
            )
        )
        #endif
    }

    @MainActor
    func testAllLocalesDiscloseGoogleGeminiInConsentCopy() {
        for language in AppLanguage.allCases {
            XCTAssertTrue(
                SaveAIConsentCopy.title(language: language).contains("Google Gemini"),
                "Consent title must explicitly name Google Gemini in \(language)"
            )
            XCTAssertTrue(
                SaveAIConsentCopy.summary(language: language).contains("Google Gemini"),
                "Consent summary must explicitly name Google Gemini in \(language)"
            )
            let points = SaveAIConsentCopy.sharedDataPoints(language: language)
            XCTAssertEqual(points.count, 3)
            let summary = SaveAIConsentCopy.summary(language: language)
            XCTAssertTrue(points.allSatisfy { !$0.isEmpty && summary.contains($0) })
            let shared = SaveAIConsentCopy.disclosure(language: language)
            XCTAssertEqual(shared.language.rawValue, language.rawValue)
            XCTAssertEqual(shared.summary, summary)
            XCTAssertFalse(shared.controlNote.isEmpty)
            XCTAssertFalse(shared.privacyPolicyLinkTitle.isEmpty)
            XCTAssertFalse(SaveAIConsentCopy.agreeButtonTitle(language: language).isEmpty)
            XCTAssertFalse(SaveAIConsentCopy.declineButtonTitle(language: language).isEmpty)
            XCTAssertNotNil(SaveAIConsentCopy.reportContentURL(languageCode: language.rawValue))
        }
    }

    @MainActor
    func testSavvyPermissionSheetHeightClampingAndDisclosureLocaleInvariants() {
        // Non-finite, zero, and negative heights fall back to defaultHeight (never collapse to 0).
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(0), SavvyPermissionSheet.defaultHeight)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(-42), SavvyPermissionSheet.defaultHeight)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(.nan), SavvyPermissionSheet.defaultHeight)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(.infinity), SavvyPermissionSheet.defaultHeight)

        // Sub-minimum positive height clamps up to minimumHeight.
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(88.2), SavvyPermissionSheet.minimumHeight)

        // Fractional valid heights round up cleanly.
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(381.1), 382)

        // Viewport maxHeight caps tall Accessibility / landscape content while honoring minimumHeight.
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(720, maxHeight: 540.9), 540)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(720, maxHeight: 120), SavvyPermissionSheet.minimumHeight)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(310, maxHeight: 540), 310)
        XCTAssertEqual(SavvyPermissionSheet.clampedContentHeight(310, maxHeight: .nan), 310)

        // ShareExtensionLanguage <-> AppLanguage disclosure parity across all locales.
        for language in AppLanguage.allCases {
            let sharedLang = ShareExtensionLanguage(rawValue: language.rawValue)
            XCTAssertNotNil(sharedLang, "Missing ShareExtensionLanguage mapping for \(language.rawValue)")
            if let sharedLang {
                let disclosure = SavvyAISharingDisclosure(language: sharedLang)
                XCTAssertTrue(disclosure.summary.contains("Google Gemini"))
                XCTAssertTrue(disclosure.leadMessage.contains("Google Gemini"))
                XCTAssertEqual(disclosure.sharedDataPoints.count, 3)
                XCTAssertEqual(disclosure.detailItems.count, 3)
                XCTAssertTrue(disclosure.detailItems.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.systemImage.isEmpty })
                XCTAssertFalse(disclosure.controlNote.isEmpty)
                XCTAssertFalse(disclosure.privacyPolicyLinkTitle.isEmpty)
                XCTAssertNotNil(SAVEProAccessPolicy.Legal.privacyURL(languageCode: sharedLang.rawValue))
            }
        }
    }

    @MainActor
    func testAppIntentsEnforceAIConsentAndBlockScreenshotCaptureWhenUnconsented() async throws {
        ShareConsentTestURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareConsentTestURLProtocol.self]
        let session = URLSession(configuration: config)

        let unconsentedPlan = await ScreenshotPromptCaptureClient.capturePlan(
            jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]),
            caption: "Simple Kaffa Taipei",
            bearerToken: "test-bearer-token",
            apiBaseURL: "https://api.example.test",
            locale: "en",
            session: session,
            aiConsentCheck: { false }
        )
        XCTAssertNil(unconsentedPlan, "Unconsented screenshot intent must not call Gemini Vision")
        XCTAssertEqual(
            ShareConsentTestURLProtocol.requestCount,
            0,
            "Unconsented ScreenshotPromptCaptureClient.capturePlan must send zero HTTP requests"
        )

        let intentURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SAV-E/Intents/SavePlaceFromURLIntent.swift")
        let intentSource = try String(contentsOf: intentURL, encoding: .utf8)
        XCTAssertTrue(intentSource.contains("guard SaveAIConsentStore.shared.hasConsented else"))
        XCTAssertTrue(intentSource.contains("if SaveAIConsentStore.shared.hasConsented,"))
        XCTAssertTrue(intentSource.contains("aiConsentCheck: @Sendable () -> Bool = { SaveSharedAIConsent.isGranted() }"))
    }

    @MainActor
    func testUnconsentedBackgroundRecoveryAndCaptionExtractionFailClosedWithoutHTTPRequests() async throws {
        ShareConsentTestURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareConsentTestURLProtocol.self]
        let session = URLSession(configuration: config)

        let unconsentedService = SupabaseService(
            apiBaseURL: "https://api.example.test",
            session: session,
            accessTokenProvider: { "test-token" },
            aiConsentCheck: { false }
        )

        // 1. SupabaseService.analyzeSocialCaption must throw consentRequired with zero HTTP requests.
        do {
            _ = try await unconsentedService.analyzeSocialCaption(caption: "Simple Kaffa Taipei", ocrText: nil)
            XCTFail("analyzeSocialCaption must fail closed when AI consent is false")
        } catch let error as SaveAIConsentError {
            XCTAssertEqual(error, .consentRequired)
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 0)

        // 2. SupabaseService.recoverSourceOnlyReviewCandidates must throw consentRequired with zero HTTP requests.
        do {
            _ = try await unconsentedService.recoverSourceOnlyReviewCandidates(captureId: UUID())
            XCTFail("recoverSourceOnlyReviewCandidates must fail closed when AI consent is false")
        } catch let error as SaveAIConsentError {
            XCTAssertEqual(error, .consentRequired)
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 0)

        // 3. MapViewModel.reanalyzeReviewSource must fail closed with consentRequired and zero HTTP requests.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("unconsented-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let map = MapViewModel(
            supabaseService: unconsentedService,
            pendingImportService: PendingPlaceImportService(overrideContainerURL: directory),
            saveLocalVaultService: SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("vault.json")),
            aiConsentCheck: { false },
            usesRemotePersistence: true
        )
        let clue = PlaceReviewCandidate(
            id: UUID(),
            captureId: UUID(),
            name: "Preserved Source Clue",
            address: "",
            city: nil,
            latitude: nil,
            longitude: nil,
            evidence: [],
            confidence: nil,
            missingInfo: ["Analysis pending"],
            status: "source_only",
            createdAt: Date()
        )
        map.reviewCandidates = [clue]
        do {
            _ = try await map.reanalyzeReviewSource(clue)
            XCTFail("reanalyzeReviewSource must fail closed when AI consent is false")
        } catch let error as SaveAIConsentError {
            XCTAssertEqual(error, .consentRequired)
        }
        XCTAssertEqual(ShareConsentTestURLProtocol.requestCount, 0)
        XCTAssertEqual(map.reviewCandidates.map(\.id), [clue.id])

        // 4. Queued analysis_pending clue import skips refineCandidate and recoverImportSource when unconsented.
        let auth = PrivyAuthService.shared
        let previousAuth = auth.authState
        defer { auth.authState = previousAuth }
        auth.authState = .authenticated(userId: "unconsented-owner")

        let captureID = UUID()
        let candidateID = UUID()
        let runID = UUID()
        let orderID = UUID()
        let rowJSON = "{\"id\":\"\(candidateID)\",\"capture_id\":\"\(captureID)\",\"workflow_run_id\":\"\(runID)\",\"name\":\"Preserved Share Clue\",\"status\":\"source_only\",\"missing_info\":[\"Analysis pending\"],\"created_at\":\"2020-01-02T03:04:05Z\"}"
        let workflowJSON = "{\"id\":\"\(runID)\",\"workflow_id\":\"fixture\",\"listing_id\":\"fixture\",\"source_type\":\"social_url\",\"status\":\"pending\",\"evidence_tier\":\"weak\",\"result_evidence_refs\":[],\"result_candidate_refs\":[],\"credit_reserved\":1,\"credit_settlement\":\"pending\"}"
        let workOrderJSON = "{\"id\":\"\(orderID)\",\"workflow_id\":\"fixture\",\"listing_id\":\"fixture\",\"intent\":\"recover\",\"input_type\":\"social_url\",\"evaluator_policy_id\":\"fixture\",\"settlement_mode\":\"fixture\",\"status\":\"pending\"}"
        let receiptJSON = "{\"id\":\"\(UUID())\",\"run_id\":\"\(runID)\",\"workflow_id\":\"fixture\",\"verdict\":\"source_only\",\"settlement\":\"pending\",\"evaluator_summary\":\"fixture\",\"evidence_refs\":[],\"candidate_refs\":[],\"receipt_hash\":\"fixture\",\"anchor_status\":\"none\"}"

        ShareConsentTestURLProtocol.reset()
        ShareConsentTestURLProtocol.customHandler = { request in
            let path = request.url?.path ?? ""
            if path == "/v0/analysis",
               let bodyData = ShareConsentTestURLProtocol.bodyData(from: request),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
               let id = json["id"] as? String {
                return (200, "{\"analysis_id\":\"\(id)\"}")
            }
            if path.hasSuffix("/captures") && request.httpMethod == "POST" { return (200, "{\"id\":\"\(captureID)\"}") }
            if path.hasSuffix("/work-orders") { return (200, workOrderJSON) }
            if path.hasSuffix("/runs") { return (200, workflowJSON) }
            if path.hasSuffix("/result") { return (200, "{\"run\":\(workflowJSON),\"receipt\":\(receiptJSON)}") }
            if path.hasSuffix("/candidates") {
                if request.httpMethod == "POST" { return (200, rowJSON) }
                return (200, "[\(rowJSON)]")
            }
            return (200, request.httpMethod == "GET" ? "[]" : "{}")
        }
        defer { ShareConsentTestURLProtocol.customHandler = nil }

        final class ForbiddenCaptionAnalyzer: SocialSemanticAnalyzing {
            private let lock = NSLock()
            private var _calls = 0
            var calls: Int { lock.withLock { _calls } }
            private func recordCall() { lock.withLock { _calls += 1 } }
            func analyze(caption: String, ocrText: String?) async -> SocialSemanticResult {
                recordCall()
                return .pending
            }
        }
        let forbiddenAnalyzer = ForbiddenCaptionAnalyzer()
        let queue = PendingPlaceImportService(overrideContainerURL: directory)
        let pendingVault = SaveLocalVaultService(overrideVaultURL: directory.appendingPathComponent("queued-vault.json"))
        queue.restorePendingReviewCandidates([
            PendingReviewCandidate(
                ownerSubject: "unconsented-owner",
                candidateName: "Preserved Share Clue",
                address: "",
                category: "other",
                sourceURL: "https://www.instagram.com/p/unconsented-clue/",
                sourceText: "Simple Kaffa Taipei",
                evidence: [],
                confidence: 0,
                missingInfo: ["Analysis pending"],
                savedAt: Date(),
                isSourceOnly: true,
                reviewState: "analysis_pending"
            )
        ])

        let remoteMap = MapViewModel(
            supabaseService: unconsentedService,
            pendingImportService: queue,
            socialLinkReviewCandidateService: SocialLinkReviewCandidateService(
                socialSemanticAnalyzer: forbiddenAnalyzer,
                metadataSession: session
            ),
            saveLocalVaultService: pendingVault,
            aiConsentCheck: { false },
            usesRemotePersistence: true
        )
        await remoteMap.loadPlaces(force: true)

        XCTAssertTrue(queue.consumePendingReviewCandidates(ownerSubject: "unconsented-owner").isEmpty)
        XCTAssertEqual(forbiddenAnalyzer.calls, 0, "Queued source clue must skip refineCandidate/Gemini extraction when unconsented")
        let forbiddenAIPaths = ShareConsentTestURLProtocol.recordedPaths.filter {
            $0.hasSuffix("/search-recovery") || $0.hasSuffix("/extract-place-clues")
        }
        XCTAssertEqual(forbiddenAIPaths, [], "Queued source clue must never invoke /search-recovery or /extract-place-clues when unconsented")
        XCTAssertEqual(remoteMap.reviewCandidates.map(\.name), ["Preserved Share Clue"])
    }

    @MainActor
    func testReviewerDemoStoreKitOnlyActivatesInSandboxOrXcodeAndFailsClosedInProduction() async {
        XCTAssertEqual(SaveStoreKitService.reviewerDemoOwnerID, ReviewDemo.userId)

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let demoSession = SaveEntitlementSession(generation: 1, owner: ReviewDemo.userId)
        var backendRegisterCalls = 0
        var sandboxFinishCalls = 0
        var xcodeFinishCalls = 0
        var productionFinishCalls = 0

        let sandboxTx = SaveStoreTransaction(
            productID: SAVEProAccessPolicy.ProductID.annual,
            signedRepresentation: "demo.jws.sandbox",
            expirationDate: now.addingTimeInterval(86_400),
            revocationDate: nil,
            transactionID: 1001,
            originalTransactionID: 1001,
            environment: .sandbox,
            finish: { await MainActor.run { sandboxFinishCalls += 1 } }
        )
        let xcodeTx = SaveStoreTransaction(
            productID: SAVEProAccessPolicy.ProductID.monthly,
            signedRepresentation: "demo.jws.xcode",
            expirationDate: now.addingTimeInterval(86_400),
            revocationDate: nil,
            transactionID: 1002,
            originalTransactionID: 1002,
            environment: .xcode,
            finish: { await MainActor.run { xcodeFinishCalls += 1 } }
        )
        let productionTx = SaveStoreTransaction(
            productID: SAVEProAccessPolicy.ProductID.annual,
            signedRepresentation: "demo.jws.production",
            expirationDate: now.addingTimeInterval(86_400),
            revocationDate: nil,
            transactionID: 1003,
            originalTransactionID: 1003,
            environment: .production,
            finish: { await MainActor.run { productionFinishCalls += 1 } }
        )

        let demoSuite = "savvy.storekit.demo.test.\(UUID().uuidString)"
        let demoDefaults = UserDefaults(suiteName: demoSuite)!
        defer { demoDefaults.removePersistentDomain(forName: demoSuite) }

        var currentAppEnv: SaveStoreEnvironment = .sandbox
        var entitlementsToReturn: [SaveStoreTransaction] = [sandboxTx]
        let demoService = SaveStoreKitService(
            registerTransaction: { _ in
                backendRegisterCalls += 1
                throw AuthError.reviewerDemoNoToken
            },
            currentSession: { demoSession },
            readEntitlements: { entitlementsToReturn },
            synchronizePurchases: {},
            purchasingAvailable: { true },
            observeUpdates: false,
            now: { now },
            isReviewerDemo: { true },
            loadAppEnvironment: { currentAppEnv },
            userDefaults: demoDefaults,
            onPurchaseCompletedAnalytics: { _, _, _ in }
        )

        // 0. Pre-purchase AppTransaction environment gate allows ONLY .sandbox / .xcode.
        currentAppEnv = .sandbox
        let allowedInSandbox = await demoService.canUseReviewerDemoLocalStoreKit(for: demoSession)
        XCTAssertTrue(allowedInSandbox)
        currentAppEnv = .xcode
        let allowedInXcode = await demoService.canUseReviewerDemoLocalStoreKit(for: demoSession)
        XCTAssertTrue(allowedInXcode)
        currentAppEnv = .production
        let allowedInProduction = await demoService.canUseReviewerDemoLocalStoreKit(for: demoSession)
        XCTAssertFalse(allowedInProduction, "Reviewer Demo must never open tokenless purchase in Production")
        currentAppEnv = .unknown
        let allowedInUnknown = await demoService.canUseReviewerDemoLocalStoreKit(for: demoSession)
        XCTAssertFalse(allowedInUnknown, "Reviewer Demo must fail closed when AppTransaction environment is unknown")

        // 1. Direct purchase activation in Sandbox and Xcode succeeds locally without backend token sync,
        //    while keeping `serverVerifiedTier` strictly nil (server-authoritative only).
        let sandboxOutcome = await demoService.activate(sandboxTx, for: demoSession)
        XCTAssertEqual(sandboxOutcome, .success)
        XCTAssertEqual(backendRegisterCalls, 0)
        XCTAssertEqual(sandboxFinishCalls, 1)
        XCTAssertNil(demoService.serverVerifiedTier, "Client-only Sandbox observation must never populate serverVerifiedTier")
        XCTAssertEqual(demoService.locallyObservedTier, .pro)

        let xcodeOutcome = await demoService.activate(xcodeTx, for: demoSession)
        XCTAssertEqual(xcodeOutcome, .success)
        XCTAssertEqual(xcodeFinishCalls, 1)
        XCTAssertNil(demoService.serverVerifiedTier)

        // 2. Restore Purchases in Reviewer Demo syncs Sandbox currentEntitlements cleanly without touching serverVerifiedTier.
        entitlementsToReturn = [sandboxTx]
        let restoreOutcome = await demoService.restorePurchases()
        XCTAssertEqual(restoreOutcome, .success)
        XCTAssertEqual(backendRegisterCalls, 0)
        XCTAssertNil(demoService.serverVerifiedTier)
        XCTAssertEqual(demoService.locallyObservedTier, .pro)

        // 3. Production transaction in Reviewer Demo MUST fail closed: never finish, never grant Pro.
        entitlementsToReturn = [productionTx]
        let prodOutcome = await demoService.activate(productionTx, for: demoSession)
        if case .failed = prodOutcome {
            // Expected
        } else {
            XCTFail("Production transaction in Reviewer Demo must fail closed, got \(prodOutcome)")
        }
        XCTAssertEqual(productionFinishCalls, 0, "Production transaction must remain unfinished so a real account can bind/recover it")
        XCTAssertEqual(backendRegisterCalls, 0)
        XCTAssertNil(demoService.serverVerifiedTier)

        let prodRestoreOutcome = await demoService.restorePurchases()
        if case .failed = prodRestoreOutcome {
            // Expected
        } else {
            XCTFail("Production restore in Reviewer Demo must fail closed, got \(prodRestoreOutcome)")
        }
        XCTAssertEqual(productionFinishCalls, 0)
        XCTAssertNil(demoService.serverVerifiedTier)
        XCTAssertEqual(demoService.locallyObservedTier, .free)
        XCTAssertTrue(demoService.purchasedProductIDs.isEmpty)

        // 4. Expired Sandbox transactions in Reviewer Demo must NOT grant Pro.
        let expiredTx = SaveStoreTransaction(
            productID: SAVEProAccessPolicy.ProductID.annual,
            signedRepresentation: "demo.jws.expired",
            expirationDate: now.addingTimeInterval(-60),
            revocationDate: nil,
            transactionID: 1004,
            originalTransactionID: 1004,
            environment: .sandbox,
            finish: {}
        )
        let expiredOutcome = await demoService.activate(expiredTx, for: demoSession)
        if case .failed = expiredOutcome {
            // Expected
        } else {
            XCTFail("Expired Reviewer Demo transaction must fail, got \(expiredOutcome)")
        }
        XCTAssertNil(demoService.serverVerifiedTier)
        XCTAssertEqual(demoService.locallyObservedTier, .free)

        // 5. Real accounts (isReviewerDemo == false) MUST still call backend registration even in Sandbox.
        let realSession = SaveEntitlementSession(generation: 2, owner: "did:privy:real-user")
        var realBackendCalls = 0
        let realService = SaveStoreKitService(
            registerTransaction: { _ in
                realBackendCalls += 1
                throw URLError(.notConnectedToInternet)
            },
            currentSession: { realSession },
            readEntitlements: { [sandboxTx] },
            synchronizePurchases: {},
            purchasingAvailable: { true },
            observeUpdates: false,
            now: { now },
            isReviewerDemo: { false },
            loadAppEnvironment: { .sandbox },
            userDefaults: demoDefaults,
            onPurchaseCompletedAnalytics: { _, _, _ in }
        )
        let realAllowedDemo = await realService.canUseReviewerDemoLocalStoreKit(for: realSession)
        XCTAssertFalse(realAllowedDemo)
        let realOutcome = await realService.activate(sandboxTx, for: realSession)
        if case .failed = realOutcome {
            // Expected: real account must never self-grant Pro without backend registration
        } else {
            XCTFail("Real account activation must fail when backend registration fails, got \(realOutcome)")
        }
        XCTAssertEqual(realBackendCalls, 1)
        XCTAssertNil(realService.serverVerifiedTier)
    }

    private static func makeAnnualPlan(isEligibleForIntroOffer: Bool = true) -> SavvyPaywallPlan {
        let format = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        let annual = Decimal(string: "39.99")!
        let monthly = Decimal(string: "6.99")!
        return SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.annual,
            price: annual,
            displayPrice: annual.formatted(format),
            formatStyle: format,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .year,
            freeTrialDays: 7,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            monthlyReferencePrice: monthly
        )
    }

    private static func makeMonthlyPlan() -> SavvyPaywallPlan {
        let format = Decimal.FormatStyle.Currency(code: "USD", locale: Locale(identifier: "en_US"))
        let monthly = Decimal(string: "6.99")!
        return SavvyPaywallPlan.make(
            id: SAVEProAccessPolicy.ProductID.monthly,
            price: monthly,
            displayPrice: monthly.formatted(format),
            formatStyle: format,
            renewalPeriodCount: 1,
            renewalPeriodUnit: .month,
            freeTrialDays: nil,
            monthlyReferencePrice: monthly
        )
    }
}

// MARK: - Deterministic Mock Trial Reminder Scheduler

@MainActor
private final class MockTrialReminderScheduler: SavvyTrialReminderScheduling {
    struct ScheduledCall: Equatable {
        let trialDays: Int
        let language: AppLanguage
    }

    var shouldSucceed = true
    private(set) var scheduledCalls: [ScheduledCall] = []
    private(set) var cancelCalls = 0

    @discardableResult
    func scheduleReminder(trialDays: Int, language: AppLanguage) async -> Bool {
        scheduledCalls.append(ScheduledCall(trialDays: trialDays, language: language))
        return shouldSucceed
    }

    func cancelReminder() async {
        cancelCalls += 1
    }
}

// MARK: - Deterministic Mock Store Client

@MainActor
private final class MockPaywallStoreClient: SavvyPaywallStoreClient {
    var currentTier: SaveProTier
    var isPurchasingAvailable: Bool
    var plans: [SavvyPaywallPlan]
    var loadError: Error?
    var purchaseOutcome: SaveStoreKitService.PurchaseOutcome
    var restoreOutcome: SaveStoreKitService.PurchaseOutcome
    var hasPendingPurchaseProvider: ((String, String?) -> Bool)?
    var onPurchaseStarted: ((String) -> Void)?

    private(set) var loadCalls = 0
    private(set) var purchaseCalls = 0
    private(set) var restoreCalls = 0

    init(
        currentTier: SaveProTier = .free,
        isPurchasingAvailable: Bool = true,
        plans: [SavvyPaywallPlan] = [],
        loadError: Error? = nil,
        purchaseOutcome: SaveStoreKitService.PurchaseOutcome = .success,
        restoreOutcome: SaveStoreKitService.PurchaseOutcome = .success,
        hasPendingPurchaseProvider: ((String, String?) -> Bool)? = nil
    ) {
        self.currentTier = currentTier
        self.isPurchasingAvailable = isPurchasingAvailable
        self.plans = plans
        self.loadError = loadError
        self.purchaseOutcome = purchaseOutcome
        self.restoreOutcome = restoreOutcome
        self.hasPendingPurchaseProvider = hasPendingPurchaseProvider
    }

    func loadPlans() async throws -> [SavvyPaywallPlan] {
        loadCalls += 1
        if let loadError {
            throw loadError
        }
        return plans
    }

    func purchase(productID: String) async -> SaveStoreKitService.PurchaseOutcome {
        purchaseCalls += 1
        onPurchaseStarted?(productID)
        return purchaseOutcome
    }

    func restorePurchases() async -> SaveStoreKitService.PurchaseOutcome {
        restoreCalls += 1
        return restoreOutcome
    }

    func hasPendingPurchase(productID: String, owner: String?) -> Bool {
        hasPendingPurchaseProvider?(productID, owner) ?? false
    }
}

@MainActor
private final class TimeoutThenRecoverPaywallStoreClient: SavvyPaywallStoreClient {
    let currentTier: SaveProTier = .free
    let isPurchasingAvailable = true
    private let timeoutNanoseconds: UInt64
    private let onAttempt: @MainActor (Int) async throws -> [SavvyPaywallPlan]
    private var attempts = 0

    init(
        timeoutNanoseconds: UInt64,
        onAttempt: @escaping @MainActor (Int) async throws -> [SavvyPaywallPlan]
    ) {
        self.timeoutNanoseconds = timeoutNanoseconds
        self.onAttempt = onAttempt
    }

    func loadPlans() async throws -> [SavvyPaywallPlan] {
        attempts += 1
        let currentAttempt = attempts
        do {
            return try await SaveStoreKitService.fetchProductsWithSingleRetry(
                delayNanoseconds: 1_000_000,
                attemptTimeoutNanoseconds: timeoutNanoseconds
            ) {
                try await self.onAttempt(currentAttempt)
            }
        } catch SaveStoreKitProductLoadError.timedOut {
            throw SavvyPaywallLoadError.storeUnavailable("Loading subscription options timed out.")
        }
    }

    func purchase(productID: String) async -> SaveStoreKitService.PurchaseOutcome { .userCancelled }
    func restorePurchases() async -> SaveStoreKitService.PurchaseOutcome { .unavailable }
}

private final class ShareConsentTestURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _requestCount = 0
    nonisolated(unsafe) private static var _recordedPaths: [String] = []
    nonisolated(unsafe) static var customHandler: ((URLRequest) -> (Int, String))?

    static var requestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _requestCount
    }

    static var recordedPaths: [String] {
        lock.lock(); defer { lock.unlock() }
        return _recordedPaths
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        _requestCount = 0
        _recordedPaths = []
        customHandler = nil
    }

    static func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._requestCount += 1
        Self._recordedPaths.append(request.url?.path ?? "")
        let handler = Self.customHandler
        Self.lock.unlock()

        let url = request.url ?? URL(string: "https://api.example.test/v0/share-extension/analyze")!
        let (status, payload) = handler?(request) ?? (200, #"{"owner_subject":"did:privy:owner","semanticStatus":"ready","candidates":[]}"#)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let body = Data(payload.utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
