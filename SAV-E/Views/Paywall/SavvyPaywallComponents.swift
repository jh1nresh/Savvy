import SwiftUI
import UIKit

// MARK: - Editorial v2 Palette (Pure Edits Monochrome Light)

enum SavvyPaywallEditorialColors {
    /// Savvy Rose-Coral subtle badge accent on Pure Edits Monochrome Light canvas (`#FFFFFF`).
    static let coral = Color(hex: "FF4D6D")
    /// WCAG AA-safe Rose-Coral ink/badge fill (`>= 5.0:1` on white, `#F2F2F5`, and with white text).
    static let coralText = Color(hex: "C9184A")
    static let canvas = Color.white
    static let card = Color(hex: "F2F2F5")
    static let timelineCard = Color(hex: "F7F7F9")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let hairline = Color(hex: "E5E5EA")
    static let consensusForeground = Color(red: 0.09, green: 0.44, blue: 0.27)
    static let consensusBackground = Color(red: 0.87, green: 0.96, blue: 0.91)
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

/// Compact edge-to-edge editorial Gallery Wall hero (~22–26% viewport height) using real
/// Savvy venue photography, bleeding into the top safe area and dissolving into white canvas.
struct SavvyPaywallEditorialHero: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heroRevealed = false

    let width: CGFloat
    let height: CGFloat
    let isPurchased: Bool

    var body: some View {
        let isShown = reduceMotion || heroRevealed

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
                                    Color.black.opacity(0.24),
                                    Color.black.opacity(0.08),
                                    .clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .clipped()

                    // Compact angled 3-photo editorial gallery spread with Reduce-Motion-safe spring entrance
                    HStack(alignment: .center, spacing: -16) {
                        editorialPrint(
                            asset: .bundledVenue("mei-36.jpg"),
                            width: 90,
                            height: 112,
                            rotation: -6.5,
                            yOffset: isShown ? 10 : 24
                        )
                        .scaleEffect(isShown ? 1 : 0.94)
                        .opacity(isShown ? 1 : 0.01)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.82).delay(0.06),
                            value: heroRevealed
                        )
                        .zIndex(1)

                        editorialPrint(
                            asset: .catalog("OnboardingNightCafe"),
                            width: 112,
                            height: 136,
                            rotation: 0,
                            yOffset: isShown ? -2 : 12,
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
                        .scaleEffect(isShown ? 1 : 0.95)
                        .opacity(isShown ? 1 : 0.01)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84).delay(0.02),
                            value: heroRevealed
                        )
                        .zIndex(3)

                        editorialPrint(
                            asset: .bundledVenue("raohe-pepper-bun.jpg"),
                            width: 90,
                            height: 112,
                            rotation: 6.5,
                            yOffset: isShown ? 12 : 26
                        )
                        .scaleEffect(isShown ? 1 : 0.94)
                        .opacity(isShown ? 1 : 0.01)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.82).delay(0.10),
                            value: heroRevealed
                        )
                        .zIndex(2)
                    }
                    .padding(.bottom, 18)

                    // Multi-stop feathered gradient dissolving smoothly into crisp white canvas
                    LinearGradient(
                        stops: [
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.0), location: 0.0),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.0), location: 0.42),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.46), location: 0.68),
                            .init(color: SavvyPaywallEditorialColors.canvas.opacity(0.90), location: 0.88),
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
            .onAppear {
                heroRevealed = true
            }
    }

    private func editorialPrint(
        asset: SavvyPaywallPhotoAsset,
        width: CGFloat,
        height: CGFloat,
        rotation: Double,
        yOffset: CGFloat,
        badge: String? = nil
    ) -> some View {
        ZStack(alignment: .bottomLeading) {
            asset.makeImage()
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()

            if let badge {
                HStack(spacing: 4) {
                    Image(systemName: isPurchased ? "checkmark.seal.fill" : "checkmark.shield.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(SavvyPaywallEditorialColors.consensusForeground)
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.8)
                )
                .padding(6)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(Color.white.opacity(0.96))
        )
        .shadow(
            color: Color.black.opacity(0.18),
            radius: 14,
            y: 6
        )
        .rotationEffect(.degrees(rotation))
        .offset(y: yOffset)
    }
}

// MARK: - Floating Circular Close Control

/// Always-visible circular close button floating in the top-right safe area (36pt visual badge, accessible tap target).
struct SavvyPaywallFloatingCloseButton: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isDismissDisabled: Bool
    let onClose: () -> Void

    var body: some View {
        Button(action: onClose) {
            buttonChrome
                .frame(minWidth: 36, minHeight: 36)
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
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
            .frame(width: 36, height: 36)

        if #available(iOS 26.0, *), !reduceTransparency {
            icon
                .background(Color.black.opacity(0.24), in: Circle())
                .glassEffect(.regular.interactive(!reduceMotion), in: Circle())
        } else {
            icon
                .background(Color.black.opacity(0.36), in: Circle())
                .overlay(
                    Circle().stroke(Color.white.opacity(0.28), lineWidth: 0.9)
                )
        }
    }
}

// MARK: - Borderless Editorial Value List (3 Crisp Outcome Rows)

/// Clean, borderless 3-row outcome list directly on the canvas.
struct SavvyPaywallEditorialBenefits: View {
    @Environment(\.appLanguageSettings) private var languageSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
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
                    english: "Batch-import IG, Threads & map lists",
                    traditionalChinese: "一鍵匯入 IG、Threads 與地圖多店清單",
                    simplifiedChinese: "一键导入 IG、Threads 与地图多店清单",
                    japanese: "IG・Threads・マップの複数スポットを一括保存",
                    korean: "IG·Threads·지도 다중 장소 일괄 저장"
                )
            )
            benefitRow(
                symbol: "sparkles",
                text: languageSettings.localized(
                    english: "Unlimited Savvy AI (Free: \(SAVEProAccessPolicy.freeDailyAILimit)/day)",
                    traditionalChinese: "無限 Savvy AI 與截圖存店（免費版每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次）",
                    simplifiedChinese: "无限 Savvy AI 与截图存店（免费版每日 \(SAVEProAccessPolicy.freeDailyAILimit) 次）",
                    japanese: "Savvy AI とスクショ抽出が無制限（無料版は1日 \(SAVEProAccessPolicy.freeDailyAILimit) 回）",
                    korean: "무제한 Savvy AI·스크린샷 (무료: 하루 \(SAVEProAccessPolicy.freeDailyAILimit)회)"
                )
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func benefitRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                .frame(width: 16, alignment: .center)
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

    let plan: SavvyPaywallPlan
    let isSelected: Bool
    let isDisabled: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let selectedStroke = SavvyPaywallEditorialColors.ink

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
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

                // Row 2: Dynamic StoreKit price with smooth numeric text transition
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(plan.displayPrice)
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Text(plan.shortPeriodSuffix(language: languageSettings.language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(SavvyPaywallEditorialColors.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                // Row 3: Monthly equivalent / billing cadence + dynamic Save XX% pill
                HStack(alignment: .center, spacing: 5) {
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
                        .contentTransition(.numericText())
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
                            english: "SAVE \(savingsPercent)%",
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
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(SavvyPaywallEditorialColors.coralText))
                    }
                }

                Spacer(minLength: 2)

                // Row 4: Honest trial tag (only when eligible) or No trial / Cancel anytime
                if let trialDays = plan.freeTrialDays, trialDays > 0 {
                    Text(languageSettings.localized(
                        english: "\(trialDays) DAYS FREE",
                        traditionalChinese: "享 \(trialDays) 天免費",
                        simplifiedChinese: "享 \(trialDays) 天免费",
                        japanese: "\(trialDays)日間無料",
                        korean: "\(trialDays)일 무료"
                    ))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(SavvyPaywallEditorialColors.coralText)
                    .lineLimit(1)
                } else if !plan.isAnnual {
                    Text(languageSettings.localized(
                        english: "No trial",
                        traditionalChinese: "無免費試用",
                        simplifiedChinese: "无免费试用",
                        japanese: "トライアルなし",
                        korean: "무료 체험 없음"
                    ))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(SavvyPaywallEditorialColors.muted)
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
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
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
        .frame(width: 19, height: 19)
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
}

// MARK: - 3-Node Trial Timeline & Renewal Copy (Guideline 3.1.2)

nonisolated struct SavvyPaywallTimelineNode: Identifiable, Equatable, Sendable {
    let id: String
    let symbol: String
    let dayLabel: String
    let detail: String
    let isReminderRow: Bool
}

enum SavvyPaywallRenewalCopy {
    /// Builds the honest 3-node Trial Timeline (`Today` -> `Day 5` -> `Day 7`) for a trial-eligible plan.
    /// Returns an empty array whenever `plan.freeTrialDays` is nil or non-positive (ineligible or Monthly).
    static func trialTimelineNodes(
        for plan: SavvyPaywallPlan,
        reminderEnabled: Bool,
        language: AppLanguage
    ) -> [SavvyPaywallTimelineNode] {
        guard let trialDays = plan.freeTrialDays,
              trialDays > 0,
              let reminderDay = SavvyPaywallPlan.trialReminderDay(for: trialDays) else {
            return []
        }

        let todayDetail: String
        if let zeroPrice = plan.zeroDisplayPrice {
            todayDetail = language.localized(
                english: "Full access (\(zeroPrice) today)",
                traditionalChinese: "立即解鎖完整功能（今日 \(zeroPrice)）",
                simplifiedChinese: "立即解锁完整功能（今日 \(zeroPrice)）",
                japanese: "すべての機能を利用（本日 \(zeroPrice)）",
                korean: "모든 기능 즉시 이용 (오늘 \(zeroPrice))"
            )
        } else {
            todayDetail = language.localized(
                english: "Full access (Free today)",
                traditionalChinese: "立即解鎖完整功能（今日免費）",
                simplifiedChinese: "立即解锁完整功能（今日免费）",
                japanese: "すべての機能を利用（本日無料）",
                korean: "모든 기능 즉시 이용 (오늘 무료)"
            )
        }

        let reminderDetail: String
        if reminderEnabled {
            reminderDetail = language.localized(
                english: "Trial reminder",
                traditionalChinese: "試用結束前通知提醒",
                simplifiedChinese: "试用结束前通知提醒",
                japanese: "更新前リマインダー通知",
                korean: "체험 종료 전 알림"
            )
        } else {
            reminderDetail = language.localized(
                english: "Cancel anytime in Settings",
                traditionalChinese: "隨時可在設定中取消",
                simplifiedChinese: "随时可在设置中取消",
                japanese: "いつでも設定からキャンセル可能",
                korean: "언제든 설정에서 취소 가능"
            )
        }

        let priceWithUnit = "\(plan.displayPrice)\(plan.shortPeriodSuffix(language: language))"
        let renewalDetail = language.localized(
            english: "Renews at \(priceWithUnit) · Cancel anytime",
            traditionalChinese: "以 \(priceWithUnit) 續訂 · 隨時可取消",
            simplifiedChinese: "以 \(priceWithUnit) 续订 · 随时可取消",
            japanese: "\(priceWithUnit) で更新 · いつでもキャンセル可能",
            korean: "\(priceWithUnit) 갱신 · 언제든 취소 가능"
        )

        return [
            SavvyPaywallTimelineNode(
                id: "today",
                symbol: "lock.open.fill",
                dayLabel: language.localized(
                    english: "Today",
                    traditionalChinese: "今天",
                    simplifiedChinese: "今天",
                    japanese: "今日",
                    korean: "오늘"
                ),
                detail: todayDetail,
                isReminderRow: false
            ),
            SavvyPaywallTimelineNode(
                id: "reminder",
                symbol: reminderEnabled ? "bell.badge.fill" : "calendar.badge.checkmark",
                dayLabel: language.localized(
                    english: "Day \(reminderDay)",
                    traditionalChinese: "第 \(reminderDay) 天",
                    simplifiedChinese: "第 \(reminderDay) 天",
                    japanese: "\(reminderDay)日目",
                    korean: "\(reminderDay)일차"
                ),
                detail: reminderDetail,
                isReminderRow: true
            ),
            SavvyPaywallTimelineNode(
                id: "renewal",
                symbol: "calendar",
                dayLabel: language.localized(
                    english: "Day \(trialDays)",
                    traditionalChinese: "第 \(trialDays) 天",
                    simplifiedChinese: "第 \(trialDays) 天",
                    japanese: "\(trialDays)日目",
                    korean: "\(trialDays)일차"
                ),
                detail: renewalDetail,
                isReminderRow: false
            )
        ]
    }

    static func trialReminderToggleLabel(reminderDay: Int, language: AppLanguage) -> String {
        language.localized(
            english: "Day \(reminderDay) trial reminder",
            traditionalChinese: "第 \(reminderDay) 天試用提醒",
            simplifiedChinese: "第 \(reminderDay) 天试用提醒",
            japanese: "\(reminderDay)日目のトライアル通知",
            korean: "\(reminderDay)일차 체험 알림"
        )
    }

    static func noPaymentDueCopy(language: AppLanguage) -> String {
        language.localized(
            english: "No payment due now",
            traditionalChinese: "今日無須付款",
            simplifiedChinese: "今日无需付款",
            japanese: "今日のお支払いはありません",
            korean: "오늘은 결제되지 않습니다"
        )
    }

    static func directBillingReassurance(language: AppLanguage) -> String {
        language.localized(
            english: "Billed today · Cancel anytime in Apple Settings",
            traditionalChinese: "今日扣款 · 隨時可在 Apple 設定取消",
            simplifiedChinese: "今日扣款 · 随时可在 Apple 设置取消",
            japanese: "本日請求 · Apple の設定からいつでもキャンセル可能",
            korean: "오늘 결제 · Apple 설정에서 언제든 취소 가능"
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
                english: "Free for \(trialDays) days, then \(plan.displayPrice)/\(englishPeriod). Payment is charged to your Apple Account. Auto-renews unless cancelled at least 24 hours before renewal in Settings.",
                traditionalChinese: "免費試用 \(trialDays) 天，之後每 \(zhHantPeriod) \(plan.displayPrice)。款項將向你的 Apple 帳號收取。自動續訂，除非於續訂前至少 24 小時在「設定」取消。",
                simplifiedChinese: "免费试用 \(trialDays) 天，之后每 \(zhHansPeriod) \(plan.displayPrice)。款项将向你的 Apple 账号收取。自动续订，除非在续订前至少 24 小时于“设置”中取消。",
                japanese: "\(trialDays)日間無料、その後は \(jaPeriod) ごとに \(plan.displayPrice)。料金は Apple Account に請求されます。更新の24時間前までに「設定」でキャンセルしない限り自動更新されます。",
                korean: "\(trialDays)일 무료 체험 후 \(koPeriod)마다 \(plan.displayPrice). 결제는 Apple 계정으로 청구됩니다. 갱신 최소 24시간 전까지 ‘설정’에서 취소하지 않으면 자동 갱신됩니다."
            )
        }
        return language.localized(
            english: "Payment is charged to your Apple Account. Auto-renews at \(plan.displayPrice)/\(englishPeriod) unless cancelled 24h before renewal in Settings.",
            traditionalChinese: "款項將向你的 Apple 帳號收取。每 \(zhHantPeriod)以 \(plan.displayPrice) 自動續訂，除非於到期前 24 小時在「設定」取消。",
            simplifiedChinese: "款项将向你的 Apple 账号收取。每 \(zhHansPeriod)以 \(plan.displayPrice) 自动续订，除非在到期前 24 小时于“设置”中取消。",
            japanese: "料金は Apple Account に請求されます。更新の24時間前までに「設定」でキャンセルしない限り、\(jaPeriod) ごとに \(plan.displayPrice) で自動更新されます。",
            korean: "결제는 Apple 계정으로 청구됩니다. 갱신 24시간 전까지 ‘설정’에서 취소하지 않으면 \(koPeriod)마다 \(plan.displayPrice)로 자동 갱신됩니다."
        )
    }
}

/// Compact, honest 3-node trial timeline with integrated Day-5 local notification reminder toggle.
/// Hidden completely whenever the selected plan has no eligible free trial.
struct SavvyPaywallTrialTimelineCard: View {
    @Environment(\.appLanguageSettings) private var languageSettings

    let plan: SavvyPaywallPlan
    @Binding var isReminderEnabled: Bool
    let isDisabled: Bool

    var body: some View {
        let nodes = SavvyPaywallRenewalCopy.trialTimelineNodes(
            for: plan,
            reminderEnabled: isReminderEnabled,
            language: languageSettings.language
        )

        if !nodes.isEmpty,
           let trialDays = plan.freeTrialDays,
           let reminderDay = SavvyPaywallPlan.trialReminderDay(for: trialDays) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                    HStack(alignment: .center, spacing: 10) {
                        timelineGlyph(for: node, isLast: index == nodes.count - 1)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.dayLabel)
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(SavvyPaywallEditorialColors.ink)
                            Text(node.detail)
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(SavvyPaywallEditorialColors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if node.isReminderRow {
                            Toggle(
                                SavvyPaywallRenewalCopy.trialReminderToggleLabel(
                                    reminderDay: reminderDay,
                                    language: languageSettings.language
                                ),
                                isOn: $isReminderEnabled
                            )
                            .labelsHidden()
                            .tint(SavvyPaywallEditorialColors.ink)
                            .controlSize(.small)
                            .disabled(isDisabled)
                            .accessibilityLabel(
                                SavvyPaywallRenewalCopy.trialReminderToggleLabel(
                                    reminderDay: reminderDay,
                                    language: languageSettings.language
                                )
                            )
                            .accessibilityIdentifier("savvyPaywall.trialReminderToggle")
                        }
                    }
                    .padding(.vertical, 3.5)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(SavvyPaywallEditorialColors.timelineCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SavvyPaywallEditorialColors.hairline, lineWidth: 1)
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("savvyPaywall.trialTimeline")
        }
    }

    private func timelineGlyph(for node: SavvyPaywallTimelineNode, isLast: Bool) -> some View {
        let iconColor: Color = {
            if node.id == "today" {
                return SavvyPaywallEditorialColors.ink
            }
            if node.isReminderRow {
                return isReminderEnabled
                    ? SavvyPaywallEditorialColors.coralText
                    : SavvyPaywallEditorialColors.muted
            }
            return SavvyPaywallEditorialColors.muted
        }()

        let badgeFill: Color = {
            if node.id == "today" {
                return SavvyPaywallEditorialColors.ink.opacity(0.08)
            }
            if node.isReminderRow && isReminderEnabled {
                return SavvyPaywallEditorialColors.coral.opacity(0.14)
            }
            return SavvyPaywallEditorialColors.hairline.opacity(0.75)
        }()

        return VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(badgeFill)
                    .frame(width: 24, height: 24)
                Image(systemName: node.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(iconColor)
            }
            if !isLast {
                Rectangle()
                    .fill(SavvyPaywallEditorialColors.hairline)
                    .frame(width: 1.5, height: 8)
            }
        }
        .frame(width: 24)
        .accessibilityHidden(true)
    }
}

// MARK: - Inline Status / Error Banner

struct SavvyPaywallStatusBanner: View {
    @Environment(\.appLanguageSettings) private var languageSettings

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var revealed = false

    var reminderScheduleFailed: Bool = false
    var reminderRescheduledSucceeded: Bool = false
    var onRetryReminder: (() -> Void)? = nil
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: SaveSpace.md) {
            ZStack {
                Circle()
                    .fill(SavvyPaywallEditorialColors.consensusBackground)
                    .frame(width: 76, height: 76)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(SavvyPaywallEditorialColors.consensusForeground)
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

            if reminderScheduleFailed {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "bell.slash.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SavvyPaywallEditorialColors.ink)
                            .accessibilityHidden(true)

                        Text(languageSettings.localized(
                            english: "Your trial is active, but notifications are off so we couldn’t schedule your renewal reminder. Enable notifications in Settings or manage your subscription anytime in Apple Settings.",
                            traditionalChinese: "你的免費試用已啟用，但因未開啟通知權限，無法排程續訂提醒。你可前往系統設定開啟通知，或隨時於 Apple 設定管理訂閱。",
                            simplifiedChinese: "你的免费试用已启用，但因未开启通知权限，无法排程续订提醒。你可前往系统设置开启通知，或随时在 Apple 设置管理订阅。",
                            japanese: "無料トライアルは開始されましたが、通知がオフのため更新リマインダーを設定できませんでした。「設定」から通知をオンにするか、Apple の「設定」でいつでも管理できます。",
                            korean: "무료 체험이 시작되었지만 알림이 꺼져 있어 갱신 알림을 예약하지 못했습니다. 설정에서 알림을 켜거나 Apple 설정에서 언제든 구독을 관리할 수 있어요."
                        ))
                        .font(.footnote)
                        .foregroundStyle(SavvyPaywallEditorialColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        Button {
                            SaveHaptics.tap()
                            openURL(settingsURL)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "gearshape.fill")
                                    .font(.caption.weight(.bold))
                                    .accessibilityHidden(true)
                                Text(languageSettings.localized(
                                    english: "Enable notifications in Settings",
                                    traditionalChinese: "前往設定開啟通知",
                                    simplifiedChinese: "前往设置开启通知",
                                    japanese: "設定で通知をオンにする",
                                    korean: "설정에서 알림 켜기"
                                ))
                                .font(.footnote.weight(.bold))
                            }
                            .foregroundStyle(SavvyPaywallEditorialColors.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.white, in: Capsule())
                            .overlay(
                                Capsule().stroke(SavvyPaywallEditorialColors.hairline, lineWidth: 1)
                            )
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("savvyPaywall.openNotificationSettings")
                    }

                    if let onRetryReminder {
                        Button {
                            SaveHaptics.tap()
                            onRetryReminder()
                        } label: {
                            Text(languageSettings.localized(
                                english: "I enabled notifications — schedule reminder",
                                traditionalChinese: "我已開啟通知，重新排程提醒",
                                simplifiedChinese: "我已开启通知，重新排程提醒",
                                japanese: "通知をオンにしました・リマインダーを再設定",
                                korean: "알림을 켰어요 — 리마인더 다시 예약"
                            ))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SavvyPaywallEditorialColors.muted)
                            .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("savvyPaywall.retryReminder")
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    SavvyPaywallEditorialColors.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(SavvyPaywallEditorialColors.hairline, lineWidth: 0.75)
                )
                .accessibilityIdentifier("savvyPaywall.reminderFailedNotice")
            } else if reminderRescheduledSucceeded {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SavvyPaywallEditorialColors.consensusForeground)
                        .accessibilityHidden(true)

                    Text(languageSettings.localized(
                        english: "Renewal reminder scheduled for 2 days before your trial ends.",
                        traditionalChinese: "已為你排程免費試用結束前 2 天的續訂提醒。",
                        simplifiedChinese: "已为你排程免费试用结束前 2 天的续订提醒。",
                        japanese: "トライアル終了2日前の更新リマインダーを設定しました。",
                        korean: "무료 체험 종료 2일 전 갱신 알림이 예약되었어요."
                    ))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(SavvyPaywallEditorialColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    SavvyPaywallEditorialColors.consensusBackground,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityIdentifier("savvyPaywall.reminderScheduledNotice")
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
                .frame(minHeight: 34)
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
                        .frame(minHeight: 34)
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
                        .frame(minHeight: 34)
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
