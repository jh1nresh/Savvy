import SwiftUI
import UIKit

// MARK: - Visual Style Adaptation

enum ConsensusCardStyle {
    /// Native rounded card used in `LivePlaceDetail` and `LivePublicDiscoveryDetail`.
    case liveCard
}

private enum ConsensusSemanticPalette {
    static let emeraldInk = Color(light: "177045", dark: "A7F3C2")
    static let emeraldFill = Color(light: "DEF5E8", dark: "173928")
    static let emeraldTintFill = Color(light: "EBF8F0", dark: "162E22")
    static let emeraldDot = Color(light: "1E8550", dark: "52D68A")
    static let emeraldStroke = Color(light: "B5E2C8", dark: "2E6F4E")

    static let amberInk = Color(light: "9A4E08", dark: "FCD385")
    static let amberTintFill = Color(light: "FDF3E7", dark: "332414")
    static let amberDot = Color(light: "C46A10", dark: "F5AE4B")

    static let blueInk = Color(light: "1E5296", dark: "9BC5FF")
    static let blueButtonFill = Color(light: "1E5296", dark: "3A7BD5")
    static let blueTintFill = Color(light: "EDF4FC", dark: "19293D")
    static let blueSoftButtonFill = Color(light: "DCEBFA", dark: "223854")
    static let blueStroke = Color(light: "C4D9F2", dark: "2E4C73")
}

// MARK: - Compact Saved Card Indicator Pill

/// Lightweight badge shown on Saved cards when unbiased cross-platform insights exist.
struct ConsensusIndicatorPill: View {
    let resolved: ResolvedPlaceConsensus
    let language: AppLanguage
    var isDarkSurface: Bool = false

    init(resolved: ResolvedPlaceConsensus, language: AppLanguage, isDarkSurface: Bool = false) {
        self.resolved = resolved
        self.language = language
        self.isDarkSurface = isDarkSurface
    }

    init(resolved: ResolvedPlaceConsensus, chinese: Bool, isDarkSurface: Bool = false) {
        self.init(resolved: resolved, language: chinese ? .traditionalChinese : .english, isDarkSurface: isDarkSurface)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.shield.fill")
                .font(.caption2.weight(.bold))
            Text(resolved.compactBadgeLabel(language: language))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isDarkSurface ? Color(hex: "B8F5CC") : ConsensusSemanticPalette.emeraldInk)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(
                isDarkSurface
                    ? Color(hex: "1A4733").opacity(0.92)
                    : ConsensusSemanticPalette.emeraldFill
            )
        )
        .overlay(
            Capsule().strokeBorder(
                isDarkSurface
                    ? Color(hex: "73D99E").opacity(0.45)
                    : ConsensusSemanticPalette.emeraldStroke,
                lineWidth: 0.8
            )
        )
        .accessibilityLabel(resolved.compactBadgeLabel(language: language))
    }
}

// MARK: - Main "別人怎麼說" Unbiased Consensus Section

/// Displays zero-ad cross-platform social consensus (balanced Highlights + Honest Caveats),
/// attributed creator/platform links (never rehosted full text/images), and — for `CN_MAINLAND`
/// places — a compact 進大陸安心條 + one-tap full-screen 中文打車卡 (Taxi Card).
@MainActor
struct UnbiasedConsensusSection: View {
    let resolved: ResolvedPlaceConsensus
    var style: ConsensusCardStyle = .liveCard
    var clientSurface: PlaceTrustFeedbackSurface? = nil
    /// Gated off until `POST /public/v0/places/:id/feedback` is deployed on the backend.
    var showsFeedbackStrip: Bool = false

    @ObservedObject private var consensusStore = CanonicalSocialConsensusStore.shared
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.openURL) private var openURL
    @State private var showAllSources = false
    @State private var showTaxiCard = false
    @State private var recentlyRecordedFeedback = false
    @State private var feedbackFailed = false
    @State private var refreshStatus: PlaceReviewRefreshStatus?
    @State private var copiedDishID: String?

    private var liveResolved: ResolvedPlaceConsensus {
        consensusStore.resolvedPlace(bySavvyID: resolved.place.savvyPlaceId) ?? resolved
    }

    private var effectiveSurface: PlaceTrustFeedbackSurface {
        clientSurface ?? .iosMap
    }

    private var feedbackChips: [PlaceTrustFeedbackSignal] {
        var chips: [PlaceTrustFeedbackSignal] = [.helpfulConsensus, .suspectedAdShill, .placeClosed]
        if liveResolved.place.isMainlandChina {
            chips.append(contentsOf: [.foreignCardOk, .foreignCardFailed])
        }
        return chips
    }

    private var activeLanguage: AppLanguage { language.language }
    private var consensus: CanonicalSocialConsensus { liveResolved.consensus }
    private var verifiedSources: [PlaceSocialSource] { liveResolved.verifiedSources }
    private var displaySummaryText: String { consensus.displaySummary(language: activeLanguage) }
    private var displayHighlightsList: [String] { consensus.displayHighlights(language: activeLanguage) }
    private var displayCaveatsList: [String] { consensus.displayCaveats(language: activeLanguage) }
    private var mustOrderDishes: [CanonicalMustOrderDish] { consensus.validMustOrder }
    private var isRefreshingReviews: Bool {
        consensusStore.refreshingPlaceIDs.contains(liveResolved.place.savvyPlaceId)
    }

    private var primaryInk: Color { Color.primary }
    private var secondaryInk: Color { Color.secondary }
    private var surfaceFill: Color { Color(.secondarySystemBackground) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader

            if !activeLanguage.isChinese && consensus.hasEnglishConsensus {
                englishDistillationNote
            } else if activeLanguage == .english && liveResolved.effectiveSourceCount > 0 {
                Text("English reviews aren’t available yet.")
                    .font(.subheadline)
                    .foregroundStyle(secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("savvy.consensus.englishUnavailable")
            }

            if !displaySummaryText.isEmpty {
                Text(displaySummaryText)
                    .font(.subheadline)
                    .foregroundStyle(primaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !mustOrderDishes.isEmpty {
                mustOrderBlock
            }

            if !displayHighlightsList.isEmpty {
                bulletBlock(
                    title: copy("Real highlights", "真實亮點", "真实亮点", "良いポイント", "실제 장점"),
                    icon: "hand.thumbsup.fill",
                    headerTint: ConsensusSemanticPalette.emeraldInk,
                    dotTint: ConsensusSemanticPalette.emeraldDot,
                    fill: ConsensusSemanticPalette.emeraldTintFill,
                    items: displayHighlightsList,
                    identifier: "savvy.consensus.highlights"
                )
            }

            if !displayCaveatsList.isEmpty {
                bulletBlock(
                    title: copy("Honest watch-outs", "避雷提醒", "避坑提醒", "注意点", "솔직한 주의사항"),
                    icon: "exclamationmark.triangle.fill",
                    headerTint: ConsensusSemanticPalette.amberInk,
                    dotTint: ConsensusSemanticPalette.amberDot,
                    fill: ConsensusSemanticPalette.amberTintFill,
                    items: displayCaveatsList,
                    identifier: "savvy.consensus.caveats"
                )
            }

            if let chinaKit = liveResolved.chinaKit {
                InboundChinaSurvivalStrip(
                    place: liveResolved.place,
                    kit: chinaKit,
                    language: activeLanguage,
                    style: style,
                    onOpenTaxiCard: { showTaxiCard = true }
                )
            }

            liveRefreshRow

            if !verifiedSources.isEmpty {
                sourcesBlock
            }

            if showsFeedbackStrip {
                feedbackStrip
            }

            transparencyFooter
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvy.consensus.section")
        .onChange(of: resolved.place.savvyPlaceId) { _, _ in
            refreshStatus = nil
            copiedDishID = nil
            recentlyRecordedFeedback = false
            feedbackFailed = false
        }
        .fullScreenCover(isPresented: $showTaxiCard) {
            if let chinaKit = liveResolved.chinaKit {
                ChinaTaxiCardSheet(
                    place: liveResolved.place,
                    kit: chinaKit,
                    language: activeLanguage,
                    onClose: { showTaxiCard = false }
                )
            }
        }
    }

    @ViewBuilder
    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(surfaceFill)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private var sectionHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(copy("What people say", "別人怎麼說", "大家怎么说", "みんなのリアル評価", "사람들의 실제 후기"))
                    .font(.headline)
                    .foregroundStyle(primaryInk)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                zeroAdPill
            }

            HStack(spacing: 6) {
                Text(consensusMetaLine)
                    .font(.caption)
                    .foregroundStyle(secondaryInk)
                if consensus.antiAdBadge.quarantinedCount > 0 {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(secondaryInk)
                    Text(copy(
                        "\(consensus.antiAdBadge.quarantinedCount) promo filtered",
                        "已過濾 \(consensus.antiAdBadge.quarantinedCount) 則業配",
                        "已过滤 \(consensus.antiAdBadge.quarantinedCount) 条推广",
                        "PR投稿 \(consensus.antiAdBadge.quarantinedCount) 件を除外",
                        "광고 \(consensus.antiAdBadge.quarantinedCount)건 제외"
                    ))
                    .font(.caption)
                    .foregroundStyle(secondaryInk)
                }
            }
        }
    }

    private var zeroAdPill: some View {
        let badgeText: String
        switch activeLanguage {
        case .traditionalChinese:
            badgeText = consensus.antiAdBadge.labelZh.isEmpty ? "無業配共識" : consensus.antiAdBadge.labelZh
        case .english:
            badgeText = consensus.antiAdBadge.labelEn.isEmpty ? "Zero paid ads" : consensus.antiAdBadge.labelEn
        case .simplifiedChinese:
            badgeText = "无广真实口碑"
        case .japanese:
            badgeText = "PRなしのリアル評価"
        case .korean:
            badgeText = "광고 없는 진짜 후기"
        }
        return HStack(spacing: 4) {
            Image(systemName: "checkmark.shield.fill")
                .font(.caption2.weight(.bold))
            Text(badgeText)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(ConsensusSemanticPalette.emeraldInk)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(ConsensusSemanticPalette.emeraldFill, in: Capsule())
        .accessibilityIdentifier("savvy.consensus.zeroAdBadge")
    }

    private var consensusMetaLine: String {
        let sourceCount = liveResolved.effectiveSourceCount
        let creatorCount = liveResolved.effectiveCreatorCount
        switch activeLanguage {
        case .traditionalChinese:
            if sourceCount == 0 {
                return "尚無 2025–2026 公開分享 · 可即時查詢"
            }
            if creatorCount > 1 {
                return "無業配共識 · \(sourceCount) 則跨平台分享 · \(creatorCount) 位創作者"
            }
            return "無業配共識 · \(sourceCount) 則跨平台分享"
        case .simplifiedChinese:
            if sourceCount == 0 {
                return "暂无 2025–2026 公开分享 · 可实时查询"
            }
            if creatorCount > 1 {
                return "无广真实口碑 · \(sourceCount) 条跨平台分享 · \(creatorCount) 位创作者"
            }
            return "无广真实口碑 · \(sourceCount) 条跨平台分享"
        case .japanese:
            if sourceCount == 0 {
                return "2025–2026 年の公開投稿はまだありません · 下から最新検索できます"
            }
            if creatorCount > 1 {
                return "PRなし評価 · 投稿 \(sourceCount) 件 · 投稿者 \(creatorCount) 人"
            }
            return "PRなし評価 · 投稿 \(sourceCount) 件"
        case .korean:
            if sourceCount == 0 {
                return "2025–2026 공개 후기가 아직 없어요 · 아래에서 실시간 조회"
            }
            if creatorCount > 1 {
                return "광고 없는 후기 · 게시물 \(sourceCount)개 · 작성자 \(creatorCount)명"
            }
            return "광고 없는 후기 · 게시물 \(sourceCount)개"
        case .english:
            if sourceCount == 0 {
                return "No cached 2025–2026 posts yet · check live below"
            }
            let postLabel = sourceCount == 1 ? "1 post" : "\(sourceCount) posts"
            if creatorCount > 1 {
                return "Ad-free consensus · \(postLabel) · \(creatorCount) creators"
            }
            return "Ad-free consensus · \(postLabel)"
        }
    }

    private var englishDistillationNote: some View {
        let regionScopeEn: String
        let regionScopeJa: String
        let regionScopeKo: String
        switch liveResolved.place.regionJurisdiction {
        case .tw:
            regionScopeEn = "Taiwan"
            regionScopeJa = "台湾"
            regionScopeKo = "대만"
        case .cnMainland:
            regionScopeEn = "China"
            regionScopeJa = "中国本土"
            regionScopeKo = "중국 본토"
        case .hkMo:
            regionScopeEn = "Hong Kong & Macau"
            regionScopeJa = "香港・マカオ"
            regionScopeKo = "홍콩·마카오"
        case .global:
            let cityLabel = liveResolved.place.formattedCityName
            regionScopeEn = cityLabel.isEmpty ? "local" : cityLabel
            regionScopeJa = cityLabel.isEmpty ? "現地" : cityLabel
            regionScopeKo = cityLabel.isEmpty ? "현지" : cityLabel
        }
        let prefixEn = regionScopeEn == "local" ? "local 2025–2026" : "local 2025–2026 \(regionScopeEn)"
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "sparkles")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(secondaryInk)
                .padding(.top, 1)
            Text(copy(
                "Distilled from \(prefixEn) social posts · zero paid ads.",
                "整理自當地 2025–2026 社群貼文 · 無業配。",
                "整理自当地 2025–2026 社交帖子 · 无广真实口碑。",
                "\(regionScopeJa)の 2025–2026 年 SNS 投稿から要約 · PRなし。",
                "\(regionScopeKo) 2025–2026 SNS 게시물에서 요약 · 광고 없음."
            ))
            .font(.caption2)
            .foregroundStyle(secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("savvy.consensus.englishNote")
    }

    private var mustOrderBlock: some View {
        let isEnglishCity = liveResolved.place.isEnglishSpeakingCity
        let copyHint: String?
        switch activeLanguage {
        case .traditionalChinese, .simplifiedChinese:
            copyHint = nil
        case .english, .japanese, .korean:
            if liveResolved.place.regionJurisdiction == .global {
                if isEnglishCity {
                    copyHint = copy("· Tap to copy", "", "", "· タップしてコピー", "· 탭하여 복사")
                } else {
                    copyHint = copy("· Tap to copy local name", "", "", "· タップして現地名をコピー", "· 탭하여 현지 이름 복사")
                }
            } else {
                copyHint = copy("· Tap to copy Chinese", "", "", "· タップして中国語名をコピー", "· 탭하여 중국어 이름 복사")
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(copy("Point & Order", "必點招牌", "必点招牌", "定番メニュー", "추천 메뉴"), systemImage: "fork.knife")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(primaryInk)
                if let copyHint {
                    Text(copyHint).font(.caption2).foregroundStyle(secondaryInk)
                }
            }

            ConsensusChipFlowLayout(spacing: 7, rowSpacing: 7) {
                ForEach(Array(mustOrderDishes.prefix(8))) { dish in
                    let isCopied = copiedDishID == dish.id
                    Button {
                        SaveHaptics.select()
                        UIPasteboard.general.string = dish.copyableMenuName(isEnglishSpeakingCity: isEnglishCity)
                        copiedDishID = dish.id
                    } label: {
                        HStack(spacing: 5) {
                            Text(dish.displayLabel(language: activeLanguage, isEnglishSpeakingCity: isEnglishCity))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(primaryInk)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if isCopied {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(ConsensusSemanticPalette.emeraldInk)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isCopied
                                        ? ConsensusSemanticPalette.emeraldStroke
                                        : Color.primary.opacity(0.12),
                                    lineWidth: 0.9
                                )
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("savvy.consensus.mustOrder.\(dish.id)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvy.consensus.mustOrder")
    }

    private var liveRefreshRow: some View {
        let placeID = liveResolved.place.savvyPlaceId
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard !isRefreshingReviews else { return }
                SaveHaptics.tap()
                refreshStatus = nil
                Task { refreshStatus = await consensusStore.refreshPlaceReviews(savvyPlaceID: placeID) }
            } label: {
                HStack(spacing: 7) {
                    if isRefreshingReviews {
                        ProgressView().controlSize(.small).tint(primaryInk)
                        Text(copy(
                            "Checking 2025–2026 posts…",
                            "正在查 2025–2026 最新評價…",
                            "正在查 2025–2026 最新评价…",
                            "2025–2026 年の最新投稿を確認中…",
                            "2025–2026 최신 후기 확인 중…"
                        ))
                    } else {
                        Image(systemName: "arrow.clockwise").font(.caption.weight(.bold))
                        Text(copy(
                            "Fetch 2025–2026 reviews",
                            "即時查 2025–2026 大家怎麼說",
                            "实时查 2025–2026 大家怎么说",
                            "2025–2026 年の最新評価を検索",
                            "2025–2026 최신 후기 조회"
                        ))
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(primaryInk)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )
            }
            .savvyPressFeedback()
            .disabled(isRefreshingReviews)
            .accessibilityIdentifier("savvy.consensus.refreshButton")

            if let status = refreshStatus {
                let presentation = refreshStatusPresentation(for: status)
                Text(presentation.message)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(presentation.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("savvy.consensus.refreshStatus")
            }
        }
    }

    private func refreshStatusPresentation(for status: PlaceReviewRefreshStatus) -> (message: String, color: Color) {
        let green = ConsensusSemanticPalette.emeraldInk
        let amber = ConsensusSemanticPalette.amberInk
        switch status {
        case .updated(let added) where added > 0:
            return (copy(
                "Updated · +\(added) new 2025–2026 \(added == 1 ? "review" : "reviews")",
                "已更新 · 新增 \(added) 則 2025–2026 公開評價",
                "已更新 · 新增 \(added) 条 2025–2026 公开评价",
                "更新しました · 2025–2026 年の公開評価 +\(added) 件",
                "업데이트됨 · 2025–2026 공개 후기 +\(added)건"
            ), green)
        case .updated:
            return (copy(
                "Updated with fresh 2025–2026 consensus",
                "已更新最新 2025–2026 口碑共識",
                "已更新最新 2025–2026 口碑共识",
                "最新の 2025–2026 年評価に更新しました",
                "최신 2025–2026 후기로 업데이트했어요"
            ), green)
        case .cached24h:
            return (copy(
                "Already refreshed in the last 24h — up to date",
                "24 小時內已更新過，目前為最新口碑",
                "24 小时内已更新过，当前为最新口碑",
                "24時間以内に更新済みです（最新状態）",
                "최근 24시간 내 업데이트된 최신 정보예요"
            ), secondaryInk)
        case .noneFound:
            return (copy(
                "No newer 2025–2026 public reviews found yet",
                "目前尚未找到更新的 2025–2026 公開討論",
                "目前尚未找到更新的 2025–2026 公开讨论",
                "これ以上新しい 2025–2026 年の公開投稿はまだありません",
                "더 새로운 2025–2026 공개 후기를 아직 찾지 못했어요"
            ), secondaryInk)
        case .rateLimited:
            return (copy(
                "Too many live checks right now — try again shortly",
                "即時查詢太頻繁，請稍後再試",
                "实时查询过于频繁，请稍后再试",
                "検索が集中しています。少ししてからもう一度お試しください",
                "실시간 조회 요청이 많아요. 잠시 후 다시 시도해 주세요"
            ), amber)
        case .failed:
            return (copy(
                "Live review check unavailable — try again later",
                "暫時無法連線即時查詢，請稍後再試",
                "暂时无法连接实时查询，请稍后再试",
                "現在リアルタイム検索を利用できません。後ほどお試しください",
                "실시간 후기 조회에 연결할 수 없어요. 나중에 다시 시도해 주세요"
            ), Color.saveError)
        }
    }

    private func bulletBlock(
        title: String,
        icon: String,
        headerTint: Color,
        dotTint: Color,
        fill: Color,
        items: [String],
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(headerTint)

            ForEach(Array(items.prefix(4).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(dotTint)
                        .frame(width: 5, height: 5)
                        .padding(.top, 6)
                    Text(item)
                        .font(.subheadline)
                        .foregroundStyle(primaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
        .accessibilityIdentifier(identifier)
    }

    private var sourcesBlock: some View {
        let visibleSources = showAllSources ? verifiedSources : Array(verifiedSources.prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            Text(copy("Attributed public sources", "跨平台公開來源", "跨平台公开来源", "出典元の公開投稿", "출처가 표기된 공개 후기"))
                .font(.caption.weight(.bold))
                .foregroundStyle(secondaryInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(verifiedSources) { source in
                        if let url = source.externalURL {
                            Button {
                                openURL(url)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: source.platformSymbol)
                                        .font(.caption2.weight(.semibold))
                                    Text(source.attributionHandleLabel)
                                        .font(.caption.weight(.semibold))
                                    Text("· \(source.platformDisplayName(language: activeLanguage))")
                                        .font(.caption2)
                                        .foregroundStyle(secondaryInk)
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(secondaryInk)
                                }
                                .foregroundStyle(primaryInk)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule().fill(Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                                )
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("savvy.consensus.sourcePill.\(source.linkId)")
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(visibleSources) { source in
                    if let url = source.externalURL {
                        Button {
                            openURL(url)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(source.attributionHandleLabel)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(primaryInk)
                                        Text(source.platformDisplayName(language: activeLanguage))
                                            .font(.caption2)
                                            .foregroundStyle(secondaryInk)
                                        if source.trustTier == "verified_viral" {
                                            Text(copy("Popular", "熱門討論", "热门讨论", "話題", "인기"))
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(ConsensusSemanticPalette.emeraldInk)
                                        }
                                    }
                                    Text(source.evidenceQuote)
                                        .font(.caption)
                                        .foregroundStyle(secondaryInk)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption)
                                    .foregroundStyle(secondaryInk)
                                    .padding(.top, 2)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if verifiedSources.count > 3 {
                Button {
                    SaveHaptics.tap()
                    showAllSources.toggle()
                } label: {
                    Label(
                        showAllSources
                            ? copy("Show fewer sources", "收合部分來源", "收起部分来源", "出典を折りたたむ", "출처 접기")
                            : copy("Show all \(verifiedSources.count) sources", "查看全部 \(verifiedSources.count) 則來源", "查看全部 \(verifiedSources.count) 条来源", "全 \(verifiedSources.count) 件の出典を見る", "출처 \(verifiedSources.count)개 모두 보기"),
                        systemImage: showAllSources ? "chevron.up" : "chevron.down"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .foregroundStyle(primaryInk)
            }
        }
    }

    private var feedbackStrip: some View {
        let placeID = liveResolved.place.savvyPlaceId
        let anySubmitted = recentlyRecordedFeedback
            || feedbackChips.contains { consensusStore.hasSubmittedFeedback(savvyPlaceId: placeID, signal: $0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(copy("Report reality", "回報實況", "反馈实况", "現地の状況を報告", "현장 상황 제보"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(secondaryInk)
                if anySubmitted {
                    Spacer(minLength: 4)
                    Label(
                        copy("Recorded, thank you", "已記錄，感謝回饋", "已记录，感谢反馈", "記録しました。ありがとうございます", "기록되었습니다. 감사합니다"),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ConsensusSemanticPalette.emeraldInk)
                    .accessibilityIdentifier("savvy.consensus.feedbackConfirmation")
                } else if feedbackFailed {
                    Spacer(minLength: 4)
                    Text(copy(
                        "Couldn't send — tap to retry",
                        "傳送失敗，請再點一次重試",
                        "发送失败，请再点一次重试",
                        "送信できませんでした — タップして再試行",
                        "전송하지 못했어요 — 탭해서 다시 시도"
                    ))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.saveError)
                    .accessibilityIdentifier("savvy.consensus.feedbackError")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(feedbackChips) { signal in
                        let submitted = consensusStore.hasSubmittedFeedback(savvyPlaceId: placeID, signal: signal)
                        Button {
                            guard !submitted else { return }
                            SaveHaptics.tap()
                            feedbackFailed = false
                            Task {
                                let ok = await consensusStore.submitFeedback(
                                    savvyPlaceId: placeID,
                                    signal: signal,
                                    surface: effectiveSurface,
                                    socialLinkId: verifiedSources.first?.linkId
                                )
                                if ok {
                                    SaveHaptics.stamp()
                                    recentlyRecordedFeedback = true
                                    feedbackFailed = false
                                } else {
                                    SaveHaptics.warning()
                                    feedbackFailed = true
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(signal.chipTitle(language: activeLanguage))
                                    .font(.caption2.weight(.semibold))
                                if submitted {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.weight(.bold))
                                }
                            }
                            .foregroundStyle(
                                submitted
                                    ? ConsensusSemanticPalette.emeraldInk
                                    : primaryInk
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    submitted
                                        ? ConsensusSemanticPalette.emeraldFill
                                        : Color.primary.opacity(0.055)
                                )
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    submitted
                                        ? ConsensusSemanticPalette.emeraldStroke
                                        : Color.primary.opacity(0.11),
                                    lineWidth: 0.8
                                )
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .disabled(submitted)
                        .accessibilityIdentifier("savvy.consensus.feedback.\(signal.rawValue)")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvy.consensus.feedbackStrip")
    }

    private var transparencyFooter: some View {
        Text(copy(
            "Filtered to remove sponsored posts & ads. Facts are attributed to public posts — tap any source to read the original.",
            "已自動排除業配與廣告貼文；僅整理公開來源之客觀重點與提醒，點擊來源可前往原文。",
            "已自动排除推广与广告帖子；仅整理公开来源的客观要点与提醒，点击来源可前往原文。",
            "PR投稿や広告を除外し、公開投稿から客観的な要点と注意点のみを整理しています。出典をタップすると元投稿を読めます。",
            "협찬과 광고 게시물을 제외하고 공개 후기의 핵심과 주의점만 정리했습니다. 출처를 탭하면 원문을 볼 수 있어요."
        ))
        .font(.caption2)
        .foregroundStyle(secondaryInk)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func copy(
        _ en: String,
        _ zhHant: String,
        _ zhHans: String,
        _ ja: String,
        _ ko: String
    ) -> String {
        language.localized(
            english: en,
            traditionalChinese: zhHant,
            simplifiedChinese: zhHans,
            japanese: ja,
            korean: ko
        )
    }
}

// MARK: - Wrapping Chip Layout (Point & Order)

private struct ConsensusChipFlowLayout: Layout {
    var spacing: CGFloat = 7
    var rowSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > 0 && currentX + spacing + size.width > maxWidth {
                currentY += rowHeight + rowSpacing
                currentX = 0
                rowHeight = 0
            }
            if currentX > 0 {
                currentX += spacing
            }
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, currentX)
        }

        return CGSize(
            width: maxWidth.isFinite ? maxWidth : totalWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > bounds.minX && (currentX - bounds.minX) + spacing + size.width > maxWidth {
                currentY += rowHeight + rowSpacing
                currentX = bounds.minX
                rowHeight = 0
            }
            if currentX > bounds.minX {
                currentX += spacing
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: min(size.width, maxWidth), height: size.height)
            )
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Inbound China Survival Strip ("進大陸安心條")

@MainActor
struct InboundChinaSurvivalStrip: View {
    let place: CanonicalPlaceRecord
    let kit: InboundChinaKit
    let language: AppLanguage
    let style: ConsensusCardStyle
    let onOpenTaxiCard: () -> Void

    init(
        place: CanonicalPlaceRecord,
        kit: InboundChinaKit,
        language: AppLanguage,
        style: ConsensusCardStyle,
        onOpenTaxiCard: @escaping () -> Void
    ) {
        self.place = place
        self.kit = kit
        self.language = language
        self.style = style
        self.onOpenTaxiCard = onOpenTaxiCard
    }

    init(
        place: CanonicalPlaceRecord,
        kit: InboundChinaKit,
        isChinese: Bool,
        style: ConsensusCardStyle,
        onOpenTaxiCard: @escaping () -> Void
    ) {
        self.init(
            place: place,
            kit: kit,
            language: isChinese ? .traditionalChinese : .english,
            style: style,
            onOpenTaxiCard: onOpenTaxiCard
        )
    }

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "airplane.arrival")
                    .font(.caption.weight(.bold))
                Text(language.localized(
                    english: "Mainland China essentials",
                    traditionalChinese: "進大陸安心條",
                    simplifiedChinese: "实用出行提示",
                    japanese: "中国本土お役立ち情報",
                    korean: "중국 본토 필수 정보"
                ))
                .font(.caption.weight(.bold))
                Spacer()
                Text(place.formattedCityName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(ConsensusSemanticPalette.blueInk)

            VStack(alignment: .leading, spacing: 6) {
                if kit.hasVerifiedMetroExit {
                    Label(
                        language.localized(
                            english: "Metro: ",
                            traditionalChinese: "地鐵出口：",
                            simplifiedChinese: "地铁出口：",
                            japanese: "最寄り地下鉄：",
                            korean: "지하철 출구: "
                        ) + kit.nearestMetroExit,
                        systemImage: "tram.fill"
                    )
                    .font(.caption)
                }

                if !kit.verifiedPayments.isEmpty {
                    let labels = kit.verifiedPayments.map { kit.displayPaymentLabel($0, language: language) }
                    Label(
                        language.localized(
                            english: "Pay: ",
                            traditionalChinese: "支付：",
                            simplifiedChinese: "支付：",
                            japanese: "支払い：",
                            korean: "결제: "
                        ) + labels.joined(separator: " · "),
                        systemImage: "creditcard.fill"
                    )
                    .font(.caption)
                } else {
                    Label(
                        language.localized(
                            english: "Pay: foreign card support unverified",
                            traditionalChinese: "支付：外卡支援度待現場確認",
                            simplifiedChinese: "支付：外卡支持情况待现场确认",
                            japanese: "支払い：海外カード対応は現地要確認",
                            korean: "결제: 해외 카드 지원 여부 미확인"
                        ),
                        systemImage: "creditcard"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let ordering = kit.displayOrderingMode(language: language) {
                    Label(
                        language.localized(
                            english: "Order: ",
                            traditionalChinese: "點餐：",
                            simplifiedChinese: "点餐：",
                            japanese: "注文：",
                            korean: "주문: "
                        ) + ordering,
                        systemImage: "qrcode"
                    )
                    .font(.caption)
                }

                if let friction = kit.displayBookingFriction(language: language) {
                    Label(
                        language.localized(
                            english: "Booking: ",
                            traditionalChinese: "排隊／預約：",
                            simplifiedChinese: "排队／预约：",
                            japanese: "行列・予約：",
                            korean: "대기/예약: "
                        ) + friction,
                        systemImage: "clock.badge.checkmark"
                    )
                    .font(.caption)
                }
            }
            .foregroundStyle(.primary)

            HStack(spacing: 8) {
                Button {
                    SaveHaptics.tap()
                    onOpenTaxiCard()
                } label: {
                    Label(
                        language.localized(
                            english: "Chinese Taxi Card",
                            traditionalChinese: "中文打車卡",
                            simplifiedChinese: "中文打车卡",
                            japanese: "中国語タクシーカード",
                            korean: "중국어 택시 카드"
                        ),
                        systemImage: "car.fill"
                    )
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white)
                    .background(ConsensusSemanticPalette.blueButtonFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("savvy.china.taxiCardButton")

                if let amapURL = kit.validAmapURL {
                    Button {
                        SaveHaptics.tap()
                        openURL(amapURL)
                    } label: {
                        Label(
                            language.localized(
                                english: "Amap",
                                traditionalChinese: "高德",
                                simplifiedChinese: "高德",
                                japanese: "高徳地図",
                                korean: "고덕지도"
                            ),
                            systemImage: "map.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .foregroundStyle(ConsensusSemanticPalette.blueInk)
                        .background(ConsensusSemanticPalette.blueSoftButtonFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("savvy.china.amapButton")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsensusSemanticPalette.blueTintFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ConsensusSemanticPalette.blueStroke, lineWidth: 1)
        )
        .accessibilityIdentifier("savvy.china.survivalStrip")
    }
}

// MARK: - Full-Screen Driver-Readable 中文打車卡 (Taxi Card)

@MainActor
struct ChinaTaxiCardSheet: View {
    let place: CanonicalPlaceRecord
    let kit: InboundChinaKit
    let language: AppLanguage
    let onClose: () -> Void

    init(
        place: CanonicalPlaceRecord,
        kit: InboundChinaKit,
        language: AppLanguage,
        onClose: @escaping () -> Void
    ) {
        self.place = place
        self.kit = kit
        self.language = language
        self.onClose = onClose
    }

    init(
        place: CanonicalPlaceRecord,
        kit: InboundChinaKit,
        isChinese: Bool,
        onClose: @escaping () -> Void
    ) {
        self.init(
            place: place,
            kit: kit,
            language: isChinese ? .traditionalChinese : .english,
            onClose: onClose
        )
    }

    @State private var copiedAddress = false

    private var driverAddressText: String {
        if kit.hasVerifiedTaxiCard {
            return kit.zhTaxiCard
        }
        if let addr = place.address?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
            return addr
        }
        return place.simplifiedChineseName
    }

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Label(
                        language.localized(
                            english: "Taxi Card · Show to Driver",
                            traditionalChinese: "中文打車卡 · 出示給司機看",
                            simplifiedChinese: "中文打车卡 · 出示给司机看",
                            japanese: "タクシーカード · 運転手に見せる",
                            korean: "택시 카드 · 기사님께 보여주세요"
                        ),
                        systemImage: "car.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(hex: "111111"))
                    Spacer()
                    Button {
                        SaveHaptics.tap()
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color(hex: "111111"))
                            .frame(width: 44, height: 44)
                            .background(Color(hex: "F2F2F5"), in: Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(language.localized(
                        english: "Close",
                        traditionalChinese: "關閉",
                        simplifiedChinese: "关闭",
                        japanese: "閉じる",
                        korean: "닫기"
                    ))
                    .accessibilityIdentifier("savvy.china.taxiCardClose")
                }

                Spacer(minLength: 8)

                VStack(alignment: .leading, spacing: 14) {
                    Text("师傅，您好！请带我去这个地址：")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color(hex: "6E6E73"))

                    Text(place.simplifiedChineseName)
                        .font(.system(size: 38, weight: .heavy))
                        .foregroundStyle(Color(hex: "111111"))
                        .minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(driverAddressText)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color(hex: "111111"))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    if kit.hasVerifiedMetroExit {
                        HStack(spacing: 8) {
                            Image(systemName: "tram.fill")
                            Text("附近地铁：\(kit.nearestMetroExit)")
                        }
                        .font(.headline)
                        .foregroundStyle(Color(hex: "111111"))
                        .padding(.top, 6)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color(hex: "E5E5EA"), lineWidth: 1)
                )

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    Button {
                        SaveHaptics.select()
                        UIPasteboard.general.string = "\(place.simplifiedChineseName) \(driverAddressText)"
                        copiedAddress = true
                    } label: {
                        Label(
                            copiedAddress
                                ? language.localized(
                                    english: "Address copied",
                                    traditionalChinese: "已複製中文地址",
                                    simplifiedChinese: "已复制中文地址",
                                    japanese: "住所をコピーしました",
                                    korean: "중국어 주소 복사됨"
                                )
                                : language.localized(
                                    english: "Copy Chinese address",
                                    traditionalChinese: "複製中文地址",
                                    simplifiedChinese: "复制中文地址",
                                    japanese: "中国語の住所をコピー",
                                    korean: "중국어 주소 복사"
                                ),
                            systemImage: copiedAddress ? "checkmark" : "doc.on.doc"
                        )
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(Color(hex: "111111"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .savvyPressFeedback(prominent: true)

                    Button {
                        SaveHaptics.tap()
                        onClose()
                    } label: {
                        Text(language.localized(
                            english: "Done",
                            traditionalChinese: "關閉",
                            simplifiedChinese: "关闭",
                            japanese: "閉じる",
                            korean: "닫기"
                        ))
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 52)
                        .foregroundStyle(Color(hex: "111111"))
                        .background(Color(hex: "F2F2F5"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .savvyPressFeedback()
                }
            }
            .padding(24)
        }
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savvy.china.taxiCardSheet")
    }
}
