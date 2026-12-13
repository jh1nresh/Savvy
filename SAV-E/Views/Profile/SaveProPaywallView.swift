#if DEBUG
import StoreKit
import SwiftUI

/// Pro paywall — Doodle v2 full-screen modal (DESIGN eade369).
///
/// Opened from Settings / Passport, or from the 51st-save gate. Never
/// automatic, never at launch. Exhausted model allowance is a neutral
/// notice, not this sheet. `SaveEntitlementStore.shouldPresentPaywall`
/// stays false for allowance refusals.
///
/// Pro v1 names one benefit: unlimited saved places. Quota headlines,
/// itinerary planning, and collectible extras stay off this screen.
/// Product IDs and purchase / restore logic are unchanged.
///
/// App Store review requirements that must stay on this screen: Restore
/// Purchases, EULA link, privacy policy link, renewal period, cancellation path.
private enum PaywallEditsPalette {
    static let canvas = Color.white
    static let card = Color(hex: "F2F2F5")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "66666B")
    static let hairline = Color.black.opacity(0.08)
    static let subtleLine = Color(hex: "E3E3E8")
    static let blushFill = Color(hex: "FCDDEA")
    static let blushInk = Color(hex: "5E2340")
}

struct SaveProPaywallView: View {
    enum Trigger: Equatable {
        /// Settings Pro row. Neutral copy, no save count.
        case settings
        /// Passport Pro row. Same neutral copy as settings (#293 name).
        case passport
        /// The 51st save. Names the free 50-place allowance.
        case savedPlacesCap
        /// A free save was parked in Unplaced because the 50-place cap is full.
        case savedPlaceLimit
    }

    let trigger: Trigger

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var languageSettings

    @State private var storeKit = SaveStoreKitService.shared
    @State private var selectedProductID: String = SAVEProAccessPolicy.ProductID.annual
    @State private var isPurchasing = false
    @State private var statusMessage: String?
    @State private var didFinishProductLoad = false

    var body: some View {
        ZStack {
            PaywallEditsPalette.canvas
                .ignoresSafeArea()

            // Contain-on-ScrollView still dropped paywall.scroll on
            // AccessibilityXXXL and SE (run 40055307655). Keep the
            // identifier on a VStack wrapper, not the ScrollView.
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        topBar
                        hero
                            .padding(.top, SaveSpace.xs)
                        headline
                            .padding(.top, SaveSpace.lg)
                        freeTierLine
                            .padding(.top, SaveSpace.xs)
                        benefitRow
                            .padding(.top, SaveSpace.md)
                        savedNote
                            .padding(.top, SaveSpace.xs)
                        offers
                            .padding(.top, SaveSpace.md)
                        if let statusMessage {
                            Text(statusMessage)
                                .font(SaveAtlasType.body(13))
                                .foregroundStyle(SaveAtlasPalette.coral)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, SaveSpace.xs)
                        }
                        legalFooter
                            .padding(.top, SaveSpace.sm)
                    }
                    .padding(.horizontal, SaveLayout.screenMargin)
                    .padding(.bottom, SaveSpace.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("paywall.scroll")
        }
        .preferredColorScheme(.light)
        .environment(\.colorScheme, .light)
        .presentationBackground(PaywallEditsPalette.canvas)
        .interactiveDismissDisabled(isPurchasing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("paywall.root")
        .accessibilityValue(showsSavedPlaceNote ? "savedPlacesCap" : "settings")
        .task {
            await refreshProducts()
        }
    }

    private var topBar: some View {
        ZStack {
            Text("Savvy")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(PaywallEditsPalette.blushInk)
                .frame(width: 40, height: 40)
                .background(PaywallEditsPalette.blushFill, in: Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.06), lineWidth: 0.5))
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button {
                    SaveHaptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PaywallEditsPalette.ink)
                        .frame(width: 36, height: 36)
                        .background(PaywallEditsPalette.card, in: Circle())
                        .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("paywall.close")
                Spacer(minLength: 0)
            }
        }
        .frame(height: SaveLayout.minTap)
    }

    private var hero: some View {
        SaveDoodlePaywallHero()
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(PaywallEditsPalette.hairline, lineWidth: 0.75)
            }
            .accessibilityHidden(true)
    }

    private var headline: some View {
        SaveDisplayTitle(
            text: languageSettings.localized(
                english: "Save every place you love",
                traditionalChinese: "想去的地方，全部存下",
                simplifiedChinese: "想去的地方，全部存下",
                japanese: "好きな場所を、すべて残そう",
                korean: "마음에 든 모든 장소를 저장하세요"
            ),
            pointSize: 34,
            relativeTo: .title
        )
        .padding(.horizontal, 6)
        .overlay {
            PaywallEditsPalette.ink.blendMode(.sourceAtop)
        }
        .compositingGroup()
        .padding(.leading, -6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("paywall.header")
    }

    /// One free-tier sentence on every entry. The cap-reached `savedNote`
    /// is separate and must not repeat this line.
    private var freeTierLine: some View {
        Text(languageSettings.localized(
            english: "Free: \(SAVEProAccessPolicy.freeSavedPlaceLimit) places",
            traditionalChinese: "免費：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點",
            simplifiedChinese: "免费：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点",
            japanese: "無料：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 件まで",
            korean: "무료: \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳"
        ))
        .font(SaveAtlasType.body(15))
        .foregroundStyle(PaywallEditsPalette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var benefitRow: some View {
        let title = languageSettings.localized(
            english: "Unlimited saved places",
            traditionalChinese: "無限收藏地點",
            simplifiedChinese: "无限收藏地点",
            japanese: "場所を無制限に保存",
            korean: "장소 무제한 저장"
        )
        return HStack(spacing: SaveLayout.stickerToText) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PaywallEditsPalette.ink)
                .frame(width: 32, height: 32)
                .background(PaywallEditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(SaveAtlasType.strong(17))
                .foregroundStyle(PaywallEditsPalette.ink)
            Spacer(minLength: 0)
        }
        .frame(height: 40)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall.benefit.unlimited")
        .accessibilityLabel(title)
    }

    private var showsSavedPlaceNote: Bool {
        if trigger == .savedPlaceLimit { return true }
        return trigger == .savedPlacesCap
    }

    @ViewBuilder
    private var savedNote: some View {
        if trigger == .savedPlaceLimit {
            Text(languageSettings.localized(
                english: "You've saved \(SAVEProAccessPolicy.freeSavedPlaceLimit) places. Keep going.",
                traditionalChinese: "已存 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點，繼續存下去",
                simplifiedChinese: "已存 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点，继续存下去",
                japanese: "すでに \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件保存しています。このまま続けましょう。",
                korean: "장소 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳을 저장했어요. 계속 모아 보세요."
            ))
            .font(SaveAtlasType.body(15))
            .foregroundStyle(PaywallEditsPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("paywall.savedNote")
        } else if trigger == .savedPlacesCap {
            Text(SaveProPaywallCopy.savedNote(for: trigger, language: languageSettings.language))
            .font(SaveAtlasType.body(15))
            .foregroundStyle(PaywallEditsPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("paywall.savedNote")
        }
    }

    @ViewBuilder
    private var offers: some View {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-show-paywall-retry") {
            retryOffers(
                message: languageSettings.localized(
                    english: "Couldn't load subscription options.",
                    traditionalChinese: "無法載入訂閱方案。",
                    simplifiedChinese: "无法加载订阅方案。",
                    japanese: "サブスクリプションの選択肢を読み込めませんでした。",
                    korean: "구독 옵션을 불러올 수 없습니다."
                )
            )
        } else {
            liveOffers
        }
#else
        liveOffers
#endif
    }

    @ViewBuilder
    private var liveOffers: some View {
        if storeKit.products.isEmpty, !didFinishProductLoad {
            ProgressView()
                .tint(PaywallEditsPalette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .accessibilityIdentifier("paywall.loading")
        } else if storeKit.products.isEmpty {
            unavailableRetry
        } else {
            VStack(spacing: SaveSpace.sm) {
                planCards(products: storeKit.products)
                continueButton
            }
        }
    }

    private var unavailableRetry: some View {
        VStack(alignment: .leading, spacing: SaveSpace.sm) {
            Text(languageSettings.localized(
                english: "Plans are unavailable right now.",
                traditionalChinese: "目前無法載入方案",
                simplifiedChinese: "目前无法加载方案",
                japanese: "現在プランを読み込めません。",
                korean: "지금은 플랜을 불러올 수 없습니다."
            ))
            .font(SaveAtlasType.body(15))
            .foregroundStyle(PaywallEditsPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("paywall.unavailable")

            Button {
                Task { await refreshProducts() }
            } label: {
                Text(languageSettings.localized(
                    english: "Retry",
                    traditionalChinese: "再試一次",
                    simplifiedChinese: "重试",
                    japanese: "再試行",
                    korean: "다시 시도"
                ))
                    .font(SaveAtlasType.strong(17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        PaywallEditsPalette.ink,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("paywall.retry")
        }
    }

    @ViewBuilder
    private func retryOffers(message: String) -> some View {
        VStack(alignment: .leading, spacing: SaveSpace.sm) {
            Text(message)
                .font(SaveAtlasType.body(15))
                .foregroundStyle(PaywallEditsPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("paywall.unavailable")

            Button {
                Task { await refreshProducts() }
            } label: {
                Text(languageSettings.localized(
                    english: "Try again",
                    traditionalChinese: "再試一次",
                    simplifiedChinese: "再试一次",
                    japanese: "もう一度試す",
                    korean: "다시 시도"
                ))
                    .font(SaveAtlasType.strong(17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        PaywallEditsPalette.ink,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("paywall.retry")
        }
    }

    private func refreshProducts() async {
        didFinishProductLoad = false
        await storeKit.loadProducts()
        didFinishProductLoad = true
        if storeKit.products.contains(where: { $0.id == SAVEProAccessPolicy.ProductID.annual }) {
            selectedProductID = SAVEProAccessPolicy.ProductID.annual
        } else if storeKit.products.contains(where: { $0.id == SAVEProAccessPolicy.ProductID.monthly }) {
            selectedProductID = SAVEProAccessPolicy.ProductID.monthly
        }
    }

    private func planCards(products: [Product]) -> some View {
        VStack(spacing: SaveSpace.sm) {
            planCard(
                id: SAVEProAccessPolicy.ProductID.annual,
                title: languageSettings.localized(
                    english: "Yearly",
                    traditionalChinese: "年費",
                    simplifiedChinese: "年付",
                    japanese: "年額",
                    korean: "연간"
                ),
                price: priceText(
                    for: SAVEProAccessPolicy.ProductID.annual,
                    products: products
                ),
                sticker: .noodle,
                showsBestValue: true,
                products: products
            )
            planCard(
                id: SAVEProAccessPolicy.ProductID.monthly,
                title: languageSettings.localized(
                    english: "Monthly",
                    traditionalChinese: "月費",
                    simplifiedChinese: "月付",
                    japanese: "月額",
                    korean: "월간"
                ),
                price: priceText(
                    for: SAVEProAccessPolicy.ProductID.monthly,
                    products: products
                ),
                sticker: .coffee,
                showsBestValue: false,
                products: products
            )
        }
    }

    private func planCard(
        id: String,
        title: String,
        price: String,
        sticker: SaveDoodleOfficialSticker,
        showsBestValue: Bool,
        products: [Product]
    ) -> some View {
        let isSelected = id == selectedProductID
        return Button {
            SaveHaptics.select()
            selectedProductID = id
        } label: {
            HStack(spacing: SaveSpace.md) {
                Image(sticker.imageName(visited: true, pointSize: 48))
                    .resizable()
                    .interpolation(.high)
                    .renderingMode(.original)
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(SaveAtlasType.strong(17))
                        .foregroundStyle(PaywallEditsPalette.ink)
                    Text(price)
                        .font(SaveAtlasType.strong(17))
                        .foregroundStyle(PaywallEditsPalette.ink)
                    Text(renewalDescription(for: id, products: products))
                        .font(SaveAtlasType.body(13))
                        .foregroundStyle(PaywallEditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paywall.renewal.\(id)")
                }

                Spacer(minLength: 0)

                if showsBestValue {
                    Text(languageSettings.localized(
                        english: "Best value",
                        traditionalChinese: "最划算",
                        simplifiedChinese: "最划算",
                        japanese: "最もお得",
                        korean: "최고 혜택"
                    ))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(PaywallEditsPalette.ink, in: Capsule())
                }
            }
            .padding(.horizontal, SaveSpace.md)
            .padding(.vertical, SaveSpace.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: SaveLayout.rowMinHeight)
            .background(
                isSelected ? PaywallEditsPalette.canvas : PaywallEditsPalette.card,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isSelected ? PaywallEditsPalette.ink : PaywallEditsPalette.hairline,
                        lineWidth: isSelected ? 2 : 0.75
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("paywall.offer.\(id)")
    }

    private func priceText(for id: String, products: [Product]) -> String {
        products.first(where: { $0.id == id })?.displayPrice ?? ""
    }

    private func renewalDescription(for productID: String, products: [Product]) -> String {
        if let product = products.first(where: { $0.id == productID }) {
            return renewalDescription(for: product)
        }
        if productID == SAVEProAccessPolicy.ProductID.annual {
            return languageSettings.localized(
                english: "Auto-renews every 1 year. Cancel anytime.",
                traditionalChinese: "每 1 年自動續訂，可隨時取消。",
                simplifiedChinese: "每 1 年自动续订，可随时取消。",
                japanese: "1 年ごとに自動更新。いつでも解約できます。",
                korean: "1년마다 자동 갱신됩니다. 언제든지 취소할 수 있습니다."
            )
        }
        return languageSettings.localized(
            english: "Auto-renews every 1 month. Cancel anytime.",
            traditionalChinese: "每 1 個月自動續訂，可隨時取消。",
            simplifiedChinese: "每 1 个月自动续订，可随时取消。",
            japanese: "1 か月ごとに自動更新。いつでも解約できます。",
            korean: "1개월마다 자동 갱신됩니다. 언제든지 취소할 수 있습니다."
        )
    }

    private func renewalDescription(for product: Product) -> String {
        guard let subscription = product.subscription else {
            return languageSettings.localized(
                english: "One-time",
                traditionalChinese: "一次性",
                simplifiedChinese: "一次性",
                japanese: "買い切り",
                korean: "일회성"
            )
        }
        let period = subscription.subscriptionPeriod
        let unit: String
        switch period.unit {
        case .day:
            unit = languageSettings.localized(
                english: "day",
                traditionalChinese: "天",
                simplifiedChinese: "天",
                japanese: "日",
                korean: "일"
            )
        case .week:
            unit = languageSettings.localized(
                english: "week",
                traditionalChinese: "週",
                simplifiedChinese: "周",
                japanese: "週間",
                korean: "주"
            )
        case .month:
            unit = languageSettings.localized(
                english: "month",
                traditionalChinese: "個月",
                simplifiedChinese: "个月",
                japanese: "か月",
                korean: "개월"
            )
        case .year:
            unit = languageSettings.localized(
                english: "year",
                traditionalChinese: "年",
                simplifiedChinese: "年",
                japanese: "年",
                korean: "년"
            )
        @unknown default:
            unit = languageSettings.localized(
                english: "period",
                traditionalChinese: "期",
                simplifiedChinese: "期",
                japanese: "期間",
                korean: "기간"
            )
        }
        let count = period.value
        return languageSettings.localized(
            english: "Auto-renews every \(count) \(unit). Cancel anytime.",
            traditionalChinese: "每 \(count) \(unit)自動續訂，可隨時取消。",
            simplifiedChinese: "每 \(count) \(unit)自动续订，可随时取消。",
            japanese: "\(count) \(unit)ごとに自動更新。いつでも解約できます。",
            korean: "\(count)\(unit)마다 자동 갱신됩니다. 언제든지 취소할 수 있습니다."
        )
    }

    private var continueButton: some View {
        Button {
            Task { await purchaseSelected() }
        } label: {
            Group {
                if isPurchasing {
                    ProgressView().tint(.white)
                } else {
                    Text(languageSettings.localized(
                        english: "Continue",
                        traditionalChinese: "繼續",
                        simplifiedChinese: "继续",
                        japanese: "続ける",
                        korean: "계속하기"
                    ))
                        .font(SaveAtlasType.strong(17))
                        .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                PaywallEditsPalette.ink,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(isPurchasing)
        .padding(.top, SaveSpace.sm)
        .accessibilityIdentifier("paywall.continue")
    }

    private var legalFooter: some View {
        VStack(spacing: SaveSpace.xs) {
            Text(languageSettings.localized(
                english: "Payment is charged to your Apple Account. Subscriptions renew automatically unless cancelled at least 24 hours before the period ends. Manage or cancel in Settings.",
                traditionalChinese: "款項由你的 Apple 帳戶扣款。除非在到期前至少 24 小時取消，否則訂閱會自動續訂。可在「設定」中管理或取消。",
                simplifiedChinese: "款项将通过你的 Apple 账户扣除。除非在当前订阅期结束前至少 24 小时取消，否则订阅将自动续订。可在“设置”中管理或取消。",
                japanese: "料金は Apple Account に請求されます。現在の期間が終了する少なくとも 24 時間前までに解約しない限り、サブスクリプションは自動更新されます。「設定」から管理・解約できます。",
                korean: "결제는 Apple 계정으로 청구됩니다. 구독 기간 종료 최소 24시간 전에 취소하지 않으면 자동으로 갱신됩니다. ‘설정’에서 관리하거나 취소할 수 있습니다."
            ))
            .font(SaveAtlasType.body(11))
            .foregroundStyle(PaywallEditsPalette.muted)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: SaveSpace.xs) {
                Button {
                    Task { await restore() }
                } label: {
                    Text(languageSettings.localized(
                        english: "Restore",
                        traditionalChinese: "恢復購買",
                        simplifiedChinese: "恢复购买",
                        japanese: "購入を復元",
                        korean: "구매 복원"
                    ))
                }
                .accessibilityIdentifier("paywall.restore")

                footerDot
                if let terms = SAVEProAccessPolicy.Legal.termsURL(
                    languageCode: languageSettings.language.rawValue
                ) {
                    Link(languageSettings.localized(
                        english: "Terms",
                        traditionalChinese: "使用條款",
                        simplifiedChinese: "使用条款",
                        japanese: "利用規約",
                        korean: "이용약관"
                    ), destination: terms)
                        .accessibilityIdentifier("paywall.terms")
                }
                footerDot
                if let privacy = SAVEProAccessPolicy.Legal.privacyURL(
                    languageCode: languageSettings.language.rawValue
                ) {
                    Link(languageSettings.localized(
                        english: "Privacy",
                        traditionalChinese: "隱私政策",
                        simplifiedChinese: "隐私政策",
                        japanese: "プライバシーポリシー",
                        korean: "개인정보 처리방침"
                    ), destination: privacy)
                        .accessibilityIdentifier("paywall.privacy")
                }
            }
            .font(SaveAtlasType.body(12))
            .foregroundStyle(PaywallEditsPalette.muted)
            .tint(PaywallEditsPalette.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("paywall.legal")
    }

    private var footerDot: some View {
        Text("·")
            .foregroundStyle(PaywallEditsPalette.muted)
    }

    private func purchaseSelected() async {
        guard SAVEProAccessPolicy.purchasingIsAvailable else { return }
        guard let product = storeKit.products.first(where: { $0.id == selectedProductID }) else { return }
        isPurchasing = true
        defer { isPurchasing = false }

        switch await storeKit.purchase(product) {
        case .success:
            await SaveEntitlementStore.shared.refresh()
            SaveHaptics.stamp()
            dismiss()
        case .userCancelled:
            statusMessage = nil
        case .pending:
            statusMessage = languageSettings.localized(
                english: "Waiting for approval. You'll get access once it's confirmed.",
                traditionalChinese: "等待核准中。核准後就會開通。",
                simplifiedChinese: "正在等待批准。批准后即会开通。",
                japanese: "承認を待っています。確認され次第ご利用いただけます。",
                korean: "승인을 기다리는 중입니다. 확인되면 바로 이용하실 수 있어요."
            )
        case .failed(let message):
            SaveHaptics.warning()
            statusMessage = message
        case .unavailable:
            statusMessage = languageSettings.localized(
                english: "Not available yet.",
                traditionalChinese: "尚未開放。",
                simplifiedChinese: "暂未开放。",
                japanese: "まだ利用できません。",
                korean: "아직 이용할 수 없습니다."
            )
        }
    }

    private func restore() async {
        SaveHaptics.tap()
        switch await storeKit.restorePurchases() {
        case .success:
            await SaveEntitlementStore.shared.refresh()
            statusMessage = languageSettings.localized(
                english: "Purchases restored.",
                traditionalChinese: "已恢復購買。",
                simplifiedChinese: "已恢复购买。",
                japanese: "購入を復元しました。",
                korean: "구매가 복원되었습니다."
            )
        case .failed(let message):
            statusMessage = message
        case .unavailable:
            statusMessage = languageSettings.localized(
                english: "Nothing to restore yet.",
                traditionalChinese: "目前沒有可恢復的購買。",
                simplifiedChinese: "目前没有可恢复的购买。",
                japanese: "復元できる購入はまだありません。",
                korean: "복원할 구매 내역이 아직 없습니다."
            )
        case .userCancelled, .pending:
            break
        }
    }
}

/// Minimalist Edits monochrome city map card for the paywall hero.
struct SaveDoodlePaywallHero: View {
    var body: some View {
        ZStack {
            PaywallEditsPalette.card
            SaveDoodlePaywallParkShape()
                .fill(Color.white.opacity(0.65))
            SaveDoodlePaywallPaths()
                .stroke(PaywallEditsPalette.subtleLine, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

            pencilMark(x: 0.18, y: 0.28)
            sticker(.noodle, x: 0.48, y: 0.30, visited: true)
            sticker(.coffee, x: 0.78, y: 0.26, visited: true)
            sticker(.duck, x: 0.16, y: 0.72, visited: true)
            sticker(.lantern, x: 0.74, y: 0.70, visited: true)
        }
        .background(PaywallEditsPalette.card)
    }

    private func pencilMark(x: CGFloat, y: CGFloat) -> some View {
        GeometryReader { geo in
            Image(systemName: "pencil")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PaywallEditsPalette.ink)
                .frame(width: 34, height: 34)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(PaywallEditsPalette.hairline, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
                .rotationEffect(.degrees(-14))
                .position(x: geo.size.width * x, y: geo.size.height * y)
                .accessibilityHidden(true)
        }
    }

    private func sticker(
        _ kind: SaveDoodleOfficialSticker,
        x: CGFloat,
        y: CGFloat,
        visited: Bool
    ) -> some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 46, height: 46)
                    .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                Image(kind.imageName(visited: visited, pointSize: 48))
                    .resizable()
                    .interpolation(.high)
                    .renderingMode(.original)
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                Circle()
                    .stroke(PaywallEditsPalette.ink.opacity(visited ? 0.14 : 0.08), lineWidth: 1)
                    .frame(width: 46, height: 46)
            }
            .frame(width: 46, height: 46)
            .position(x: geo.size.width * x, y: geo.size.height * y)
            .accessibilityHidden(true)
        }
    }
}

nonisolated struct SaveDoodlePaywallParkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(
            x: rect.width * 0.28,
            y: rect.height * 0.18,
            width: rect.width * 0.46,
            height: rect.height * 0.44
        ))
        return path
    }
}

nonisolated struct SaveDoodlePaywallPaths: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.height * 0.62))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.height * 0.58),
            control: CGPoint(x: rect.width * 0.5, y: rect.height * 0.42)
        )
        path.move(to: CGPoint(x: rect.width * 0.18, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.width * 0.72, y: rect.minY + 8),
            control: CGPoint(x: rect.width * 0.46, y: rect.height * 0.55)
        )
        return path
    }
}

/// Supporting note only. Headline and benefit stay the same on both entries.
nonisolated enum SaveProPaywallCopy {
    static func savedNote(for trigger: SaveProPaywallView.Trigger, english: Bool) -> String {
        switch trigger {
        case .savedPlacesCap, .savedPlaceLimit:
            return english
                ? "You've saved \(SAVEProAccessPolicy.freeSavedPlaceLimit) places. Keep going."
                : "已存 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點，繼續存下去"
        case .settings, .passport:
            return ""
        }
    }

    @MainActor
    static func savedNote(for trigger: SaveProPaywallView.Trigger, language: AppLanguage) -> String {
        switch trigger {
        case .savedPlacesCap, .savedPlaceLimit:
            return language.localized(
                english: "You've saved \(SAVEProAccessPolicy.freeSavedPlaceLimit) places. Keep going.",
                traditionalChinese: "已存 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點，繼續存下去",
                simplifiedChinese: "已存 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点，继续存下去",
                japanese: "すでに \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件保存しています。このまま続けましょう。",
                korean: "장소 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳을 저장했어요. 계속 모아 보세요."
            )
        case .settings, .passport:
            return ""
        }
    }
}
#endif
