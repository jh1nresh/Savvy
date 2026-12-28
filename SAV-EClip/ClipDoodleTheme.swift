import SwiftUI
import UIKit

/// Pure Edits Monochrome Light tokens for Savvy App Clip.
/// Catalog colors (`ClipCanvas` `#FFFFFF`, `ClipCard` `#F2F2F5`, `ClipInk` `#111111`,
/// `ClipMuted` `#6E6E73`, `ClipLine` `#E5E5EA`, `ClipCoral` `#FF4D6D`) stay light-locked.
enum ClipJournalPalette {
    static let canvas = Color("ClipCanvas")
    static let card = Color("ClipCard")
    static let paper = canvas
    static let ink = Color("ClipInk")
    static let muted = Color("ClipMuted")
    static let line = Color("ClipLine")
    static let kraft = Color("ClipKraft")
    static let coral = Color("ClipCoral")
    static let cream = Color("ClipCream")
    static let forest = Color("ClipForest")
    static let cardRadius: CGFloat = 16
    nonisolated static let strokeWidth: CGFloat = 0.5
}

enum ClipEditsPalette {
    static let canvas = Color(red: 1.0, green: 1.0, blue: 1.0)
    static let card = Color(red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 245.0 / 255.0)
    static let ink = Color(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0)
    static let muted = Color(red: 110.0 / 255.0, green: 110.0 / 255.0, blue: 115.0 / 255.0)
    static let hairline = Color(red: 229.0 / 255.0, green: 229.0 / 255.0, blue: 234.0 / 255.0)
    static let roseAccent = Color(red: 1.0, green: 77.0 / 255.0, blue: 109.0 / 255.0)
}

enum ClipJournalLayout {
    static let screenMargin: CGFloat = 20
    static let heroWidth: CGFloat = 393
    static let heroHeight: CGFloat = 360
    static let heroHeightRatio: CGFloat = 0.44
    static let heroMedallion: CGFloat = 104
    static let sheetCornerRadius: CGFloat = 30
    static let wordmarkHeight: CGFloat = 20
    static let wordmarkPlateHeight: CGFloat = 34
    static let chipHeight: CGFloat = 34
    static let avatar: CGFloat = 22
    static let cardPadding: CGFloat = 16
    static let minTap: CGFloat = 44
    static let buttonHeight: CGFloat = 54
    static let secondaryButtonHeight: CGFloat = 50
    static let buttonGap: CGFloat = 12
    static let buttonGroupBottom: CGFloat = 28
    static let stateCircle: CGFloat = 96
    static let stateBadge: CGFloat = 32
    static let stateTitleGap: CGFloat = 20
    static let stateBodyGap: CGFloat = 10
    static let stateBodyMaxWidth: CGFloat = 300
    static let stateTitleMaxWidth: CGFloat = 300
    static let namePointLatin: CGFloat = 25
    static let namePointCJK: CGFloat = 24
    static let listTitlePoint: CGFloat = 23
}

enum ClipJournalType {
    static func system(
        _ size: CGFloat,
        weight: UIFont.Weight,
        relativeTo style: Font.TextStyle
    ) -> Font {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        return Font(UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(for: font))
    }
}

enum ClipDisplayType {
    /// Clean system SF Pro typography for place names, list titles, and state titles.
    static func title(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        ClipJournalType.system(size, weight: .bold, relativeTo: style)
    }

    static var placeName: Font {
        title(
            ClipCopy.usesCJK ? ClipJournalLayout.namePointCJK : ClipJournalLayout.namePointLatin,
            relativeTo: .title2
        )
    }

    static var wordmark: Font {
        Font.system(size: 15, weight: .bold, design: .default)
    }
}

enum ClipCopy {
    static let supportedLanguageCodes = ["en", "zh-Hant", "zh-Hans", "ja", "ko"]

    static var resolvedLanguageCode: String {
        Bundle.preferredLocalizations(
            from: supportedLanguageCodes,
            forPreferences: Locale.preferredLanguages
        ).first ?? "en"
    }

    static var usesTraditionalChinese: Bool {
        resolvedLanguageCode == "zh-Hant"
    }

    static var usesCJK: Bool {
        switch resolvedLanguageCode {
        case "zh-Hant", "zh-Hans", "ja", "ko":
            return true
        default:
            return false
        }
    }

    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: String(localized: String.LocalizationValue(stringLiteral: key)), arguments: arguments)
    }

    static func localized(
        en: String,
        zhHant: String,
        zhHans: String,
        ja: String,
        ko: String
    ) -> String {
        switch resolvedLanguageCode {
        case "zh-Hant": return zhHant
        case "zh-Hans": return zhHans
        case "ja": return ja
        case "ko": return ko
        default: return en
        }
    }

    static var directionsLabel: String {
        localized(en: "Directions", zhHant: "導航", zhHans: "导航", ja: "経路", ko: "길찾기")
    }

    static var saveOnePlaceLabel: String {
        localized(
            en: "Save this place",
            zhHant: "存這家",
            zhHans: "存这家",
            ja: "この場所を保存",
            ko: "이 장소 저장"
        )
    }

    static func saveOnlyStopLabel(_ name: String) -> String {
        localized(
            en: "Save just \(name)",
            zhHant: "只存「\(name)」",
            zhHans: "只存「\(name)」",
            ja: "「\(name)」だけ保存",
            ko: "\(name)만 저장"
        )
    }

    static func listSheetEyebrow(sender: String?, count: Int) -> String {
        if let sender, !sender.isEmpty {
            return localized(
                en: "\(sender)'s list · \(count) spots",
                zhHant: "\(sender) 的清單 · 共 \(count) 家",
                zhHans: "\(sender) 的清单 · 共 \(count) 家",
                ja: "\(sender) さんのリスト · 全\(count)件",
                ko: "\(sender)님의 리스트 · 총 \(count)곳"
            )
        }
        return localized(
            en: "Shared list · \(count) spots",
            zhHant: "分享清單 · 共 \(count) 家",
            zhHans: "分享清单 · 共 \(count) 家",
            ja: "共有リスト · 全\(count)件",
            ko: "공유 리스트 · 총 \(count)곳"
        )
    }

    static func listScrollHint(count: Int) -> String {
        localized(
            en: "Scroll to browse all \(count) spots",
            zhHant: "滑動看全部 \(count) 家",
            zhHans: "滑动查看全部 \(count) 家",
            ja: "スクロールして全\(count)件を見る",
            ko: "스크롤해 전체 \(count)곳 보기"
        )
    }

    static func straightLineDistance(meters: Double) -> String {
        if meters < 1000 {
            let rounded = max(10, Int((meters / 10.0).rounded()) * 10)
            return localized(
                en: "~\(rounded) m",
                zhHant: "直線約 \(rounded) 公尺",
                zhHans: "直线约 \(rounded) 米",
                ja: "直線 約\(rounded)m",
                ko: "직선 약 \(rounded)m"
            )
        }
        let km = String(format: "%.1f", meters / 1000.0)
        return localized(
            en: "~\(km) km",
            zhHant: "直線約 \(km) 公里",
            zhHans: "直线约 \(km) 公里",
            ja: "直線 約\(km) km",
            ko: "직선 약 \(km) km"
        )
    }

    static var noteExpandLabel: String {
        localized(en: "More", zhHant: "展開", zhHans: "展开", ja: "続きを読む", ko: "더보기")
    }

    static var noteDoneLabel: String {
        localized(en: "Done", zhHant: "完成", zhHans: "完成", ja: "完了", ko: "완료")
    }

    static var pendingTagLabel: String {
        localized(en: "Pending", zhHant: "待確認", zhHans: "待确认", ja: "確認待ち", ko: "확인 대기")
    }

    static func pendingCountLabel(_ count: Int) -> String {
        localized(
            en: count == 1 ? "1 place" : "\(count) places",
            zhHant: "\(count) 個地點",
            zhHans: "\(count) 个地点",
            ja: "\(count) 件",
            ko: "\(count)곳"
        )
    }

    static func overlapLabel(count: Int) -> String {
        if count > 2 {
            return localized(
                en: "\(count) saved",
                zhHant: "\(count) 人都存",
                zhHans: "\(count) 人都存",
                ja: "\(count) 人が保存",
                ko: "\(count)명이 저장"
            )
        }
        return localized(
            en: "Both saved",
            zhHant: "雙方都存",
            zhHans: "双方都存",
            ja: "お互いに保存",
            ko: "함께 저장"
        )
    }

    static func saveAllTitle(count: Int) -> String {
        switch resolvedLanguageCode {
        case "zh-Hant":
            return "收進我的地圖（\(count)）"
        case "zh-Hans":
            return "收进我的地图（\(count)）"
        case "en":
            return count == 1 ? "Save to my map" : "Save to my map (\(count))"
        default:
            return format("clip.saveAll", count)
        }
    }

    static func freeCapNotice(limit: Int) -> String {
        localized(
            en: "Free plan saves up to \(limit) spots; extras park safely in Review.",
            zhHant: "免費方案最多直接收進 \(limit) 個地點，其餘將保留於待確認。",
            zhHans: "免费方案最多直接收进 \(limit) 个地点，其余将保留于待确认。",
            ja: "無料プランは最大 \(limit) 件まで保存可能。残りは確認待ちに保留されます。",
            ko: "무료 플랜은 최대 \(limit)곳까지 저장되며, 나머지는 확인 대기에 보관됩니다."
        )
    }
}

struct ClipWordmark: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ClipEditsPalette.roseAccent)
                .frame(width: 6, height: 6)
            Text("Savvy")
                .font(ClipDisplayType.wordmark)
                .tracking(-0.3)
                .foregroundStyle(ClipEditsPalette.ink)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(height: ClipJournalLayout.wordmarkHeight, alignment: .center)
        .accessibilityHidden(true)
    }
}

struct ClipWordmarkPlate: View {
    var body: some View {
        ClipWordmark()
            .padding(.horizontal, 12)
            .frame(height: ClipJournalLayout.wordmarkPlateHeight)
            .background(ClipEditsPalette.canvas.opacity(0.96), in: Capsule())
            .overlay {
                Capsule()
                    .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            }
            .shadow(color: ClipEditsPalette.ink.opacity(0.08), radius: 10, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("clip.wordmark")
    }
}

struct ClipDisplayTitle: View {
    let text: String
    var pointSize: CGFloat = 24
    var relativeTo: Font.TextStyle = .title2
    var color: Color = ClipEditsPalette.ink
    var alignment: TextAlignment = .center
    var maxWidth: CGFloat = ClipJournalLayout.stateTitleMaxWidth
    var accessibilityID: String? = nil

    var body: some View {
        Text(text)
            .font(ClipDisplayType.title(pointSize, relativeTo: relativeTo))
            .tracking(-0.4)
            .foregroundStyle(color)
            .multilineTextAlignment(alignment)
            .lineLimit(3)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: maxWidth, alignment: frameAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(ClipOptionalAccessibilityID(accessibilityID))
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: return .leading
        case .trailing: return .trailing
        default: return .center
        }
    }
}

private struct ClipOptionalAccessibilityID: ViewModifier {
    let identifier: String?

    init(_ identifier: String?) {
        self.identifier = identifier
    }

    func body(content: Content) -> some View {
        if let identifier, !identifier.isEmpty {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// Pure `#FFFFFF` Edits canvas (no dot grid).
struct ClipDottedBackground: View {
    var body: some View {
        ClipEditsPalette.canvas
    }
}

enum ClipStickerKind: String {
    case noodle, coffee, bar, stay, shop, landmark, lantern, place, seal

    static func forHero(_ raw: String?) -> ClipStickerKind {
        let value = (raw ?? "").lowercased()
        if value.contains("cafe") || value.contains("coffee") || value.contains("tea") || value.contains("咖啡") || value.contains("茶") {
            return .coffee
        }
        if value.contains("bar") || value.contains("pub") || value.contains("wine") || value.contains("酒") {
            return .bar
        }
        if value.contains("stay") || value.contains("hotel") || value.contains("宿") || value.contains("旅") {
            return .stay
        }
        if value.contains("shop") || value.contains("store") || value.contains("market") || value.contains("購") || value.contains("市") {
            return .shop
        }
        if value.contains("attraction") || value.contains("museum") || value.contains("shrine") || value.contains("park") || value.contains("景") || value.contains("館") {
            return .landmark
        }
        if value.contains("food") || value.contains("restaurant") || value.contains("noodle") || value.contains("dining") || value.contains("pizza") || value.contains("餐") || value.contains("麵") || value.contains("面") || value.contains("食") {
            return .noodle
        }
        return .place
    }

    var systemImage: String {
        switch self {
        case .noodle: return "fork.knife"
        case .coffee: return "cup.and.saucer.fill"
        case .bar: return "wineglass.fill"
        case .stay: return "bed.double.fill"
        case .shop: return "bag.fill"
        case .landmark: return "building.columns.fill"
        case .lantern: return "sparkles"
        case .place: return "mappin.and.ellipse"
        case .seal: return "bookmark.fill"
        }
    }
}

struct ClipHeroSticker: View {
    let kind: ClipStickerKind
    var size: CGFloat = ClipJournalLayout.heroMedallion

    var body: some View {
        let cornerRadius = max(12, size * 0.27)
        let iconSize = max(16, size * 0.38)
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(ClipEditsPalette.card)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            Image(systemName: kind.systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(ClipEditsPalette.ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ClipSharerChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(ClipEditsPalette.card)
                Text(String(name.prefix(1)).uppercased())
                    .font(ClipJournalType.system(11, weight: .bold, relativeTo: .caption))
                    .foregroundStyle(ClipEditsPalette.ink)
            }
            .frame(width: ClipJournalLayout.avatar, height: ClipJournalLayout.avatar)
            Text(ClipCopy.format("clip.from", name))
                .font(ClipJournalType.system(13, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(ClipEditsPalette.ink)
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: ClipJournalLayout.chipHeight)
        .background(ClipEditsPalette.canvas.opacity(0.96), in: Capsule())
        .overlay {
            Capsule()
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
        }
        .shadow(color: ClipEditsPalette.ink.opacity(0.08), radius: 10, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ClipCopy.format("clip.from", name))
        .accessibilityIdentifier("clip.sharer")
    }
}

/// Pure Edits Monochrome Light friend note with a delicate rose-coral left accent bar.
struct ClipWashiNote: View {
    let text: String
    var attribution: String? = nil
    var compact: Bool = false
    var borderless: Bool = false
    var maxLines: Int? = nil
    var onExpand: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 8 : 10) {
            Capsule()
                .fill(ClipEditsPalette.roseAccent)
                .frame(width: compact ? 2 : 2.5)
                .padding(.vertical, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Text(text)
                    .font(
                        compact
                            ? ClipJournalType.system(13, weight: .regular, relativeTo: .footnote)
                            : ClipJournalType.system(15, weight: .regular, relativeTo: .body)
                    )
                    .foregroundStyle(ClipEditsPalette.ink)
                    .lineSpacing(compact ? 1.5 : 2)
                    .lineLimit(maxLines)
                    .fixedSize(horizontal: false, vertical: true)

                if (attribution?.isEmpty == false) || onExpand != nil {
                    HStack(alignment: .center, spacing: 8) {
                        if let attribution, !attribution.isEmpty {
                            Text("— \(ClipCopy.format("clip.noteBy", attribution))")
                                .font(
                                    ClipJournalType.system(
                                        compact ? 11 : 12,
                                        weight: .medium,
                                        relativeTo: .caption
                                    )
                                )
                                .foregroundStyle(ClipEditsPalette.muted)
                                .lineLimit(1)
                                .accessibilityIdentifier("clip.friendNote.by")
                        }
                        if let onExpand {
                            Button(action: onExpand) {
                                Text(ClipCopy.noteExpandLabel)
                                    .font(ClipJournalType.system(12, weight: .semibold, relativeTo: .caption))
                                    .foregroundStyle(ClipEditsPalette.ink)
                                    .underline()
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("clip.friendNote.expand")
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, borderless ? 0 : (compact ? 10 : 14))
        .padding(.vertical, borderless ? 2 : (compact ? 8 : 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !borderless {
                RoundedRectangle(cornerRadius: compact ? 12 : ClipJournalPalette.cardRadius, style: .continuous)
                    .fill(ClipEditsPalette.card)
            }
        }
        .overlay {
            if !borderless {
                RoundedRectangle(cornerRadius: compact ? 12 : ClipJournalPalette.cardRadius, style: .continuous)
                    .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clip.friendNote")
    }
}

private struct ClipEditsPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Compact `#F2F2F5` capsule secondary CTA matching Savvy's Image 2 `導航` / `Directions` button.
struct ClipDirectionsPillButton: View {
    let title: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "location.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(ClipJournalType.system(15, weight: .semibold, relativeTo: .subheadline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(ClipEditsPalette.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: ClipJournalLayout.buttonHeight)
            .background(ClipEditsPalette.card, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(ClipEditsPressButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .frame(minHeight: ClipJournalLayout.minTap)
        .accessibilityLabel(accessibilityLabel)
    }
}

struct ClipJournalPrimaryButton: View {
    let title: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ClipJournalType.system(16, weight: .semibold, relativeTo: .headline))
                .monospacedDigit()
                .foregroundStyle(ClipEditsPalette.canvas)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: ClipJournalLayout.buttonHeight)
                .background(ClipEditsPalette.ink, in: Capsule())
                .shadow(color: ClipEditsPalette.ink.opacity(0.08), radius: 8, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(ClipEditsPressButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.48)
        .frame(minHeight: ClipJournalLayout.minTap)
    }
}

struct ClipJournalSecondaryButton: View {
    let title: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ClipJournalType.system(16, weight: .semibold, relativeTo: .headline))
                .monospacedDigit()
                .foregroundStyle(ClipEditsPalette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: ClipJournalLayout.secondaryButtonHeight)
                .background(ClipEditsPalette.card, in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(ClipEditsPressButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.48)
        .frame(minHeight: ClipJournalLayout.minTap)
    }
}

struct ClipListSaveCountTable: View {
    let counts: ClipListSaveCounts

    var body: some View {
        VStack(spacing: 0) {
            row(ClipCopy.string("clip.listSaved.row.new"), counts.newlySaved, highlight: false)
            Divider().overlay(ClipEditsPalette.hairline)
            row(ClipCopy.string("clip.listSaved.row.already"), counts.alreadySaved, highlight: false)
            Divider().overlay(ClipEditsPalette.hairline)
            row(ClipCopy.string("clip.listSaved.row.over"), counts.overCap, highlight: counts.overCap > 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(
            ClipEditsPalette.card,
            in: RoundedRectangle(cornerRadius: ClipJournalPalette.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: ClipJournalPalette.cardRadius, style: .continuous)
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
        }
        .accessibilityIdentifier("clip.list.counts")
    }

    private func row(_ title: String, _ value: Int, highlight: Bool) -> some View {
        HStack {
            Text(title)
                .font(ClipJournalType.system(15, weight: .regular, relativeTo: .body))
                .foregroundStyle(highlight ? ClipEditsPalette.roseAccent : ClipEditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Text("\(value)")
                .font(ClipJournalType.system(16, weight: .semibold, relativeTo: .headline))
                .monospacedDigit()
                .foregroundStyle(highlight ? ClipEditsPalette.roseAccent : ClipEditsPalette.ink)
                .accessibilityIdentifier(highlight ? "clip.list.counts.over" : "clip.list.counts.value")
        }
        .padding(.vertical, 12)
    }
}

struct ClipStateIllustration: View {
    let sticker: ClipStickerKind
    let badge: String

    var body: some View {
        ZStack {
            Circle()
                .fill(ClipEditsPalette.card)
            Circle()
                .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            Image(systemName: sticker.systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(ClipEditsPalette.ink)
        }
        .frame(width: ClipJournalLayout.stateCircle, height: ClipJournalLayout.stateCircle)
        .overlay(alignment: .topTrailing) {
            if !badge.isEmpty {
                ZStack {
                    Circle()
                        .fill(ClipEditsPalette.canvas)
                    Circle()
                        .stroke(ClipEditsPalette.hairline, lineWidth: 1)
                    if badge == "✕" {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(ClipEditsPalette.roseAccent)
                    } else {
                        Text(badge)
                            .font(ClipJournalType.system(14, weight: .bold, relativeTo: .headline))
                            .foregroundStyle(ClipEditsPalette.roseAccent)
                    }
                }
                .frame(width: ClipJournalLayout.stateBadge, height: ClipJournalLayout.stateBadge)
                .offset(x: 6, y: -4)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ClipLoadingDots: View {
    var reduceMotion: Bool
    @State private var activeDot = 0

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                let isActive = !reduceMotion && activeDot == index
                Circle()
                    .fill(ClipEditsPalette.ink)
                    .frame(width: 7, height: 7)
                    .opacity(reduceMotion ? 0.55 : (isActive ? 0.92 : 0.24))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: activeDot)
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { break }
                activeDot = (activeDot + 1) % 3
            }
        }
        .accessibilityHidden(true)
    }
}

struct ClipMapsTextLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "location.fill")
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(ClipJournalType.system(15, weight: .semibold, relativeTo: .subheadline))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(ClipEditsPalette.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: ClipJournalLayout.secondaryButtonHeight)
            .background(ClipEditsPalette.card, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(ClipEditsPalette.hairline, lineWidth: ClipJournalPalette.strokeWidth)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(ClipEditsPressButtonStyle())
        .frame(minHeight: ClipJournalLayout.minTap)
    }
}

struct ClipOwnedPhoto: View {
    let url: URL
    var category: String? = nil
    var isThumbnail: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AsyncImage(
            url: url,
            transaction: Transaction(animation: reduceMotion ? nil : .easeOut(duration: 0.2))
        ) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            default:
                ZStack {
                    ClipEditsPalette.card
                    Image(systemName: ClipStickerKind.forHero(category).systemImage)
                        .font(.system(size: isThumbnail ? 18 : 34, weight: .medium))
                        .foregroundStyle(ClipEditsPalette.muted.opacity(0.65))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        if self == .largeTitle { return .largeTitle }
        if self == .title { return .title1 }
        if self == .title2 { return .title2 }
        if self == .title3 { return .title3 }
        if self == .headline { return .headline }
        if self == .subheadline { return .subheadline }
        if self == .callout { return .callout }
        if self == .footnote { return .footnote }
        if self == .caption { return .caption1 }
        if self == .caption2 { return .caption2 }
        return .body
    }
}
