import SwiftUI

/// Full-bleed editorial Savvy Pro paywall (`SaveBrandUI`, adaptive Light + Dark).
///
/// Honors commercial truth: Free = `SAVEProAccessPolicy.freeSavedPlaceLimit` saved places;
/// Pro = Unlimited saved places. Never auto-presents at launch, never grants Pro locally
/// without StoreKit + backend confirmation, and never hardcodes storefront pricing.
struct SavvyPaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var viewModel: SavvyPaywallViewModel

    private let onDismiss: (() -> Void)?
    private let onPurchaseSuccess: (() -> Void)?

    init(
        trigger: SavvyPaywallTrigger,
        storeClient: (any SavvyPaywallStoreClient)? = nil,
        onDismiss: (() -> Void)? = nil,
        onPurchaseSuccess: (() -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: SavvyPaywallViewModel(
                trigger: trigger,
                client: storeClient
            )
        )
        self.onDismiss = onDismiss
        self.onPurchaseSuccess = onPurchaseSuccess
    }

    private var isPurchased: Bool {
        if case .purchased = viewModel.state { return true }
        return false
    }

    var body: some View {
        GeometryReader { proxy in
            let viewportWidth = proxy.size.width.isFinite ? max(0, proxy.size.width) : 0
            let viewportHeight = proxy.size.height.isFinite ? max(0, proxy.size.height) : 0
            let safeTop = proxy.safeAreaInsets.top.isFinite ? max(0, proxy.safeAreaInsets.top) : 0
            let safeBottom = proxy.safeAreaInsets.bottom.isFinite ? max(0, proxy.safeAreaInsets.bottom) : 0
            let fullHeight = viewportHeight + safeTop + safeBottom
            let heroHeight = SavvyPaywallLayoutMetrics.heroHeight(
                fullHeight: fullHeight,
                safeTop: safeTop
            )
            let bottomPadding = SavvyPaywallLayoutMetrics.bottomContentPadding(safeBottom: safeBottom)

            ZStack(alignment: .topTrailing) {
                Color.white
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        SavvyPaywallEditorialHero(
                            width: viewportWidth,
                            height: heroHeight,
                            isPurchased: isPurchased
                        )

                        VStack(alignment: .leading, spacing: 12) {
                            if isPurchased {
                                SavvyPaywallPurchasedSection(onDone: dismissPaywall)
                                    .padding(.top, SaveSpace.xs)
                            } else {
                                headerSection

                                SavvyPaywallEditorialBenefits()

                                offerSection

                                if let banner = viewModel.statusBanner {
                                    SavvyPaywallStatusBanner(banner: banner)
                                }

                                bottomActionsSection
                            }
                        }
                        .padding(.horizontal, SaveLayout.screenMargin)
                        .padding(.top, -10)
                        .padding(.bottom, bottomPadding)
                        .frame(width: viewportWidth, alignment: .leading)
                    }
                    .frame(width: viewportWidth, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .ignoresSafeArea(edges: .top)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("savvyPaywall.scroll")

                // Always-visible floating frosted close control in top-right safe area
                SavvyPaywallFloatingCloseButton(
                    isDismissDisabled: viewModel.isDismissDisabled,
                    onClose: dismissPaywall
                )
                .padding(.trailing, SaveSpace.md)
                .padding(.top, SaveSpace.xs)
            }
            .frame(width: viewportWidth, height: viewportHeight)
        }
        .foregroundStyle(Color(hex: "111111"))
        .presentationBackground(Color.white)
        .preferredColorScheme(.light)
        .interactiveDismissDisabled(viewModel.isDismissDisabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvyPaywall.root")
        .task {
            viewModel.trackViewedIfNeeded()
            await viewModel.loadIfNeeded()
        }
        .onDisappear {
            viewModel.trackDismissedIfNeeded()
        }
    }

    // MARK: - Editorial Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let limitBadge = viewModel.limitBadgeText(language: languageSettings.language) {
                HStack(spacing: 5) {
                    Image(systemName: "bookmark.fill")
                        .font(.caption2.weight(.bold))
                    Text(limitBadge)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(SavvyPaywallEditorialColors.coral.opacity(colorScheme == .dark ? 0.18 : 0.12))
                )
                .accessibilityIdentifier("savvyPaywall.limitBadge")
            } else {
                Text("SAVVY PRO")
                    .font(.caption.weight(.bold))
                    .tracking(1.6)
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)
            }

            Text(viewModel.headline(language: languageSettings.language))
                .font(.title.weight(.bold))
                .foregroundStyle(Color(hex: "111111"))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("savvyPaywall.headline")

            Text(viewModel.subtitle(language: languageSettings.language))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color(hex: "6E6E73"))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("savvyPaywall.subtitle")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - State-Driven Offer Section

    @ViewBuilder
    private var offerSection: some View {
        switch viewModel.state {
        case .loading:
            SavvyPaywallLoadingSkeleton(
                accessibilityLabelText: languageSettings.localized(
                    english: "Loading subscription options…",
                    traditionalChinese: "正在載入訂閱方案…",
                    simplifiedChinese: "正在加载订阅方案…",
                    japanese: "プランを読み込み中…",
                    korean: "구독 플랜 불러오는 중…"
                )
            )

        case .unavailable(let message):
            unavailableSection(message: message)

        case .loaded(let plans, let selectedPlanID),
             .purchasing(let plans, let selectedPlanID):
            VStack(alignment: .leading, spacing: 8) {
                planTilesGrid(plans: plans, selectedPlanID: selectedPlanID)

                if let activePlan = plans.first(where: { $0.id == selectedPlanID }) ?? plans.first {
                    if let trialDays = activePlan.freeTrialDays, trialDays > 0 {
                        SavvyPaywallTrialReassuranceStrip(trialDays: trialDays)
                            .padding(.top, 2)
                    }

                    Text(SavvyPaywallRenewalCopy.disclosure(
                        for: activePlan,
                        language: languageSettings.language
                    ))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(SavvyPaywallEditorialColors.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("savvyPaywall.renewal.\(activePlan.id)")
                }
            }

        case .purchased:
            EmptyView()
        }
    }

    @ViewBuilder
    private func planTilesGrid(plans: [SavvyPaywallPlan], selectedPlanID: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize || plans.count != 2 {
            VStack(spacing: 10) {
                ForEach(plans) { plan in
                    planTile(plan, isSelected: plan.id == selectedPlanID)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                ForEach(plans) { plan in
                    planTile(plan, isSelected: plan.id == selectedPlanID)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func planTile(_ plan: SavvyPaywallPlan, isSelected: Bool) -> some View {
        SavvyPaywallPlanTile(
            plan: plan,
            isSelected: isSelected,
            isDisabled: viewModel.isPurchasing || viewModel.isRestoring,
            onSelect: {
                SaveHaptics.select()
                if reduceMotion {
                    viewModel.selectPlan(plan.id)
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        viewModel.selectPlan(plan.id)
                    }
                }
            }
        )
    }

    private func unavailableSection(message: String) -> some View {
        let headingEnglish = "Plans are unavailable right now"
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDuplicateHeading = trimmed.isEmpty
            || trimmed.caseInsensitiveCompare(headingEnglish) == .orderedSame
            || trimmed.caseInsensitiveCompare("\(headingEnglish).") == .orderedSame

        let englishBody = isDuplicateHeading
            ? "Check your connection and try again, or continue with Free (\(SAVEProAccessPolicy.freeSavedPlaceLimit) places)."
            : "\(trimmed) Check your connection or continue with Free (\(SAVEProAccessPolicy.freeSavedPlaceLimit) places)."

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                Text(languageSettings.localized(
                    english: headingEnglish,
                    traditionalChinese: "目前無法載入訂閱方案",
                    simplifiedChinese: "当前无法加载订阅方案",
                    japanese: "現在プランを読み込めません",
                    korean: "지금은 플랜을 불러올 수 없습니다"
                ))
                .font(.headline.weight(.bold))
                .foregroundStyle(SavvyPaywallEditorialColors.ink)
            }

            Text(languageSettings.localized(
                english: englishBody,
                traditionalChinese: "請檢查網路連線後再試一次，或先使用免費版（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點）。",
                simplifiedChinese: "请检查网络连接后再试一次，或先使用免费版（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点）。",
                japanese: "通信環境を確認してもう一度お試しいただくか、無料プラン（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 件）をそのままご利用ください。",
                korean: "네트워크 연결을 확인한 뒤 다시 시도하거나 무료 플랜(\(SAVEProAccessPolicy.freeSavedPlaceLimit)곳)을 계속 이용해 주세요."
            ))
            .font(.subheadline)
            .foregroundStyle(SavvyPaywallEditorialColors.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, SaveSpace.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("savvyPaywall.unavailable")
    }

    // MARK: - Bottom Action Cluster

    private var bottomActionsSection: some View {
        VStack(spacing: 6) {
            switch viewModel.state {
            case .loaded, .purchasing:
                primaryCTAButton
                if let trialDays = viewModel.selectedPlan?.freeTrialDays, trialDays > 0 {
                    Text(SavvyPaywallRenewalCopy.trialCancelReassurance(language: languageSettings.language))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                        .accessibilityIdentifier("savvyPaywall.trialReassurance")
                }
            case .unavailable:
                retryButton
            case .loading:
                Capsule()
                    .fill(SavvyPaywallEditorialColors.card)
                    .frame(maxWidth: .infinity, minHeight: 54, maxHeight: 54)
                    .accessibilityHidden(true)
            case .purchased:
                EmptyView()
            }

            continueFreeButton

            SavvyPaywallLegalFooter(
                isRestoring: viewModel.isRestoring,
                isDisabled: viewModel.isPurchasing,
                onRestore: handleRestore
            )
        }
        .padding(.top, 2)
    }

    private var primaryCTAButton: some View {
        Button(action: handlePurchase) {
            HStack(spacing: SaveSpace.sm) {
                Spacer(minLength: 0)

                if viewModel.isPurchasing {
                    ProgressView()
                        .tint(Color.white)
                    Text(languageSettings.localized(
                        english: "Confirming…",
                        traditionalChinese: "確認中…",
                        simplifiedChinese: "确认中…",
                        japanese: "確認中…",
                        korean: "확인 중…"
                    ))
                    .font(.headline.weight(.bold))
                } else {
                    Text(viewModel.primaryCTATitle(language: languageSettings.language))
                        .font(.headline.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if !viewModel.isPurchasing {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .black))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color(hex: "111111"), in: Capsule())
            .shadow(
                color: Color.black.opacity(0.16),
                radius: 12,
                y: 5
            )
            .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: true)
        .disabled(viewModel.isPurchasing || viewModel.isRestoring)
        .opacity(viewModel.isRestoring ? 0.6 : 1)
        .accessibilityIdentifier("savvyPaywall.cta")
    }

    private var retryButton: some View {
        Button {
            SaveHaptics.tap()
            Task { await viewModel.retry() }
        } label: {
            HStack(spacing: SaveSpace.xs) {
                Spacer(minLength: 0)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .bold))
                Text(languageSettings.localized(
                    english: "Try again",
                    traditionalChinese: "再試一次",
                    simplifiedChinese: "再试一次",
                    japanese: "もう一度試す",
                    korean: "다시 시도"
                ))
                    .font(.headline.weight(.bold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color(hex: "111111"), in: Capsule())
            .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: true)
        .accessibilityIdentifier("savvyPaywall.retry")
    }

    private var continueFreeButton: some View {
        Button(action: dismissPaywall) {
            Text(languageSettings.localized(
                english: "Continue with Free (\(SAVEProAccessPolicy.freeSavedPlaceLimit) places)",
                traditionalChinese: "繼續使用免費版（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點）",
                simplifiedChinese: "继续使用免费版（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点）",
                japanese: "無料版で続ける（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 件まで）",
                korean: "무료 버전으로 계속하기 (\(SAVEProAccessPolicy.freeSavedPlaceLimit)곳)"
            ))
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .foregroundStyle(SavvyPaywallEditorialColors.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .disabled(viewModel.isDismissDisabled)
        .opacity(viewModel.isDismissDisabled ? 0.35 : 1)
        .accessibilityIdentifier("savvyPaywall.continueFree")
    }

    // MARK: - Actions

    private func dismissPaywall() {
        guard !viewModel.isDismissDisabled else { return }
        SaveHaptics.tap()
        viewModel.trackDismissedIfNeeded()
        onDismiss?()
        dismiss()
    }

    private func handlePurchase() {
        SaveHaptics.tap()
        Task {
            let succeeded = await viewModel.purchaseSelected()
            if succeeded {
                SaveHaptics.stamp()
                onPurchaseSuccess?()
            } else if viewModel.statusBanner?.kind == .error {
                SaveHaptics.warning()
            }
        }
    }

    private func handleRestore() {
        SaveHaptics.tap()
        Task {
            let restored = await viewModel.restorePurchases()
            if restored {
                SaveHaptics.stamp()
                onPurchaseSuccess?()
            } else if viewModel.statusBanner?.kind == .error {
                SaveHaptics.warning()
            }
        }
    }
}

/// Pure vertical layout geometry for `SavvyPaywallView` so the legal footer keeps
/// comfortable breathing room above the home indicator on iPhone 14-18 Pro and never
/// clips on compact or large-text viewports.
enum SavvyPaywallLayoutMetrics {
    static func heroHeight(fullHeight: CGFloat, safeTop: CGFloat) -> CGFloat {
        let safeFullHeight = fullHeight.isFinite ? max(0, fullHeight) : 0
        let safeTopInset = safeTop.isFinite ? max(0, safeTop) : 0
        let proportional = min(max(safeFullHeight * 0.31, 240), 296)
        let minBelowStatusBar = safeTopInset + 206
        return min(max(proportional, minBelowStatusBar), 300)
    }

    static func bottomContentPadding(safeBottom: CGFloat) -> CGFloat {
        let inset = safeBottom.isFinite ? max(0, safeBottom) : 0
        return max(inset + SaveSpace.md, SaveSpace.lg)
    }
}

private struct SavvyPaywallLoadingSkeleton: View {
    let accessibilityLabelText: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                skeletonTile
                skeletonTile
            }
            Capsule()
                .fill(SavvyPaywallEditorialColors.card)
                .frame(width: 210, height: 12)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 2)
        }
        .opacity(reduceMotion ? 0.72 : (pulse ? 0.45 : 0.85))
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
            value: pulse
        )
        .onAppear {
            if !reduceMotion { pulse = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityIdentifier("savvyPaywall.loading")
    }

    private var skeletonTile: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(Color.black.opacity(0.08))
                .frame(width: 56, height: 12)
            Capsule()
                .fill(Color.black.opacity(0.10))
                .frame(width: 84, height: 22)
            Capsule()
                .fill(Color.black.opacity(0.06))
                .frame(width: 72, height: 11)
            Spacer(minLength: 4)
            Capsule()
                .fill(Color.black.opacity(0.06))
                .frame(width: 96, height: 10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(SavvyPaywallEditorialColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(SavvyPaywallEditorialColors.hairline, lineWidth: 1)
        )
    }
}

#if DEBUG
#Preview("Paywall v2 · Passport (Light)") {
    SavvyPaywallView(
        trigger: .passport,
        storeClient: SavvyPaywallPreviewClient.loaded
    )
    .environment(\.colorScheme, .light)
}

#Preview("Paywall v2 · Passport (Dark)") {
    SavvyPaywallView(
        trigger: .passport,
        storeClient: SavvyPaywallPreviewClient.loaded
    )
    .environment(\.colorScheme, .dark)
}

#Preview("Paywall v2 · Limit") {
    SavvyPaywallView(
        trigger: .savedPlaceLimit(currentCount: SAVEProAccessPolicy.freeSavedPlaceLimit),
        storeClient: SavvyPaywallPreviewClient.loaded
    )
}

#Preview("Paywall v2 · Onboarding (繁體中文)") {
    let settings = AppLanguageSettings()
    settings.language = .traditionalChinese
    return SavvyPaywallView(
        trigger: .onboardingOffer,
        storeClient: SavvyPaywallPreviewClient.loaded
    )
    .environment(\.appLanguageSettings, settings)
}

#Preview("Paywall v2 · Loading") {
    SavvyPaywallView(
        trigger: .passport,
        storeClient: SavvyPaywallPreviewClient.loading
    )
}

#Preview("Paywall v2 · Unavailable") {
    SavvyPaywallView(
        trigger: .passport,
        storeClient: SavvyPaywallPreviewClient.unavailable
    )
}

#Preview("Paywall v2 · Purchased") {
    SavvyPaywallView(
        trigger: .passport,
        storeClient: SavvyPaywallPreviewClient.purchased
    )
}
#endif
