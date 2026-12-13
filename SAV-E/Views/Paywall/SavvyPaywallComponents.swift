import SwiftUI
import UIKit

// MARK: - Editorial v2 Palette

enum SavvyPaywallEditorialColors {
    /// Savvy Rose-Coral subtle badge accent on Pure Edits Monochrome Light canvas (`#FFFFFF`).
    static let coral = Color(hex: "FF4D6D")
    /// WCAG AA-safe Rose-Coral ink/badge fill (`>= 5.0:1` on white, `#F2F2F5`, and with white text).
    static let coralText = Color(hex: "C9184A")
    static let canvas = Color.white
    static let card = Color(hex: "F2F2F5")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let hairline = Color(hex: "E5E5EA")

    static func consensusForeground(_ scheme: ColorScheme) -> Color {
        Color(red: 0.09, green: 0.44, blue: 0.27)
    }

    static func consensusBackground(_ scheme: ColorScheme) -> Color {
        Color(red: 0.87, green: 0.96, blue: 0.91)
    }

    static func tileBorder(_ scheme: ColorScheme) -> Color {
        hairline
    }
}

// MARK: - Real Photo Loader (Asset Catalog + BundledVenuePhotos)

enum SavvyPaywallPhotoAsset {
    case catalog(String)
    case bundledVenue(String)

    @MainActor
    func makeImage() -> Image {
        switch self {
        case .catalog(let name):
            return Image(name)
        case .bundledVenue(let filename):
            if let uiImage = Self.loadBundledUIImage(filename: filename) {
                return Image(uiImage: uiImage)
            }
            return Image("OnboardingNightCafe")
        }
    }

    @MainActor
    private static func loadBundledUIImage(filename: String) -> UIImage? {
        SavvyLocalImageCache.bundledImage(named: filename, subdirectory: "BundledVenuePhotos")
    }
}

// MARK: - Full-Bleed Angled Multi-Photo Gallery Wall Hero

/// Edge-to-edge editorial Gallery Wall hero using real Savvy venue photography,
/// bleeding into the top safe area and dissolving seamlessly into `SaveBrandUI.canvas`.
struct SavvyPaywallEditorialHero: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.colorScheme) private var colorScheme

    let width: CGFloat
    let height: CGFloat
    let isPurchased: Bool

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    // Soft atmospheric photo backdrop strictly bounded to viewport width
                    SavvyPaywallPhotoAsset.bundledVenue("fubon-museum.jpg")
                        .makeImage()
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .scaleEffect(1.08)
                        .blur(radius: 16)
                        .overlay(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(colorScheme == .dark ? 0.50 : 0.24),
                                    Color.black.opacity(colorScheme == .dark ? 0.34 : 0.08),
                                    .clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .clipped()

                    // Angled 3-photo editorial gallery spread — rendered immediately at full opacity
                    HStack(alignment: .center, spacing: -18) {
                        editorialPrint(
                            asset: .bundledVenue("mei-36.jpg"),
                            width: 112,
                            height: 142,
                            rotation: -6.5,
                            yOffset: 14
                        )
                        .zIndex(1)

                        editorialPrint(
                            asset: .catalog("OnboardingNightCafe"),
                            width: 140,
                            height: 172,
                            rotation: 0,
                            yOffset: -2,
                            badge: isPurchased
                                ? languageSettings.localized(
                                    english: "Savvy Pro",
                                    traditionalChinese: "Savvy Pro",
                                    simplifiedChinese: "Savvy Pro",
                                    japanese: "Savvy Pro",
                                    korean: "Savvy Pro"
                                )
                                : languageSettings.localized(
                                    english: "Zero-Ad",
                                    traditionalChinese: "無業配共識",
                                    simplifiedChinese: "无广真实口碑",
                                    japanese: "PRなし評価",
                                    korean: "광고 없는 후기"
                                )
                        )
                        .zIndex(3)

                        editorialPrint(
                            asset: .bundledVenue("raohe-pepper-bun.jpg"),
                            width: 112,
                            height: 142,
                            rotation: 6.5,
                            yOffset: 16
                        )
                        .zIndex(2)
                    }
                    .padding(.bottom, 34)

                    // Tall multi-stop feathered gradient dissolving smoothly into crisp white canvas
                    LinearGradient(
                        stops: [
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.0), location: 0.0),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.0), location: 0.44),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.42), location: 0.68),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.88), location: 0.87),
                            .init(color: SavvyPaywallEditorialColors.canvas, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
                }
                .frame(width: width, height: height, alignment: .bottom)
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private func editorialPrint(
        asset: SavvyPaywallPhotoAsset,
        width: CGFloat,
        height: CGFloat,
        rotation: Double,
        yOffset: CGFloat,
        badge: String? = nil
    ) -> some View {
        let matColor = colorScheme == .dark
            ? Color.white.opacity(0.86)
            : Color.white.opacity(0.96)

        return ZStack(alignment: .bottomLeading) {
            asset.makeImage()
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()

            if let badge {
                HStack(spacing: 4) {
                    Image(systemName: isPurchased ? "checkmark.seal.fill" : "checkmark.shield.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(SavvyPaywallEditorialColors.consensusForeground(colorScheme))
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.8)
                )
                .padding(8)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(3.5)
        .background(
            RoundedRectangle(cornerRadius: 19.5, style: .continuous)
                .fill(matColor)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.20),
            radius: 16,
            y: 8
        )
        .rotationEffect(.degrees(rotation))
        .offset(y: yOffset)
    }
}

// MARK: - Floating Frosted Close Control

/// Always-visible 44×44 frosted glass close button floating in the top-right safe area.
struct SavvyPaywallFloatingCloseButton: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isDismissDisabled: Bool
    let onClose: () -> Void

    var body: some View {
        Button(action: onClose) {
            buttonChrome
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDismissDisabled)
        .opacity(isDismissDisabled ? 0.35 : 1)
        .accessibilityIdentifier("savvyPaywall.close")
        .accessibilityLabel(languageSettings.localized(
            english: "Close",
            traditionalChinese: "關閉",
            simplifiedChinese: "关闭",
            japanese: "閉じる",
            korean: "닫기"
        ))
        .frame(minWidth: SaveLayout.minTap, minHeight: SaveLayout.minTap)
    }

    @ViewBuilder
    private var buttonChrome: some View {
        let icon = Image(systemName: "xmark")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
            .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)

        if #available(iOS 26.0, *), !reduceTransparency {
            icon
                .background(Color.black.opacity(0.18), in: Circle())
                .glassEffect(.regular.interactive(!reduceMotion), in: Circle())
        } else {
            icon
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle().stroke(Color.white.opacity(0.28), lineWidth: 0.9)
                )
        }
    }
}

// MARK: - Borderless Editorial Value List

/// Clean, borderless value statements directly on the canvas.
struct SavvyPaywallEditorialBenefits: View {
    @Environment(\.appLanguageSettings) private var languageSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            benefitRow(
                symbol: "infinity",
                text: languageSettings.localized(
                    english: "Unlimited saved places (Free: \(SAVEProAccessPolicy.freeSavedPlaceLimit))",
                    traditionalChinese: "無限地點收藏（免費版 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個）",
                    simplifiedChinese: "无限地点收藏（免费版 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个）",
                    japanese: "場所を無制限に保存（無料版は \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件）",
                    korean: "무제한 장소 저장 (무료: \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳)"
                )
            )
            benefitRow(
                symbol: "square.stack.3d.up.fill",
                text: languageSettings.localized(
                    english: "Import multi-spot social & map lists past \(SAVEProAccessPolicy.freeSavedPlaceLimit) places",
                    traditionalChinese: "匯入多店社群與地圖清單，不受 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 家上限限制",
                    simplifiedChinese: "导入多店社媒与地图清单，不受 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 家上限限制",
                    japanese: "SNS・マップの複数スポットを一括保存（\(SAVEProAccessPolicy.freeSavedPlaceLimit) 件上限なし）",
                    korean: "SNS·지도 다중 장소 리스트를 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 제한 없이 저장"
                )
            )
            benefitRow(
                symbol: "sparkles",
                text: languageSettings.localized(
                    english: "Unlimited Savvy AI trip chat (Free: \(SAVEProAccessPolicy.freeDailyAILimit)/day)",
                    traditionalChinese: "無限 Savvy AI 行程討論（免費版每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次）",
                    simplifiedChinese: "无限 Savvy AI 行程讨论（免费版每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次）",
                    japanese: "Savvy AI プラン相談が無制限（無料版は1日 \(SAVEProAccessPolicy.freeDailyAILimit) 回）",
                    korean: "무제한 Savvy AI 여행 채팅 (무료: 하루 \(SAVEProAccessPolicy.freeDailyAILimit)회)"
                )
            )
            benefitRow(
                symbol: "camera.viewfinder",
                text: languageSettings.localized(
                    english: "Unlimited screenshot & link extraction",
                    traditionalChinese: "無限截圖與分享即 Prompt",
                    simplifiedChinese: "无限截图与链接快速存店",
                    japanese: "スクショ・リンクからの抽出が無制限",
                    korean: "무제한 스크린샷·링크 장소 추출"
                )
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func benefitRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                .frame(width: 18, alignment: .center)
                .accessibilityHidden(true)

            Text(text)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(SavvyPaywallEditorialColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Side-by-Side 2-Column Plan Tile

/// Compact, equal-height editorial subscription tile designed for a 2-column side-by-side layout.
struct SavvyPaywallPlanTile: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.colorScheme) private var colorScheme

    let plan: SavvyPaywallPlan
    let isSelected: Bool
    let isDisabled: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let selectedStroke = SavvyPaywallEditorialColors.ink

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                // Row 1: Plan name + selection check
                HStack(alignment: .center, spacing: 6) {
                    Text(planTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    selectionIndicator
                }

                // Row 2: Dynamic StoreKit price
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(plan.displayPrice)
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Text(shortPeriodSuffix)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                // Row 3: Monthly equivalent / flexibility + dynamic Save XX% pill
                HStack(alignment: .center, spacing: 6) {
                    if let monthlyEquivalent = plan.monthlyEquivalentPrice {
                        Text(languageSettings.localized(
                            english: "\(monthlyEquivalent)/mo",
                            traditionalChinese: "約 \(monthlyEquivalent)/月",
                            simplifiedChinese: "约 \(monthlyEquivalent)/月",
                            japanese: "約 \(monthlyEquivalent)/月",
                            korean: "월 약 \(monthlyEquivalent)"
                        ))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    } else {
                        Text(languageSettings.localized(
                            english: "Billed monthly",
                            traditionalChinese: "按月計費",
                            simplifiedChinese: "按月计费",
                            japanese: "月ごとの請求",
                            korean: "매월 결제"
                        ))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 2)

                    if let savingsPercent = plan.savingsPercent {
                        Text(languageSettings.localized(
                            english: "Save \(savingsPercent)%",
                            traditionalChinese: "省 \(savingsPercent)%",
                            simplifiedChinese: "省 \(savingsPercent)%",
                            japanese: "\(savingsPercent)% お得",
                            korean: "\(savingsPercent)% 할인"
                        ))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(SavvyPaywallEditorialColors.coralText))
                    }
                }

                Spacer(minLength: 2)

                // Row 4: Trial tag or cancel-anytime whisper
                if let trialDays = plan.freeTrialDays, trialDays > 0 {
                    Text(languageSettings.localized(
                        english: "\(trialDays)-day free trial",
                        traditionalChinese: "含 \(trialDays) 天免費試用",
                        simplifiedChinese: "含 \(trialDays) 天免费试用",
                        japanese: "\(trialDays)日間の無料トライアル",
                        korean: "\(trialDays)일 무료 체험"
                    ))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                    .lineLimit(1)
                } else {
                    Text(languageSettings.localized(
                        english: "Cancel anytime",
                        traditionalChinese: "可隨時取消",
                        simplifiedChinese: "可随时取消",
                        japanese: "いつでもキャンセル可能",
                        korean: "언제든 취소 가능"
                    ))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(SavvyPaywallEditorialColors.muted)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                shape.fill(
                    isSelected
                        ? SavvyPaywallEditorialColors.canvas
                        : SavvyPaywallEditorialColors.card
                )
            )
            .overlay(
                shape.stroke(
                    isSelected ? selectedStroke : SavvyPaywallEditorialColors.hairline,
                    lineWidth: isSelected ? 2 : 1
                )
            )
            .shadow(
                color: isSelected
                    ? Color.black.opacity(0.08)
                    : Color.clear,
                radius: isSelected ? 10 : 0,
                y: isSelected ? 4 : 0
            )
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .disabled(isDisabled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("savvyPaywall.plan.\(plan.id)")
    }

    private var selectionIndicator: some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(SavvyPaywallEditorialColors.ink)
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.white)
            } else {
                Circle()
                    .stroke(SavvyPaywallEditorialColors.muted.opacity(0.42), lineWidth: 1.6)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    private var planTitle: String {
        if plan.isAnnual {
            return languageSettings.localized(
                english: "Annual",
                traditionalChinese: "年費",
                simplifiedChinese: "年付",
                japanese: "年額",
                korean: "연간"
            )
        }
        return languageSettings.localized(
            english: "Monthly",
            traditionalChinese: "月費",
            simplifiedChinese: "月付",
            japanese: "月額",
            korean: "월간"
        )
    }

    private var shortPeriodSuffix: String {
        switch plan.renewalPeriodUnit {
        case .year:
            return languageSettings.localized(
                english: "/yr",
                traditionalChinese: "/年",
                simplifiedChinese: "/年",
                japanese: "/年",
                korean: "/년"
            )
        case .month:
            return languageSettings.localized(
                english: "/mo",
                traditionalChinese: "/月",
                simplifiedChinese: "/月",
                japanese: "/月",
                korean: "/월"
            )
        case .week:
            return languageSettings.localized(
                english: "/wk",
                traditionalChinese: "/週",
                simplifiedChinese: "/周",
                japanese: "/週",
                korean: "/주"
            )
        case .day:
            return languageSettings.localized(
                english: "/day",
                traditionalChinese: "/天",
                simplifiedChinese: "/天",
                japanese: "/日",
                korean: "/일"
            )
        }
    }
}

// MARK: - Trial Reassurance Strip & Renewal Disclosure

enum SavvyPaywallRenewalCopy {
    static func trialTimeline(for trialDays: Int, language: AppLanguage) -> String? {
        guard let reminderDay = SavvyPaywallPlan.trialReminderDay(for: trialDays) else {
            return nil
        }
        return language.localized(
            english: "Today: Full access · Day \(reminderDay): Reminder · Day \(trialDays): Renews",
            traditionalChinese: "今天：立即解鎖 · 第 \(reminderDay) 天：提醒 · 第 \(trialDays) 天：續訂",
            simplifiedChinese: "今天：立即解锁 · 第 \(reminderDay) 天：提醒 · 第 \(trialDays) 天：续订",
            japanese: "今日：全機能を利用 · \(reminderDay)日目：リマインダー · \(trialDays)日目：更新",
            korean: "오늘: 전체 이용 · \(reminderDay)일차: 알림 · \(trialDays)일차: 갱신"
        )
    }

    static func trialCancelReassurance(language: AppLanguage) -> String {
        language.localized(
            english: "Cancel anytime · We'll remind you before your trial ends",
            traditionalChinese: "隨時可取消 · 試用結束前會提醒你",
            simplifiedChinese: "随时可取消 · 试用结束前会提醒你",
            japanese: "いつでもキャンセル可能 · 終了前にお知らせします",
            korean: "언제든 취소 가능 · 체험 종료 전에 알려드릴게요"
        )
    }

    static func disclosure(for plan: SavvyPaywallPlan, language: AppLanguage) -> String {
        let count = plan.renewalPeriodCount
        let englishUnit: String
        let zhHantUnit: String
        let zhHansUnit: String
        let jaUnit: String
        let koUnit: String
        switch plan.renewalPeriodUnit {
        case .day:
            englishUnit = count == 1 ? "day" : "days"
            zhHantUnit = "天"
            zhHansUnit = "天"
            jaUnit = "日"
            koUnit = "일"
        case .week:
            englishUnit = count == 1 ? "week" : "weeks"
            zhHantUnit = "週"
            zhHansUnit = "周"
            jaUnit = "週間"
            koUnit = "주"
        case .month:
            englishUnit = count == 1 ? "month" : "months"
            zhHantUnit = "個月"
            zhHansUnit = "个月"
            jaUnit = "か月"
            koUnit = "개월"
        case .year:
            englishUnit = count == 1 ? "year" : "years"
            zhHantUnit = "年"
            zhHansUnit = "年"
            jaUnit = "年"
            koUnit = "년"
        }

        let englishPeriod = count == 1 ? englishUnit : "\(count) \(englishUnit)"
        let zhHantPeriod = "\(count) \(zhHantUnit)"
        let zhHansPeriod = "\(count) \(zhHansUnit)"
        let jaPeriod = "\(count)\(jaUnit)"
        let koPeriod = "\(count)\(koUnit)"

        if let trialDays = plan.freeTrialDays, trialDays > 0 {
            return language.localized(
                english: "Free for \(trialDays) days, then \(plan.displayPrice)/\(englishPeriod). Auto-renews unless cancelled at least 24 hours before renewal in Settings.",
                traditionalChinese: "免費試用 \(trialDays) 天，之後每 \(zhHantPeriod) \(plan.displayPrice)。自動續訂，除非於續訂前至少 24 小時在「設定」取消。",
                simplifiedChinese: "免费试用 \(trialDays) 天，之后每 \(zhHansPeriod) \(plan.displayPrice)。自动续订，除非在续订前至少 24 小时于“设置”中取消。",
                japanese: "\(trialDays)日間無料、その後は \(jaPeriod) ごとに \(plan.displayPrice)。更新の24時間前までに「設定」でキャンセルしない限り自動更新されます。",
                korean: "\(trialDays)일 무료 체험 후 \(koPeriod)마다 \(plan.displayPrice). 갱신 최소 24시간 전까지 ‘설정’에서 취소하지 않으면 자동 갱신됩니다."
            )
        }
        return language.localized(
            english: "Auto-renews at \(plan.displayPrice)/\(englishPeriod) unless cancelled 24h before renewal in Settings.",
            traditionalChinese: "每 \(zhHantPeriod)以 \(plan.displayPrice) 自動續訂，除非於到期前 24 小時在「設定」取消。",
            simplifiedChinese: "每 \(zhHansPeriod)以 \(plan.displayPrice) 自动续订，除非在到期前 24 小时于“设置”中取消。",
            japanese: "更新の24時間前までに「設定」でキャンセルしない限り、\(jaPeriod) ごとに \(plan.displayPrice) で自動更新されます。",
            korean: "갱신 24시간 전까지 ‘설정’에서 취소하지 않으면 \(koPeriod)마다 \(plan.displayPrice)로 자동 갱신됩니다."
        )
    }
}

/// Whisper-clean, borderless 1-line trial reassurance strip (zero card chrome).
struct SavvyPaywallTrialReassuranceStrip: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    let trialDays: Int

    var body: some View {
        if let timeline = SavvyPaywallRenewalCopy.trialTimeline(
            for: trialDays,
            language: languageSettings.language
        ) {
            HStack(spacing: 5) {
                Image(systemName: "bell.badge")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                    .accessibilityHidden(true)

                Text(timeline)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(SavvyPaywallEditorialColors.ink.opacity(0.84))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("savvyPaywall.trialTimeline")
        }
    }
}

// MARK: - Inline Status / Error Banner

struct SavvyPaywallStatusBanner: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.colorScheme) private var colorScheme

    let banner: SavvyPaywallViewModel.StatusBanner

    var body: some View {
        let errorAccent = Color.saveError
        let accentColor: Color = {
            switch banner.kind {
            case .info:
                return SavvyPaywallEditorialColors.ink
            case .warning:
                return SavvyPaywallEditorialColors.coralText
            case .error:
                return errorAccent
            }
        }()
        let fillColor: Color = banner.kind == .error
            ? errorAccent.opacity(0.10)
            : SavvyPaywallEditorialColors.card

        HStack(alignment: .top, spacing: SaveSpace.xs) {
            Image(systemName: iconName)
                .font(.footnote.weight(.bold))
                .foregroundStyle(accentColor)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(banner.localized(for: languageSettings.language))
                .font(.caption.weight(.medium))
                .foregroundStyle(banner.kind == .error ? errorAccent : SavvyPaywallEditorialColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accentColor.opacity(0.26), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("savvyPaywall.statusBanner")
    }

    private var iconName: String {
        switch banner.kind {
        case .info:
            return "clock.fill"
        case .warning:
            return "info.circle.fill"
        case .error:
            return "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Purchased Editorial Confirmation

/// Borderless editorial celebration state once Savvy Pro is confirmed by StoreKit + backend.
struct SavvyPaywallPurchasedSection: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: SaveSpace.md) {
            ZStack {
                Circle()
                    .fill(SavvyPaywallEditorialColors.consensusBackground(colorScheme))
                    .frame(width: 76, height: 76)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(SavvyPaywallEditorialColors.consensusForeground(colorScheme))
            }
            .scaleEffect(revealed ? 1 : 0.78)
            .opacity(revealed ? 1 : 0.01)

            VStack(spacing: 6) {
                Text("SAVVY PRO")
                    .font(.caption.weight(.bold))
                    .tracking(1.6)
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)

                Text(languageSettings.localized(
                    english: "Savvy Pro is active",
                    traditionalChinese: "Savvy Pro 已開通",
                    simplifiedChinese: "Savvy Pro 已开通",
                    japanese: "Savvy Pro が有効になりました",
                    korean: "Savvy Pro가 활성화되었습니다"
                ))
                .font(.title.weight(.bold))
                .foregroundStyle(SavvyPaywallEditorialColors.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                Text(languageSettings.localized(
                    english: "Your Saved places, Map, Trips, and Savvy AI are now unlimited.",
                    traditionalChinese: "你的收藏地點、地圖、旅程與 Savvy AI 現在全面無限使用。",
                    simplifiedChinese: "你的收藏地点、地图、旅程与 Savvy AI 现在全面无限使用。",
                    japanese: "保存済み・マップ・旅行・Savvy AI がすべて無制限になりました。",
                    korean: "저장 장소, 지도, 여행, Savvy AI를 이제 무제한으로 이용할 수 있어요."
                ))
                .font(.subheadline)
                .foregroundStyle(SavvyPaywallEditorialColors.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: onDone) {
                Text(languageSettings.localized(
                    english: "Done",
                    traditionalChinese: "完成",
                    simplifiedChinese: "完成",
                    japanese: "完了",
                    korean: "완료"
                ))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(SavvyPaywallEditorialColors.ink, in: Capsule())
                    .contentShape(Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("savvyPaywall.purchasedDone")
            .padding(.top, SaveSpace.xs)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvyPaywall.purchased")
        .onAppear {
            if reduceMotion {
                revealed = true
            } else {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                    revealed = true
                }
            }
        }
    }
}

// MARK: - Whisper-Clean App Store Legal Footer

struct SavvyPaywallLegalFooter: View {
    @Environment(\.appLanguageSettings) private var languageSettings

    let isRestoring: Bool
    let isDisabled: Bool
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: SaveSpace.sm) {
            Button(action: onRestore) {
                HStack(spacing: 5) {
                    if isRestoring {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(SavvyPaywallEditorialColors.muted)
                    }
                    Text(languageSettings.localized(
                        english: "Restore",
                        traditionalChinese: "恢復購買",
                        simplifiedChinese: "恢复购买",
                        japanese: "購入を復元",
                        korean: "구매 복원"
                    ))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(SavvyPaywallEditorialColors.muted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .savvyPressFeedback()
            .disabled(isDisabled || isRestoring)
            .accessibilityIdentifier("savvyPaywall.restore")

            footerDot

            if let termsURL = SAVEProAccessPolicy.Legal.termsURL(
                languageCode: languageSettings.language.rawValue
            ) {
                Link(destination: termsURL) {
                    Text(languageSettings.localized(
                        english: "Terms",
                        traditionalChinese: "使用條款",
                        simplifiedChinese: "使用条款",
                        japanese: "利用規約",
                        korean: "이용약관"
                    ))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("savvyPaywall.terms")
            }

            footerDot

            if let privacyURL = SAVEProAccessPolicy.Legal.privacyURL(
                languageCode: languageSettings.language.rawValue
            ) {
                Link(destination: privacyURL) {
                    Text(languageSettings.localized(
                        english: "Privacy",
                        traditionalChinese: "隱私政策",
                        simplifiedChinese: "隐私政策",
                        japanese: "プライバシー",
                        korean: "개인정보 처리방침"
                    ))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("savvyPaywall.privacy")
            }
        }
        .tint(SavvyPaywallEditorialColors.muted)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvyPaywall.legal")
    }

    private var footerDot: some View {
        Text("·")
            .font(.caption.weight(.bold))
            .foregroundStyle(SavvyPaywallEditorialColors.muted.opacity(0.55))
            .accessibilityHidden(true)
    }
}
