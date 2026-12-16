import SwiftUI
import UIKit

/// Deterministic rotating copy model retained for `OnboardingSampleClueTests` compatibility.
nonisolated enum OnboardingCutoutWordSwap {
    struct Pair: Equatable, Sendable {
        let struck: String
        let replacement: String
        let highlightHex: String
    }

    static func pairs(language: AppLanguage) -> [Pair] {
        switch language {
        case .traditionalChinese:
            return [
                Pair(struck: "截圖", replacement: "好店", highlightHex: "F4F4F5"),
                Pair(struck: "連結", replacement: "地圖", highlightHex: "F4F4F5"),
                Pair(struck: "貼文", replacement: "旅程", highlightHex: "F4F4F5"),
            ]
        case .simplifiedChinese:
            return [
                Pair(struck: "截图", replacement: "好店", highlightHex: "F4F4F5"),
                Pair(struck: "链接", replacement: "地图", highlightHex: "F4F4F5"),
                Pair(struck: "帖子", replacement: "旅程", highlightHex: "F4F4F5"),
            ]
        case .japanese:
            return [
                Pair(struck: "スクショ", replacement: "名店", highlightHex: "F4F4F5"),
                Pair(struck: "リンク", replacement: "地図", highlightHex: "F4F4F5"),
                Pair(struck: "投稿", replacement: "旅", highlightHex: "F4F4F5"),
            ]
        case .korean:
            return [
                Pair(struck: "스크린샷", replacement: "맛집", highlightHex: "F4F4F5"),
                Pair(struck: "링크", replacement: "지도", highlightHex: "F4F4F5"),
                Pair(struck: "게시물", replacement: "여행", highlightHex: "F4F4F5"),
            ]
        case .english:
            return [
                Pair(struck: "screenshot", replacement: "spot", highlightHex: "F4F4F5"),
                Pair(struck: "link", replacement: "café", highlightHex: "F4F4F5"),
                Pair(struck: "post", replacement: "trip", highlightHex: "F4F4F5"),
            ]
        }
    }

    static func nextIndex(after current: Int, count: Int, reduceMotion: Bool) -> Int {
        guard count > 0 else { return 0 }
        if reduceMotion { return 0 }
        return (current + 1) % count
    }
}

/// Personalization Step 1: where the user discovers places most often.
enum OnboardingSocialSource: String, CaseIterable, Identifiable, Equatable, Sendable {
    case instagram
    case threads
    case xiaohongshu
    case maps

    var id: String { rawValue }

    func chipLabel(language: AppLanguage) -> String {
        switch self {
        case .instagram: return "Instagram"
        case .threads: return "Threads"
        case .xiaohongshu: return language.localized(
            english: "小紅書",
            traditionalChinese: "小紅書",
            simplifiedChinese: "小红书",
            japanese: "小紅書",
            korean: "샤오홍슈"
        )
        case .maps: return language.localized(
            english: "Maps",
            traditionalChinese: "地圖",
            simplifiedChinese: "地图",
            japanese: "地図",
            korean: "지도"
        )
        }
    }

    func shareCueShortLabel(language: AppLanguage) -> String {
        switch self {
        case .instagram: return "IG"
        case .threads: return "Threads"
        case .xiaohongshu: return language.localized(
            english: "小紅書",
            traditionalChinese: "小紅書",
            simplifiedChinese: "小红书",
            japanese: "小紅書",
            korean: "샤오홍슈"
        )
        case .maps: return language.localized(
            english: "Maps",
            traditionalChinese: "地圖",
            simplifiedChinese: "地图",
            japanese: "地図",
            korean: "지도"
        )
        }
    }

    func step1Subtitle(language: AppLanguage) -> String {
        switch self {
        case .instagram:
            return language.localized(
                english: "Share any IG Reel or post to Savvy — keep the link right beside the spot.",
                traditionalChinese: "看到心動的 IG 貼文或 Reels，一按分享存進 Savvy，原連結一起留著。",
                simplifiedChinese: "看到心动的 IG 帖子或 Reels，一键分享存进 Savvy，原链接一起留着。",
                japanese: "気になる IG の投稿やリールを Savvy に共有するだけで、元のリンクも場所と一緒に残せます。",
                korean: "마음에 드는 IG 릴스나 게시물을 Savvy로 공유하면 원본 링크도 장소 옆에 함께 남겨져요."
            )
        case .threads:
            return language.localized(
                english: "Share any Threads pick to Savvy — no more great spots buried in screenshots.",
                traditionalChinese: "刷到 Threads 網友口袋名單，一按分享存進 Savvy，不再埋沒在相簿裡。",
                simplifiedChinese: "刷到 Threads 网友推荐的宝藏店铺，一键分享存进 Savvy，不再埋没在相册里。",
                japanese: "Threads で見つけたおすすめを Savvy に共有。もうスクショの山に埋もれません。",
                korean: "Threads에서 발견한 맛집을 Savvy로 공유하세요. 더 이상 스크린샷 속에 묻히지 않아요."
            )
        case .xiaohongshu:
            return language.localized(
                english: "Share any 小紅書 guide to Savvy — turn saved posts into real spots on your map.",
                traditionalChinese: "看到小紅書探店筆記，一按分享存進 Savvy，把珍藏變成地圖上的真店。",
                simplifiedChinese: "看到小红书探店笔记，一键分享存进 Savvy，把收藏变成地图上的真实好店。",
                japanese: "小紅書の投稿を Savvy に共有するだけで、保存した記事が地図上の実店舗になります。",
                korean: "샤오홍슈 가이드를 Savvy로 공유하면 저장한 게시물이 지도의 실제 장소로 바뀝니다."
            )
        case .maps:
            return language.localized(
                english: "Bring scattered Maps pins into Savvy — paired with real stories and zero-ad notes.",
                traditionalChinese: "把散落在地圖裡的星號收進 Savvy，配上真實口碑與無業配筆記。",
                simplifiedChinese: "把散落在地图里的标星收进 Savvy，配上真实口碑与无广笔记。",
                japanese: "散らばったマップのピンを Savvy にまとめて、リアルな口コミとPRなしメモと一緒に管理。",
                korean: "흩어져 있던 지도의 핀을 Savvy에 모으고 진짜 후기와 광고 없는 메모를 함께 담아 보세요."
            )
        }
    }

    func step3Eyebrow(language: AppLanguage) -> String {
        switch self {
        case .instagram:
            return language.localized(
                english: "YOUR INSTAGRAM STARTER WALL",
                traditionalChinese: "你的 IG 專屬初始相片牆",
                simplifiedChinese: "你的 IG 专属初始照片墙",
                japanese: "あなたの INSTAGRAM スターターウォール",
                korean: "나만의 INSTAGRAM 스타터 월"
            )
        case .threads:
            return language.localized(
                english: "YOUR THREADS STARTER WALL",
                traditionalChinese: "你的 THREADS 專屬初始相片牆",
                simplifiedChinese: "你的 THREADS 专属初始照片墙",
                japanese: "あなたの THREADS スターターウォール",
                korean: "나만의 THREADS 스타터 월"
            )
        case .xiaohongshu:
            return language.localized(
                english: "YOUR 小紅書 STARTER WALL",
                traditionalChinese: "你的小紅書專屬初始相片牆",
                simplifiedChinese: "你的小红书专属初始照片墙",
                japanese: "あなたの小紅書スターターウォール",
                korean: "나만의 샤오홍슈 스타터 월"
            )
        case .maps:
            return language.localized(
                english: "YOUR MAPS STARTER WALL",
                traditionalChinese: "你的地圖專屬初始相片牆",
                simplifiedChinese: "你的地图专属初始照片墙",
                japanese: "あなたのマップ・スターターウォール",
                korean: "나만의 지도 스타터 월"
            )
        }
    }

    func sourceNoun(language: AppLanguage) -> String {
        switch self {
        case .instagram: return "IG"
        case .threads: return "Threads"
        case .xiaohongshu: return language.localized(
            english: "小紅書",
            traditionalChinese: "小紅書",
            simplifiedChinese: "小红书",
            japanese: "小紅書",
            korean: "샤오홍슈"
        )
        case .maps: return language.localized(
            english: "Maps",
            traditionalChinese: "地圖",
            simplifiedChinese: "地图",
            japanese: "地図",
            korean: "지도"
        )
        }
    }
}

/// Personalization Step 2: emotional pain-point resonance for saved-spot backlog.
enum OnboardingBacklogTier: String, CaseIterable, Identifiable, Equatable, Sendable {
    case small
    case medium
    case large

    static let defaultsKey = "savvy.onboarding.backlogTier"

    var id: String { rawValue }

    /// Shared `UserDefaults.standard` value contract consumed by `.onboardingOffer` paywall copy.
    var storageRawValue: String {
        switch self {
        case .small: return "under20"
        case .medium: return "twentyToHundred"
        case .large: return "hundredPlus"
        }
    }

    init?(storageRawValue: String) {
        switch storageRawValue {
        case "under20", "small":
            self = .small
        case "twentyToHundred", "medium":
            self = .medium
        case "hundredPlus", "large":
            self = .large
        default:
            return nil
        }
    }

    func persist(to userDefaults: UserDefaults = .standard) {
        userDefaults.set(storageRawValue, forKey: Self.defaultsKey)
    }

    static func load(from userDefaults: UserDefaults = .standard) -> OnboardingBacklogTier? {
        guard let raw = userDefaults.string(forKey: defaultsKey) else { return nil }
        return OnboardingBacklogTier(storageRawValue: raw)
    }

    static func clear(from userDefaults: UserDefaults = .standard) {
        userDefaults.removeObject(forKey: defaultsKey)
    }

    var pillLabel: String {
        switch self {
        case .small: return "< 20"
        case .medium: return "20–100"
        case .large: return "100+"
        }
    }

    func step2FreeLimitFraming(language: AppLanguage) -> String {
        let freeLimit = SAVEProAccessPolicy.freeSavedPlaceLimit
        switch self {
        case .small:
            return language.localized(
                english: "Free includes your first \(freeLimit) saved places — zero ads, zero sponsored rankings.",
                traditionalChinese: "免費版即可收藏 \(freeLimit) 間好店，零業配、零贊助排序。",
                simplifiedChinese: "免费版即可收藏 \(freeLimit) 家好店，零广告、零赞助排序。",
                japanese: "無料プランで最初の \(freeLimit) 件を保存可能。広告もPR順位も一切なし。",
                korean: "무료로 처음 \(freeLimit)곳을 저장할 수 있어요. 광고도 협찬 순위도 없습니다."
            )
        case .medium:
            return language.localized(
                english: "Free starts with \(freeLimit) spots on your map — zero ads, and your extra finds stay parked safely in Review.",
                traditionalChinese: "免費版先送 \(freeLimit) 間地圖收藏，零業配；多出來的珍藏也會先安全留在待確認清單。",
                simplifiedChinese: "免费版先含 \(freeLimit) 家地图收藏，零广告；超出的收藏也会安全留在待确认清单。",
                japanese: "無料版は \(freeLimit) 件まで地図に保存。広告ゼロ、上限以降も確認待ちに安全保管。",
                korean: "무료로 \(freeLimit)곳을 지도에 저장할 수 있고, 초과된 장소도 검토함에 안전하게 보관돼요."
            )
        case .large:
            return language.localized(
                english: "Start with \(freeLimit) free map spots — zero ads, zero spam. Upgrade anytime when you're ready to import the rest.",
                traditionalChinese: "先免費收進 \(freeLimit) 間真店、零業配；準備好把 100+ 珍藏一次搬進來時再升級。",
                simplifiedChinese: "先免费收进 \(freeLimit) 家真店、零广告；准备好把 100+ 收藏一次搬进来时再升级。",
                japanese: "まずは広告ゼロで \(freeLimit) 件から無料スタート。100件以上の移行準備ができたらアップグレード。",
                korean: "광고 없이 \(freeLimit)곳부터 무료로 시작하고, 100곳 이상을 옮길 준비가 되면 언제든 업그레이드하세요."
            )
        }
    }

    func step2Headline(language: AppLanguage) -> String {
        switch self {
        case .small:
            return language.localized(
                english: "Keep your next 20 spots off messy screenshots.",
                traditionalChinese: "別讓這 20 間口袋名單埋在相簿裡。",
                simplifiedChinese: "别让这 20 家宝藏店铺埋在相册里。",
                japanese: "次の 20 件は、もうスクショに埋もれさせない。",
                korean: "앞으로의 20곳은 지저분한 스크린샷 속에 묻어 두지 마세요."
            )
        case .medium:
            return language.localized(
                english: "Rescue 60+ spots before they get forgotten.",
                traditionalChinese: "把這 60+ 間差點被遺忘的好店救回地圖。",
                simplifiedChinese: "把这 60+ 家差点被遗忘的好店救回地图。",
                japanese: "忘れかけた 60 件以上の名店を、地図へ救い出そう。",
                korean: "잊히기 전에 60곳 이상의 맛집을 지도로 구출해 보세요."
            )
        case .large:
            return language.localized(
                english: "Turn 100+ buried saves into a weekend map.",
                traditionalChinese: "讓 100+ 則埋沒的珍藏，變成這週末的地圖。",
                simplifiedChinese: "让 100+ 条埋没的收藏，变成这周末的地图。",
                japanese: "埋もれた 100 件以上の保存を、週末の地図に変えよう。",
                korean: "묻혀 있던 100곳 이상의 저장 목록을 주말 지도로 바꿔 보세요."
            )
        }
    }

    func step3Subtitle(source: OnboardingSocialSource, language: AppLanguage) -> String {
        let noun = source.sourceNoun(language: language)
        switch self {
        case .small:
            return language.localized(
                english: "Rescued from screenshots — ready to keep your next 20 \(noun) saves organized.",
                traditionalChinese: "已收錄無業配真店，隨時接住你接下來的 20 間 \(noun) 口袋名單。",
                simplifiedChinese: "已收录无广真店，随时接住你接下来的 20 家 \(noun) 宝藏名单。",
                japanese: "スクショから救出済み。これからの \(noun) の 20 件もすっきり整理できます。",
                korean: "스크린샷에서 정리 완료 — 앞으로의 \(noun) 20곳도 깔끔하게 모아 드릴게요."
            )
        case .medium:
            return language.localized(
                english: "Rescued from screenshots — ready to bring in your 60+ \(noun) saves.",
                traditionalChinese: "已收錄無業配真店，隨時把你 60+ 則 \(noun) 珍藏一鍵匯入。",
                simplifiedChinese: "已收录无广真店，随时把你 60+ 条 \(noun) 收藏一键导入。",
                japanese: "スクショから救出済み。あなたの \(noun) 保存 60 件以上もすぐ取り込めます。",
                korean: "스크린샷에서 정리 완료 — 쌓아 둔 \(noun) 60곳 이상도 바로 불러올 준비가 됐어요."
            )
        case .large:
            return language.localized(
                english: "Rescued from screenshots — ready to turn your 100+ \(noun) saves into a weekend map.",
                traditionalChinese: "已收錄無業配真店，準備把你 100+ 則 \(noun) 珍藏變成這週末的地圖。",
                simplifiedChinese: "已收录无广真店，准备把你 100+ 条 \(noun) 收藏变成这周末的地图。",
                japanese: "スクショから救出済み。100 件以上の \(noun) 保存を週末の地図に変える準備ができました。",
                korean: "스크린샷에서 정리 완료 — 100곳 이상의 \(noun) 저장 목록을 주말 지도로 바꿀 준비가 됐어요."
            )
        }
    }
}

/// Interactive Taipei starter places shown on Onboarding Step 3 so users
/// experience a tactile first-save moment before sign-in.
struct OnboardingStarterSpot: Identifiable, Equatable, Sendable {
    let id: String
    let englishName: String
    let chineseName: String
    let simplifiedChineseName: String
    let japaneseName: String
    let koreanName: String
    let bundledFileName: String?
    let assetName: String?

    func displayName(language: AppLanguage) -> String {
        language.localized(
            english: englishName,
            traditionalChinese: chineseName,
            simplifiedChinese: simplifiedChineseName,
            japanese: japaneseName,
            korean: koreanName
        )
    }

    static let taipeiStarters: [OnboardingStarterSpot] = [
        OnboardingStarterSpot(
            id: "starter.raohe-pepper-bun",
            englishName: "Raohe Market",
            chineseName: "饒河夜市",
            simplifiedChineseName: "饶河夜市",
            japaneseName: "饒河夜市",
            koreanName: "라오허 야시장",
            bundledFileName: "raohe-pepper-bun.jpg",
            assetName: nil
        ),
        OnboardingStarterSpot(
            id: "starter.hidden-moon-cafe",
            englishName: "Yongkang Beef Noodle",
            chineseName: "永康牛肉麵",
            simplifiedChineseName: "永康牛肉面",
            japaneseName: "永康牛肉麺",
            koreanName: "융캉 우육면",
            bundledFileName: "yong-kang.jpg",
            assetName: nil
        ),
        OnboardingStarterSpot(
            id: "starter.fubon-art-museum",
            englishName: "Din Tai Fung Xinyi",
            chineseName: "鼎泰豐 信義店",
            simplifiedChineseName: "鼎泰丰 信义店",
            japaneseName: "鼎泰豊 信義店",
            koreanName: "딘타이펑 신이점",
            bundledFileName: "din-tai-fung-xinyi.jpg",
            assetName: nil
        ),
    ]

    static let defaultSelectedIDs: [String] = ["starter.hidden-moon-cafe"]

    static func toggle(_ spotID: String, in selectedIDs: [String]) -> [String] {
        if let index = selectedIDs.firstIndex(of: spotID) {
            var updated = selectedIDs
            updated.remove(at: index)
            return updated
        }
        return selectedIDs + [spotID]
    }

    static func counterLabel(savedCount: Int, totalCount: Int, language: AppLanguage) -> String {
        guard savedCount > 0 else {
            return language.localized(
                english: "Tap spots to save",
                traditionalChinese: "點擊照片直接收藏",
                simplifiedChinese: "点击照片直接收藏",
                japanese: "タップして保存",
                korean: "장소를 탭해 저장"
            )
        }
        if savedCount >= totalCount {
            return language.localized(
                english: "\(savedCount) saved",
                traditionalChinese: "已收藏 \(savedCount) 間",
                simplifiedChinese: "已收藏 \(savedCount) 家",
                japanese: "\(savedCount) 件保存済み",
                korean: "\(savedCount)곳 저장됨"
            )
        }
        return language.localized(
            english: "\(savedCount)/\(totalCount) saved",
            traditionalChinese: "已收藏 \(savedCount)/\(totalCount)",
            simplifiedChinese: "已收藏 \(savedCount)/\(totalCount)",
            japanese: "\(savedCount)/\(totalCount) 件保存済み",
            korean: "\(savedCount)/\(totalCount) 저장됨"
        )
    }
}

/// Build 253 Monochrome Ink 3-step onboarding featuring the Living Savvy
/// Companion Avatar (`SavvyMiniCompanionEyes`), an interactive 3D tilted
/// collection wall of real Taipei & Shanghai food spots, and 5-language
/// personalization (`OnboardingSocialSource`, `OnboardingBacklogTier`,
/// `OnboardingStarterSpot`).
struct OnboardingView: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var step: OnboardingStep
    @State private var selectedSource: OnboardingSocialSource = .instagram
    @State private var selectedBacklog: OnboardingBacklogTier = .medium
    @State private var hasConfirmedBacklogSelection: Bool
    @State private var wallState: OnboardingCollectionWallState
    @State private var wordSwapIndex = 0
    @State private var isDraggingWall = false
    @State private var recentlyStamped = false
    @State private var companionPulse = 0
    @AppStorage("savvy.hasSeenOnboardingPaywall") private var hasSeenOnboardingPaywall = false
    @State private var showsLanguage = false
    @State private var showsInput = false
    @State private var showsRejection = false
    @State private var showsPostOnboardingPaywall = false
    @State private var shouldPresentPaywallAfterInputDismiss = false
    @State private var pendingCompletionClue: String?
    @State private var clueText = ""

    private let isReplay: Bool
    private let showsProPreviewOption: Bool
    private let onRequestPaywall: (() -> Void)?
    private let onComplete: (String?) -> Void

    private var language: AppLanguage { languageSettings.language }
    private var selectedStarterIDs: [String] { wallState.selectedStarterIDs }

    init(
        isReplay: Bool = false,
        showsProPreviewOption: Bool = false,
        onRequestPaywall: (() -> Void)? = nil,
        onComplete: @escaping (String?) -> Void
    ) {
        self.isReplay = isReplay
        self.showsProPreviewOption = showsProPreviewOption
        self.onRequestPaywall = onRequestPaywall
        self.onComplete = onComplete
#if DEBUG
        let initialStep = Self.resolvedInitialStep(arguments: ProcessInfo.processInfo.arguments)
#else
        let initialStep: OnboardingStep = .clue
#endif
        let reduceMotionEnabled = UIAccessibility.isReduceMotionEnabled
        _step = State(initialValue: initialStep)
        _hasConfirmedBacklogSelection = State(initialValue: initialStep == .mapStamp)
        _wallState = State(
            initialValue: OnboardingCollectionWallState(
                step: initialStep,
                reduceMotion: reduceMotionEnabled
            )
        )
    }

    /// Legacy compatibility helper retained for unit-test coverage; `OnboardingView` no longer
    /// mounts a blocking 3.25s `SavvyOneLineOpeningView` overlay so Step 1 real photography is
    /// interactive immediately (<0.5s).
    static func shouldShowOneLineIntro(
        isReplay: Bool,
        initialStep: OnboardingStep,
        reduceMotion: Bool,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        _ = isReplay
        guard !reduceMotion, initialStep == .clue else { return false }
        if arguments.contains("--uitest-skip-opening") { return false }
        if arguments.contains(where: { $0.hasPrefix("--uitest-") })
            && !arguments.contains("--uitest-show-onboarding-intro") {
            return false
        }
        return true
    }

    private var companionSnapshot: OnboardingCompanionSnapshot {
        OnboardingCompanionPresenter.resolve(
            step: step,
            isDraggingWall: isDraggingWall,
            recentlyStamped: recentlyStamped,
            selectedSource: selectedSource,
            selectedBacklog: selectedBacklog,
            stampedCount: wallState.stampedCount(),
            language: language,
            reduceMotion: reduceMotion
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 710

            VStack(spacing: 0) {
                topBar

                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                        companionPresenceBar

                        VStack(spacing: 0) {
                            OnboardingInkCollectionWall(
                                step: step,
                                wallState: $wallState,
                                compact: compact,
                                onDragStateChanged: { dragging in
                                    isDraggingWall = dragging
                                    if dragging {
                                        recentlyStamped = false
                                        companionPulse += 1
                                    }
                                },
                                onTileToggled: { spot, isNowStamped in
                                    recentlyStamped = isNowStamped
                                    companionPulse += 1
                                    if spot.linkedStarterID != nil, !isReplay {
                                        SavvyOnboardingStarterStore.save(spotIDs: wallState.selectedStarterIDs)
                                    }
                                }
                            )
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("onboarding.postcard.\(step)")

                        editorialCopyBlock(compact: compact)

                        stepPersonalizationControls
                    }
                    .padding(.horizontal, SaveLayout.screenMargin)
                    .padding(.top, compact ? 2 : 4)
                    .padding(.bottom, SaveSpace.sm)
                    .frame(maxWidth: min(480, proxy.size.width), alignment: .leading)
                    .frame(width: proxy.size.width)
                }
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actions
                    .padding(.horizontal, SaveLayout.screenMargin)
                    .padding(.top, SaveSpace.sm)
                    .background(
                        OnboardingV9Palette.canvas
                            .ignoresSafeArea(edges: .bottom)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(OnboardingV9Palette.hairline)
                                    .frame(height: 1)
                            }
                    )
            }
            .background(OnboardingV9Palette.canvas.ignoresSafeArea())
            .foregroundStyle(OnboardingV9Palette.ink)
        }
        .task(id: "\(language.rawValue)-\(reduceMotion)") {
            wordSwapIndex = 0
            guard !reduceMotion else { return }
            let pairs = OnboardingCutoutWordSwap.pairs(language: language)
            guard pairs.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.4))
                guard !Task.isCancelled else { break }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                    wordSwapIndex = OnboardingCutoutWordSwap.nextIndex(
                        after: wordSwapIndex,
                        count: pairs.count,
                        reduceMotion: reduceMotion
                    )
                }
            }
        }
        .sheet(isPresented: $showsLanguage) { languageSheet }
        .sheet(isPresented: $showsInput, onDismiss: presentDeferredPostOnboardingPaywallIfNeeded) { inputSheet }
        .sheet(isPresented: $showsRejection) { rejectionSheet }
        .fullScreenCover(isPresented: $showsPostOnboardingPaywall) {
            SavvyPaywallView(
                trigger: .onboardingOffer,
                onDismiss: completeAfterPostOnboardingPaywall,
                onPurchaseSuccess: completeAfterPostOnboardingPaywall
            )
            .environment(\.appLanguageSettings, languageSettings)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: SaveSpace.xs) {
            if let previous = step.previous {
                Button {
                    SaveHaptics.select()
                    recentlyStamped = false
                    move(to: previous)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(OnboardingV9Palette.ink)
                        .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                        .modifier(OnboardingGlassModifier(shape: Circle()))
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(text("Back", "返回", "返回", "戻る", "뒤로"))
                .accessibilityIdentifier("onboarding.back")
            } else if dynamicType.isAccessibilitySize {
                Text("Savvy")
                    .font(.system(.title3, design: .rounded, weight: .black))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                SaveFirstRunBrandLockup(compact: true, onDarkPhoto: false)
            }

            Spacer(minLength: SaveSpace.xs)

            if !dynamicType.isAccessibilitySize {
                stepPillIndicator
            }

            Button {
                SaveHaptics.tap()
                showsLanguage = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                    if !dynamicType.isAccessibilitySize {
                        Text(languageBadgeText)
                            .font(.system(.caption, design: .rounded, weight: .bold))
                    }
                }
                .foregroundStyle(OnboardingV9Palette.ink)
                .padding(.horizontal, 13)
                .frame(minWidth: SaveLayout.minTap, minHeight: SaveLayout.minTap)
                .modifier(OnboardingGlassModifier(shape: Capsule()))
                .contentShape(Capsule())
            }
            .savvyPressFeedback()
            .accessibilityLabel(text(
                "Choose language",
                "選擇語言",
                "选择语言",
                "言語を選択",
                "언어 선택"
            ))
            .accessibilityIdentifier("onboarding.language")

            if isReplay {
                Button {
                    SaveHaptics.tap()
                    onComplete(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(OnboardingV9Palette.ink)
                        .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                        .modifier(OnboardingGlassModifier(shape: Circle()))
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(text(
                    "Close tutorial",
                    "關閉教學",
                    "关闭教程",
                    "チュートリアルを閉じる",
                    "튜토리얼 닫기"
                ))
                .accessibilityIdentifier("onboarding.close")
            }
        }
        .padding(.horizontal, SaveLayout.screenMargin)
        .padding(.top, SaveSpace.xs)
        .padding(.bottom, SaveSpace.tight)
    }

    private var stepPillIndicator: some View {
        HStack(spacing: 5) {
            ForEach(OnboardingStep.allCases, id: \.self) { item in
                Capsule()
                    .fill(
                        item == step
                            ? OnboardingV9Palette.ink
                            : OnboardingV9Palette.ink.opacity(0.18)
                    )
                    .frame(width: item == step ? 18 : 6, height: 5)
            }
            Text(step.stepCounterText)
                .font(.system(.caption2, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(OnboardingV9Palette.muted)
                .padding(.leading, 3)
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(OnboardingV9Palette.surface, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            text(
                "Step \(step.stepNumber) of 3",
                "第 \(step.stepNumber) 步，共 3 步",
                "第 \(step.stepNumber) 步，共 3 步",
                "ステップ \(step.stepNumber) / 3",
                "3단계 중 \(step.stepNumber)단계"
            )
        )
    }

    // MARK: - Living Savvy Companion Presence (Build 253)

    private var companionPresenceBar: some View {
        let snapshot = companionSnapshot
        return HStack(spacing: 10) {
            SavvyMiniCompanionEyes(
                size: 34,
                mood: snapshot.mood,
                typingPulse: companionPulse,
                faceOverride: snapshot.faceOverride,
                interactive: true,
                showsRadarOverlay: false
            )
            .frame(minWidth: SaveLayout.minTap, minHeight: SaveLayout.minTap)
            .accessibilityLabel(text(
                "Savvy companion avatar",
                "Savvy 旅伴頭像",
                "Savvy 旅伴头像",
                "Savvy コンパニオン",
                "Savvy 컴패니언 아바타"
            ))
            .accessibilityHint(text(
                "Double tap to bounce Savvy companion",
                "點兩下與 Savvy 旅伴互動",
                "点两下与 Savvy 旅伴互动",
                "ダブルタップでリアクション",
                "두 번 탭해 반응 보기"
            ))
            .accessibilityIdentifier("onboarding.companionAvatar")

            VStack(alignment: .leading, spacing: 1) {
                Text("Savvy")
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(OnboardingV9Palette.muted)

                Text(snapshot.caption)
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: snapshot.caption)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(OnboardingV9Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.companionBar")
    }

    // MARK: - Editorial Copy & Personalization

    private func editorialCopyBlock(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            if step != .candidate {
                wordSwapEyebrow
            }

            Text(resolvedStepHeadline)
                .font(
                    compact
                        ? .system(.title3, design: .rounded, weight: .black)
                        : .system(.title2, design: .rounded, weight: .black)
                )
                .foregroundStyle(OnboardingV9Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: selectedBacklog)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: selectedStarterIDs.count)
                .accessibilityIdentifier("onboarding.title")

            Text(resolvedStepSubtitle)
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(OnboardingV9Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selectedSource)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selectedBacklog)
        }
    }

    @ViewBuilder
    private var stepPersonalizationControls: some View {
        switch step {
        case .clue:
            step1SourceSelectorBlock
        case .candidate:
            backlogSelectorBlock
        case .mapStamp:
            step3StarterSummaryBlock
        }
    }

    private var step1SourceSelectorBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Cosmos-inspired Day-0 Share Sheet visual cue (Before -> Share -> Real-Photo Map Pin)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(selectedSource.shareCueShortLabel(language: language))
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .foregroundStyle(OnboardingV9Palette.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(OnboardingV9Palette.elevatedSurface, in: Capsule())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(OnboardingV9Palette.muted)
                        .accessibilityHidden(true)

                    HStack(spacing: 3) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption2.weight(.bold))
                        Text(text("Share", "分享", "分享", "シェア", "공유"))
                            .font(.system(.caption2, design: .rounded, weight: .bold))
                    }
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(OnboardingV9Palette.elevatedSurface, in: Capsule())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(OnboardingV9Palette.muted)
                        .accessibilityHidden(true)

                    HStack(spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption2.weight(.bold))
                        Text(text("Photo Pin", "實拍圖釘", "实拍图钉", "写真ピン", "실사 핀"))
                            .font(.system(.caption2, design: .rounded, weight: .black))
                    }
                    .foregroundStyle(OnboardingV9Palette.actionInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(OnboardingV9Palette.action, in: Capsule())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                    Spacer(minLength: 0)
                }

                Text(text(
                    "Share Sheet · \(selectedSource.shareCueShortLabel(language: .english)) → real-photo map pin",
                    "Share Sheet · \(selectedSource.shareCueShortLabel(language: .traditionalChinese)) → 實拍真店地圖",
                    "Share Sheet · \(selectedSource.shareCueShortLabel(language: .simplifiedChinese)) → 实拍真店地图",
                    "共有シート · \(selectedSource.shareCueShortLabel(language: .japanese)) → 実写マップピン",
                    "공유 시트 · \(selectedSource.shareCueShortLabel(language: .korean)) → 실사 지도 핀"
                ))
                .font(.system(.caption2, design: .rounded, weight: .medium))
                .foregroundStyle(OnboardingV9Palette.muted)
                .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.88)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: selectedSource)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                text(
                    "How Share Sheet works: share from \(selectedSource.chipLabel(language: .english)) to Savvy for a real-photo map pin",
                    "Share Sheet 用法：從 \(selectedSource.chipLabel(language: .traditionalChinese)) 按分享即可存進 Savvy，變成實拍真店地圖釘選",
                    "Share Sheet 用法：从 \(selectedSource.chipLabel(language: .simplifiedChinese)) 点分享即可存进 Savvy，变成实拍真店地图标点",
                    "共有シートの使い方：\(selectedSource.chipLabel(language: .japanese)) から共有して Savvy に実写マップピンを保存",
                    "공유 시트 사용법: \(selectedSource.chipLabel(language: .korean))에서 Savvy로 공유해 실사 지도 핀으로 저장"
                )
            )
            .accessibilityIdentifier("onboarding.shareCue")

            Group {
                if dynamicType.isAccessibilitySize {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                        spacing: 6
                    ) {
                        sourceButtons
                    }
                } else {
                    HStack(spacing: 6) {
                        sourceButtons
                    }
                }
            }
        }
        .padding(9)
        .background(OnboardingV9Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var sourceButtons: some View {
        ForEach(OnboardingSocialSource.allCases) { source in
            let isSelected = selectedSource == source
            Button {
                SaveHaptics.select()
                recentlyStamped = false
                companionPulse += 1
                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                    selectedSource = source
                }
            } label: {
                Text(source.chipLabel(language: language))
                    .font(.system(.caption2, design: .rounded, weight: isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? OnboardingV9Palette.actionInk : OnboardingV9Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .padding(.horizontal, 8)
                    .frame(minHeight: SaveLayout.minTap)
                    .frame(maxWidth: .infinity)
                    .background(
                        isSelected ? OnboardingV9Palette.action : OnboardingV9Palette.elevatedSurface,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("onboarding.source.\(source.rawValue)")
        }
    }

    private var backlogSelectorBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                text(
                    "How many saved spots are buried in your phone?",
                    "你手機裡積了多少「以後要去」的截圖或珍藏？",
                    "你手机里攒了多少“以后要去”的截图或收藏？",
                    "スマホの中に、いつか行きたいスクショや保存が何件眠っていますか？",
                    "휴대폰 속에 나중에 가려고 저장해 둔 스크린샷이나 장소가 얼마나 쌓여 있나요?"
                )
            )
            .font(.system(.caption, design: .rounded, weight: .bold))
            .foregroundStyle(OnboardingV9Palette.muted)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                ForEach(OnboardingBacklogTier.allCases) { tier in
                    let isSelected = selectedBacklog == tier
                    Button {
                        SaveHaptics.select()
                        recentlyStamped = false
                        companionPulse += 1
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                            selectedBacklog = tier
                        }
                        hasConfirmedBacklogSelection = true
                        if !isReplay {
                            tier.persist()
                        }
                    } label: {
                        Text(tier.pillLabel)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? OnboardingV9Palette.actionInk : OnboardingV9Palette.ink)
                            .frame(maxWidth: .infinity, minHeight: SaveLayout.minTap)
                            .background(
                                isSelected ? OnboardingV9Palette.action : OnboardingV9Palette.elevatedSurface,
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.backlog.\(tier.rawValue)")
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .accessibilityHidden(true)
                Text(selectedBacklog.step2FreeLimitFraming(language: language))
                    .font(.system(.caption2, design: .rounded, weight: .medium))
                    .foregroundStyle(OnboardingV9Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selectedBacklog)
            .accessibilityIdentifier("onboarding.backlog.valueFraming")
        }
        .padding(10)
        .background(OnboardingV9Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var step3StarterSummaryBlock: some View {
        let savedCount = selectedStarterIDs.count
        let totalCount = OnboardingStarterSpot.taipeiStarters.count
        let counterText = OnboardingStarterSpot.counterLabel(
            savedCount: savedCount,
            totalCount: totalCount,
            language: language
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(text(
                    "Starter picks",
                    "初始口袋名單",
                    "初始收藏清单",
                    "スターター候補",
                    "스타터 추천 장소"
                ))
                .font(.system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(OnboardingV9Palette.muted)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    if savedCount > 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    Text(counterText)
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(savedCount > 0 ? OnboardingV9Palette.actionInk : OnboardingV9Palette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    savedCount > 0 ? OnboardingV9Palette.action : OnboardingV9Palette.elevatedSurface,
                    in: Capsule()
                )
                .accessibilityIdentifier("onboarding.starterCount")
            }

            HStack(spacing: 8) {
                ForEach(OnboardingStarterSpot.taipeiStarters) { spot in
                    let isSaved = selectedStarterIDs.contains(spot.id)
                    let spotName = spot.displayName(language: language)
                    Button {
                        toggleStarterSpot(spot.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSaved ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11, weight: .bold))
                                .accessibilityHidden(true)
                            Text(spotName)
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(isSaved ? OnboardingV9Palette.actionInk : OnboardingV9Palette.ink)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: SaveLayout.minTap)
                        .background(
                            isSaved ? OnboardingV9Palette.action : OnboardingV9Palette.elevatedSurface,
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        isSaved
                            ? text(
                                "\(spotName), saved",
                                "\(spotName)，已收藏",
                                "\(spotName)，已收藏",
                                "\(spotName)、保存済み",
                                "\(spotName), 저장됨"
                            )
                            : text(
                                "Save \(spotName)",
                                "收藏 \(spotName)",
                                "收藏 \(spotName)",
                                "\(spotName)を保存",
                                "\(spotName) 저장"
                            )
                    )
                    .accessibilityAddTraits(isSaved ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.starter.\(spot.id)")
                }
            }
        }
        .padding(12)
        .background(OnboardingV9Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var resolvedStepHeadline: String {
        switch step {
        case .clue:
            return step.title(language: language)
        case .candidate:
            return selectedBacklog.step2Headline(language: language)
        case .mapStamp:
            return Self.step3Headline(savedCount: selectedStarterIDs.count, language: language)
        }
    }

    private var resolvedStepSubtitle: String {
        switch step {
        case .clue:
            return selectedSource.step1Subtitle(language: language)
        case .candidate:
            return step.subtitle(language: language)
        case .mapStamp:
            return selectedBacklog.step3Subtitle(source: selectedSource, language: language)
        }
    }

    private var wordSwapEyebrow: some View {
        let pairs = OnboardingCutoutWordSwap.pairs(language: language)
        let active = pairs.indices.contains(wordSwapIndex) ? pairs[wordSwapIndex] : pairs[0]
        return HStack(spacing: 6) {
            if step == .clue {
                Text(active.struck)
                    .strikethrough(true, color: OnboardingV9Palette.muted)
                    .foregroundStyle(OnboardingV9Palette.muted)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .accessibilityHidden(true)
                Text(active.replacement)
                    .foregroundStyle(OnboardingV9Palette.actionInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(OnboardingV9Palette.action, in: Capsule())
            } else {
                Text(selectedSource.step3Eyebrow(language: language))
                    .tracking(eyebrowTracking)
                    .foregroundStyle(OnboardingV9Palette.muted)
            }
        }
        .font(.system(.caption, design: .rounded, weight: .bold))
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: wordSwapIndex)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.wordSwap")
    }

    // MARK: - Bottom Action Dock

    private var primaryButtonTitle: String {
        step.primaryTitle(language: language, isReplay: isReplay)
    }

    private var actions: some View {
        VStack(spacing: SaveSpace.tight) {
            Button(action: advance) {
                HStack(spacing: SaveSpace.sm) {
                    Text(primaryButtonTitle)
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(OnboardingV9Palette.actionInk.opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                }
                .foregroundStyle(OnboardingV9Palette.actionInk)
                .padding(.horizontal, SaveSpace.md)
                .frame(maxWidth: .infinity, minHeight: dynamicType.isAccessibilitySize ? 50 : 54)
                .background(OnboardingV9Palette.action, in: Capsule())
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.14),
                    radius: 12,
                    y: 5
                )
                .contentShape(Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityLabel(primaryButtonTitle)
            .accessibilityIdentifier("onboarding.primary")

            Group {
                if dynamicType.isAccessibilitySize {
                    VStack(spacing: 0) { secondaryActions }
                } else {
                    HStack(spacing: SaveSpace.lg) { secondaryActions }
                }
            }
            .font(.system(.footnote, design: .rounded, weight: .semibold))
            .foregroundStyle(OnboardingV9Palette.muted)
            .buttonStyle(OnboardingSecondaryActionStyle())
        }
        .padding(.bottom, SaveSpace.tight)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        if step == .candidate {
            Button(text(
                "Not this place",
                "不是這個地方",
                "不是这个地方",
                "この場所ではない",
                "이 장소가 아니에요"
            )) {
                SaveHaptics.tap()
                showsRejection = true
            }
            .accessibilityIdentifier("onboarding.reject")
        } else if !isReplay && step == .clue {
            Button(text(
                "I have a post",
                "我有想存的貼文",
                "我有想存的帖子",
                "保存したい投稿がある",
                "저장할 게시물이 있어요"
            )) {
                SaveHaptics.tap()
                showsInput = true
            }
            .accessibilityIdentifier("onboarding.ownClue")
        } else if !isReplay && step == .mapStamp {
            Button(text(
                "Paste a link I want to save",
                "貼上我想存的連結",
                "粘贴我想存的链接",
                "保存したいリンクを貼り付ける",
                "저장하고 싶은 링크 붙여넣기"
            )) {
                SaveHaptics.tap()
                showsInput = true
            }
            .accessibilityIdentifier("onboarding.ownClue")
        }

        if isReplay || step != .mapStamp {
            Button(skipActionTitle) {
                SaveHaptics.tap()
                finishOnboarding(with: nil)
            }
            .accessibilityIdentifier("onboarding.skip")
        }
    }

    private var skipActionTitle: String {
        if isReplay {
            return text(
                "Close tutorial",
                "關閉教學",
                "关闭教程",
                "チュートリアルを閉じる",
                "튜토리얼 닫기"
            )
        }
        if step == .mapStamp && !selectedStarterIDs.isEmpty {
            return text(
                "Explore with \(selectedStarterIDs.count) saved",
                "帶著 \(selectedStarterIDs.count) 間開始逛",
                "带着 \(selectedStarterIDs.count) 家开始逛",
                "保存した \(selectedStarterIDs.count) 件と探索を始める",
                "저장한 \(selectedStarterIDs.count)곳과 함께 둘러보기"
            )
        }
        return text(
            "Explore first",
            "先逛逛",
            "先逛逛",
            "まず見てみる",
            "먼저 둘러보기"
        )
    }

    // MARK: - Build 253 Monochrome Ink Sheets

    private var languageSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SaveSpace.md) {
                HStack(alignment: .top, spacing: SaveSpace.sm) {
                    Text(languageSettings.text(.chooseLanguage))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(OnboardingV9Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: SaveSpace.xs)
                    Button {
                        SaveHaptics.tap()
                        showsLanguage = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(OnboardingV9Palette.ink)
                            .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                            .modifier(OnboardingGlassModifier(shape: Circle()))
                            .contentShape(Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(text("Close", "關閉", "关闭", "閉じる", "닫기"))
                    .accessibilityIdentifier("onboarding.language.close")
                }

                Text(languageSettings.text(.languageDescription))
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(OnboardingV9Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(Array(AppLanguagePreference.allCases.enumerated()), id: \.element.id) { index, choice in
                        let selected = languageSettings.preference == choice
                        Button {
                            SaveHaptics.select()
                            languageSettings.preference = choice
                            showsLanguage = false
                        } label: {
                            HStack(spacing: SaveSpace.sm) {
                                Text(choice.displayName(language: language))
                                    .font(.system(.headline, design: .rounded, weight: selected ? .bold : .medium))
                                    .foregroundStyle(OnboardingV9Palette.ink)
                                Spacer(minLength: SaveSpace.xs)
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(
                                        selected
                                            ? OnboardingV9Palette.ink
                                            : OnboardingV9Palette.muted.opacity(0.4)
                                    )
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("onboarding.language.\(choice.rawValue)")

                        if index < AppLanguagePreference.allCases.count - 1 {
                            Divider().overlay(OnboardingV9Palette.hairline)
                        }
                    }
                }
            }
            .padding(.horizontal, SaveLayout.screenMargin)
            .padding(.top, SaveSpace.lg)
            .padding(.bottom, SaveSpace.xl)
        }
        .background(OnboardingV9Palette.canvas.ignoresSafeArea())
        .foregroundStyle(OnboardingV9Palette.ink)
        .presentationDetents([.medium, .large])
    }

    private var inputSheet: some View {
        let validClue = Self.clueWorthKeeping(rawClue: clueText, language: language)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: SaveSpace.sm) {
                Button {
                    SaveHaptics.tap()
                    showsInput = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(OnboardingV9Palette.ink)
                        .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                        .modifier(OnboardingGlassModifier(shape: Circle()))
                        .contentShape(Circle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(text("Back", "返回", "返回", "戻る", "뒤로"))
                .accessibilityIdentifier("onboarding.cancelInput")

                Text(text(
                    "Your first place",
                    "你的第一個地點",
                    "你的第一个地点",
                    "最初の場所",
                    "첫 번째 장소"
                ))
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(OnboardingV9Palette.ink)
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SaveLayout.screenMargin)
            .padding(.top, SaveSpace.md)
            .padding(.bottom, SaveSpace.sm)

            ScrollView {
                VStack(alignment: .leading, spacing: SaveSpace.md) {
                    Text(text(
                        "What caught your eye?",
                        "哪個地方讓你心動？",
                        "哪个地方让你心动？",
                        "気になっている場所は？",
                        "마음에 든 장소가 있나요?"
                    ))
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(
                        text(
                            "Paste a link, a caption, or a place note. After sign-in, you can review it before anything is saved.",
                            "貼上連結、貼文內容或地點筆記。登入後再檢查線索，由你決定是否保存。",
                            "粘贴链接、帖子内容或地点笔记。登录后再核对线索，由你决定是否保存。",
                            "リンクや投稿の文、メモを貼り付けてください。サインイン後に確認してから保存できます。",
                            "링크, 게시물 문구 또는 메모를 붙여넣어 주세요. 로그인 후 직접 확인하고 저장할 수 있어요."
                        )
                    )
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(OnboardingV9Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    TextField(
                        text(
                            "Your place clue",
                            "你的地點線索",
                            "你的地点线索",
                            "場所の手がかり",
                            "장소 단서"
                        ),
                        text: $clueText,
                        prompt: Text(
                            text(
                                "e.g. a link, cafe name, or neighborhood note…",
                                "例如：貼文連結、店名，或巷口筆記…",
                                "例如：帖子链接、店名，或街角笔记…",
                                "例：投稿のリンク、カフェ名、エリアのメモなど…",
                                "예: 게시물 링크, 카페 이름, 동네 메모…"
                            )
                        )
                        .foregroundStyle(OnboardingV9Palette.muted.opacity(0.75)),
                        axis: .vertical
                    )
                    .lineLimit(5...10)
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .padding(SaveSpace.md)
                    .frame(minHeight: 152, alignment: .topLeading)
                    .background(
                        OnboardingV9Palette.surface,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(OnboardingV9Palette.hairline, lineWidth: 1.2)
                    )
                    .savvyInputFeedback()
                    .accessibilityLabel(text(
                        "Your place clue",
                        "你的地點線索",
                        "你的地点线索",
                        "場所の手がかり",
                        "장소 단서"
                    ))
                    .accessibilityIdentifier("onboarding.clueEditor")
                }
                .padding(.horizontal, SaveLayout.screenMargin)
                .padding(.vertical, SaveSpace.md)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                guard !isReplay, let clue = validClue else { return }
                SaveHaptics.stamp()
                finishOnboarding(with: clue)
            } label: {
                Text(text(
                    "Continue with my clue",
                    "帶著我的線索繼續",
                    "带着我的线索继续",
                    "この手がかりで続ける",
                    "내 단서로 계속하기"
                ))
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(OnboardingV9Palette.actionInk)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(OnboardingV9Palette.action, in: Capsule())
                .opacity(validClue == nil ? 0.45 : 1)
                .contentShape(Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .disabled(validClue == nil)
            .accessibilityIdentifier("onboarding.continueClue")
            .padding(.horizontal, SaveLayout.screenMargin)
            .padding(.vertical, SaveSpace.md)
            .background(OnboardingV9Palette.canvas.ignoresSafeArea(edges: .bottom))
        }
        .background(OnboardingV9Palette.canvas.ignoresSafeArea())
        .foregroundStyle(OnboardingV9Palette.ink)
    }

    private var rejectionSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SaveSpace.lg) {
                HStack(alignment: .top, spacing: SaveSpace.sm) {
                    Text(text(
                        "Keep the clue. Try another match.",
                        "線索留下，再找找。",
                        "线索留下，再找找。",
                        "手がかりを残して、別の候補を探す。",
                        "단서를 남기고 다른 후보를 찾아보세요."
                    ))
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: SaveSpace.xs)
                    Button {
                        SaveHaptics.tap()
                        showsRejection = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(OnboardingV9Palette.ink)
                            .frame(width: SaveLayout.minTap, height: SaveLayout.minTap)
                            .modifier(OnboardingGlassModifier(shape: Circle()))
                            .contentShape(Circle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(text("Close", "關閉", "关闭", "閉じる", "닫기"))
                    .accessibilityIdentifier("onboarding.reject.close")
                }

                HStack(alignment: .top, spacing: SaveSpace.sm) {
                    SavvyBrandMark(size: 32, framed: false)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Text(
                        text(
                            "In Savvy, you can add an address or choose another place. Nothing is saved until you confirm. This walkthrough uses curated demo spots.",
                            "在 Savvy 裡，你可以補上地址或改選其他地點；確認之前都不會保存。這段教學使用示範地點。",
                            "在 Savvy 里，你可以补上地址或改选其他地点；确认之前都不会保存。这段引导使用示范地点。",
                            "Savvy では住所を追加したり別の場所を選んだりできます。確認するまで保存されません。",
                            "Savvy에서는 주소를 추가하거나 다른 장소를 선택할 수 있어요. 확인하기 전에는 아무것도 저장되지 않아요."
                        )
                    )
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(OnboardingV9Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    SaveHaptics.tap()
                    showsRejection = false
                } label: {
                    Text(text(
                        "Back to the example",
                        "回到範例",
                        "回到示例",
                        "サンプルに戻る",
                        "예시로 돌아가기"
                    ))
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(OnboardingV9Palette.actionInk)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(OnboardingV9Palette.action, in: Capsule())
                    .contentShape(Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("onboarding.backToExample")
            }
            .padding(.horizontal, SaveLayout.screenMargin)
            .padding(.top, SaveSpace.lg)
            .padding(.bottom, SaveSpace.xl)
        }
        .background(OnboardingV9Palette.canvas.ignoresSafeArea())
        .foregroundStyle(OnboardingV9Palette.ink)
        .presentationDetents([.medium, .large])
    }

    // MARK: - Navigation & Helpers

    private func advance() {
        switch Self.primaryActionOutcome(for: step, isReplay: isReplay) {
        case .advance(let next):
            recentlyStamped = false
            companionPulse += 1
            if next == .mapStamp {
                SaveHaptics.stamp()
                hasConfirmedBacklogSelection = true
                if !isReplay {
                    selectedBacklog.persist()
                    SavvyOnboardingStarterStore.save(spotIDs: selectedStarterIDs)
                }
            } else {
                SaveHaptics.tap()
            }
            move(to: next)
        case .completeFirstRun:
            SaveHaptics.stamp()
            finishOnboarding(with: nil)
        case .openOwnClueInput:
            SaveHaptics.tap()
            if !isReplay {
                SavvyOnboardingStarterStore.save(spotIDs: selectedStarterIDs)
            }
            showsInput = true
        case .completeReplay:
            SaveHaptics.tap()
            onComplete(nil)
        }
    }

    private func toggleStarterSpot(_ spotID: String) {
        let added = withAnimation(reduceMotion ? nil : SaveTheme.Motion.stampSpring) {
            wallState.toggleStarter(spotID)
        }
        if added {
            SaveHaptics.stamp()
            recentlyStamped = true
        } else {
            SaveHaptics.select()
            recentlyStamped = false
        }
        companionPulse += 1
        if !isReplay {
            SavvyOnboardingStarterStore.save(spotIDs: wallState.selectedStarterIDs)
        }
    }

    /// Resolves onboarding completion metadata so skipping before confirming Step 2
    /// never persists a fake default backlog tier or emits a fabricated `backlog_tier`.
    nonisolated static func resolvedCompletionMetadata(
        selectedSource: OnboardingSocialSource,
        selectedBacklog: OnboardingBacklogTier,
        hasConfirmedBacklogSelection: Bool
    ) -> (sourceApp: String, backlogTier: OnboardingBacklogTier?) {
        (
            sourceApp: selectedSource.rawValue,
            backlogTier: hasConfirmedBacklogSelection ? selectedBacklog : nil
        )
    }

    static func persistCompletionState(
        isReplay: Bool,
        selectedSource: OnboardingSocialSource,
        selectedBacklog: OnboardingBacklogTier,
        hasConfirmedBacklogSelection: Bool,
        selectedStarterIDs: [String],
        userDefaults: UserDefaults = .standard,
        analytics: SaveFunnelAnalytics = .shared
    ) {
        guard !isReplay else { return }
        let metadata = resolvedCompletionMetadata(
            selectedSource: selectedSource,
            selectedBacklog: selectedBacklog,
            hasConfirmedBacklogSelection: hasConfirmedBacklogSelection
        )
        if let backlogTier = metadata.backlogTier {
            backlogTier.persist(to: userDefaults)
        } else {
            OnboardingBacklogTier.clear(from: userDefaults)
        }
        SavvyOnboardingStarterStore.save(spotIDs: selectedStarterIDs, userDefaults: userDefaults)
        analytics.track(
            .onboardingCompleted(
                sourceApp: metadata.sourceApp,
                backlogTier: metadata.backlogTier?.storageRawValue
            )
        )
    }

    private func finishOnboarding(with clue: String?) {
        Self.persistCompletionState(
            isReplay: isReplay,
            selectedSource: selectedSource,
            selectedBacklog: selectedBacklog,
            hasConfirmedBacklogSelection: hasConfirmedBacklogSelection,
            selectedStarterIDs: selectedStarterIDs
        )
        if Self.shouldPresentPostOnboardingPaywall(
            isReplay: isReplay,
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            hasExternalPaywallHandoff: onRequestPaywall != nil
        ) {
            pendingCompletionClue = clue
            hasSeenOnboardingPaywall = true
            if showsInput {
                shouldPresentPaywallAfterInputDismiss = true
                showsInput = false
            } else {
                showsPostOnboardingPaywall = true
            }
            return
        }
        if showsInput {
            showsInput = false
        }
        onComplete(clue)
    }

    private func presentDeferredPostOnboardingPaywallIfNeeded() {
        guard shouldPresentPaywallAfterInputDismiss else { return }
        shouldPresentPaywallAfterInputDismiss = false
        showsPostOnboardingPaywall = true
    }

    private func completeAfterPostOnboardingPaywall() {
        let clue = pendingCompletionClue
        pendingCompletionClue = nil
        showsPostOnboardingPaywall = false
        onComplete(clue)
    }

    static func resolvedInitialStep(arguments: [String]) -> OnboardingStep {
        guard let raw = arguments.first(where: { $0.hasPrefix("--qa-onboarding-step=") }) else {
            return .clue
        }
        switch raw.dropFirst("--qa-onboarding-step=".count) {
        case "2": return .candidate
        case "3": return .mapStamp
        default: return .clue
        }
    }

    private func move(to next: OnboardingStep) {
        let animation: Animation? = reduceMotion
            ? nil
            : (next == .mapStamp
                ? SaveTheme.Motion.stampSpring
                : .spring(response: 0.36, dampingFraction: 0.80))
        withAnimation(animation) {
            step = next
            wallState.sync(step: next, reduceMotion: reduceMotion)
        }
    }

    private var languageBadgeText: String {
        switch language {
        case .english: return "EN"
        case .traditionalChinese: return "繁中"
        case .simplifiedChinese: return "简中"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    private var eyebrowTracking: CGFloat {
        switch language {
        case .english: return 0.8
        case .traditionalChinese, .simplifiedChinese, .japanese: return 1.2
        case .korean: return 0.6
        }
    }

    private func text(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        languageSettings.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    // MARK: - Pure Testable Logic

    enum PrimaryActionOutcome: Equatable, Sendable {
        case advance(OnboardingStep)
        case completeFirstRun
        case openOwnClueInput
        case completeReplay
    }

    static func primaryActionOutcome(
        for step: OnboardingStep,
        isReplay: Bool
    ) -> PrimaryActionOutcome {
        switch step {
        case .clue:
            return .advance(.candidate)
        case .candidate:
            return .advance(.mapStamp)
        case .mapStamp:
            return isReplay ? .completeReplay : .completeFirstRun
        }
    }

    static func step3Headline(savedCount: Int, language: AppLanguage) -> String {
        guard savedCount > 0 else {
            return language.localized(
                english: "Your first wall is ready.",
                traditionalChinese: "你的第一座相片牆好了。",
                simplifiedChinese: "你的第一面照片墙好了。",
                japanese: "最初のウォールができました。",
                korean: "첫 번째 갤러리 월이 준비됐어요."
            )
        }
        return language.localized(
            english: "\(savedCount) ad-free \(savedCount == 1 ? "spot" : "spots") ready.",
            traditionalChinese: "\(savedCount) 間無業配真店已就位。",
            simplifiedChinese: "\(savedCount) 家无广真店已就位。",
            japanese: "PRなしのリアルなお店 \(savedCount) 件が揃いました。",
            korean: "광고 없는 진짜 장소 \(savedCount)곳이 준비됐어요."
        )
    }

    static func shouldShowProPreview(
        step: OnboardingStep,
        showsProPreviewOption: Bool,
        isReplay: Bool,
        hasPaywallHandler: Bool
    ) -> Bool {
        step == .mapStamp && showsProPreviewOption && !isReplay && hasPaywallHandler
    }

    static func shouldPresentPostOnboardingPaywall(
        isReplay: Bool,
        hasSeenOnboardingPaywall: Bool,
        hasExternalPaywallHandoff: Bool = false
    ) -> Bool {
        !isReplay && !hasSeenOnboardingPaywall && !hasExternalPaywallHandoff
    }

    // Keep old sample literals excluded from the real-input handoff in either language.
    static func clueWorthKeeping(rawClue: String, language: AppLanguage) -> String? {
        let clue = rawClue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clue.isEmpty else { return nil }
        let samples = AppLanguage.allCases.map { sampleClue(language: $0) }
        return samples.contains(clue) ? nil : clue
    }

    static func sampleClue(language: AppLanguage) -> String {
        language.localized(
            english: "IG Reel: quiet cafe with a tiny patio near the station, tagged @hidden.moon.cafe",
            traditionalChinese: "IG Reels：捷運站旁有小庭院的安靜咖啡店，標記 @hidden.moon.cafe",
            simplifiedChinese: "IG Reels：地铁站旁带小庭院的安静咖啡店，标记 @hidden.moon.cafe",
            japanese: "IG リール：駅近くにある小さな中庭付きの静かなカフェ、@hidden.moon.cafe タグ付き",
            korean: "IG 릴스: 역 근처 작은 테라스가 있는 조용한 카페, @hidden.moon.cafe 태그"
        )
    }
}

enum OnboardingStep: Int, CaseIterable, Equatable, Sendable {
    case clue, candidate, mapStamp

    var stepNumber: Int { rawValue + 1 }

    var stepCounterText: String {
        "0\(stepNumber) / 0\(Self.allCases.count)"
    }

    var next: OnboardingStep? {
        switch self {
        case .clue: return .candidate
        case .candidate: return .mapStamp
        case .mapStamp: return nil
        }
    }

    var previous: OnboardingStep? {
        switch self {
        case .clue: return nil
        case .candidate: return .clue
        case .mapStamp: return .candidate
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .clue:
            return language.localized(
                english: "Some places deserve\nmore than a like.",
                traditionalChinese: "想去的地方，\n不只按個喜歡。",
                simplifiedChinese: "想去的地方，\n不只点个赞。",
                japanese: "「いいね」だけでは\n足りない場所がある。",
                korean: "좋아요만 누르기엔\n아까운 장소가 있어요."
            )
        case .candidate:
            return language.localized(
                english: "Real consensus.\nYou have the final say.",
                traditionalChinese: "真實口碑，\n最後由你確認。",
                simplifiedChinese: "真实口碑，\n最后由你确认。",
                japanese: "リアルな評価を見て、\n最後に決めるのはあなた。",
                korean: "진짜 후기를 보고,\n마지막 선택은 직접."
            )
        case .mapStamp:
            return language.localized(
                english: "From someday\nto your own map.",
                traditionalChinese: "把「下次想去」，\n留在自己的地圖。",
                simplifiedChinese: "把“下次想去”，\n留在自己的地图。",
                japanese: "「いつか行きたい」を、\n自分だけの地図に。",
                korean: "‘언젠가 가고 싶은 곳’을,\n나만의 지도에 남겨요."
            )
        }
    }

    func subtitle(language: AppLanguage) -> String {
        switch self {
        case .clue:
            return language.localized(
                english: "Share an IG, Threads, or XHS post and keep the original link beside the spot.",
                traditionalChinese: "分享 IG、Threads 或小紅書貼文，原連結與地點一起留著。",
                simplifiedChinese: "分享 IG、Threads 或小红书帖子，原链接与地点一起留着。",
                japanese: "IG・Threads・小紅書の投稿を共有すると、元のリンクも場所と一緒に残せます。",
                korean: "IG, Threads, 샤오홍슈 게시물을 공유하면 원본 링크가 장소 옆에 함께 남아요."
            )
        case .candidate:
            return language.localized(
                english: "Savvy surfaces ad-free highlights and honest caveats before you save.",
                traditionalChinese: "Savvy 幫你整理無業配亮點與老實提醒，確認後才加入收藏。",
                simplifiedChinese: "Savvy 帮你整理无广亮点与实在提醒，确认后才加入收藏。",
                japanese: "保存前に Savvy がPRなしの見どころと正直な注意点をまとめます。",
                korean: "저장하기 전에 Savvy가 광고 없는 핵심 포인트와 솔직한 주의사항을 정리해 드려요."
            )
        case .mapStamp:
            return language.localized(
                english: "Every confirmed spot joins your private gallery wall, map, and walk.",
                traditionalChinese: "每個確認的地點，都會成為私人相片牆、地圖與散步紀錄。",
                simplifiedChinese: "每个确认的地点，都会进入你的私人照片墙、地图与散步记录。",
                japanese: "確認した場所はすべて、プライベートウォール・地図・散歩記録にまとまります。",
                korean: "확인한 모든 장소는 나만의 갤러리 월, 지도, 산책 기록에 차곡차곡 쌓여요."
            )
        }
    }

    func primaryTitle(language: AppLanguage, isReplay: Bool = false) -> String {
        switch self {
        case .clue:
            return language.localized(
                english: "Try this example",
                traditionalChinese: "用這個範例試試",
                simplifiedChinese: "用这个示例试试",
                japanese: "この例で試す",
                korean: "이 예시로 해보기"
            )
        case .candidate:
            return language.localized(
                english: "Confirm & build my wall",
                traditionalChinese: "確認並生成我的地圖牆",
                simplifiedChinese: "确认并生成我的地图墙",
                japanese: "確認してウォールを作る",
                korean: "확인하고 내 지도 월 만들기"
            )
        case .mapStamp:
            if isReplay {
                return language.localized(
                    english: "Back to Passport",
                    traditionalChinese: "返回護照",
                    simplifiedChinese: "返回护照",
                    japanese: "パスポートに戻る",
                    korean: "패스포트로 돌아가기"
                )
            }
            return language.localized(
                english: "Continue to create your map",
                traditionalChinese: "繼續建立你的地圖",
                simplifiedChinese: "继续建立你的地图",
                japanese: "続けて自分の地図を作る",
                korean: "계속해서 나만의 지도 만들기"
            )
        }
    }
}

private struct OnboardingGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.interactive(!reduceMotion), in: shape)
        } else {
            content
                .background(OnboardingV9Palette.soft, in: shape)
                .overlay(shape.stroke(OnboardingV9Palette.hairline, lineWidth: 1))
        }
    }
}

private struct OnboardingSecondaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, SaveSpace.xs)
            .frame(minHeight: SaveLayout.minTap)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct SaveFirstRunBrandLockup: View {
    var compact = false
    var onDarkPhoto = false

    var body: some View {
        Image("SavvyWordmark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: compact ? 20 : 28)
            .foregroundStyle(onDarkPhoto ? Color.white : OnboardingV9Palette.ink)
            .accessibilityLabel("Savvy")
            .accessibilityAddTraits(.isHeader)
    }
}
