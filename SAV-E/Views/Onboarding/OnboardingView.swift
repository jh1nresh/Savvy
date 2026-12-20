import SwiftUI
import UIKit

/// The walkthrough is local, even when the live import service is unavailable.
enum OnboardingExample {
    static let post = "https://www.instagram.com/p/De3-727lsyD"
    static let address = "台北市大安區金山南路二段31巷17號"
    static let venue = OnboardingExampleSpot.dongmen
}

/// Source selection: where the user discovers places most often.
enum OnboardingSocialSource: String, CaseIterable, Identifiable, Equatable, Sendable {
    case instagram
    case threads
    case xiaohongshu
    case maps
    case screenshots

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
        case .maps: return "Google Maps"
        case .screenshots: return language.localized(english: "Screenshots", traditionalChinese: "手機截圖", simplifiedChinese: "手机截图", japanese: "スクリーンショット", korean: "스크린샷")
        }
    }

    var symbol: String {
        switch self {
        case .instagram: "camera"
        case .threads: "at"
        case .xiaohongshu: "book.closed"
        case .maps: "map"
        case .screenshots: "photo.on.rectangle.angled"
        }
    }

    func instruction(language: AppLanguage) -> String {
        let app = chipLabel(language: language)
        switch self {
        case .screenshots:
            return language.localized(english: "Add a screenshot from Photos", traditionalChinese: "從照片選一張截圖", simplifiedChinese: "从照片选择一张截图", japanese: "写真からスクショを選ぶ", korean: "사진에서 스크린샷 선택")
        case .maps:
            return language.localized(english: "\(app) → Share place → Savvy", traditionalChinese: "\(app) → 分享地點 → Savvy", simplifiedChinese: "\(app) → 分享地点 → Savvy", japanese: "\(app) → 場所を共有 → Savvy", korean: "\(app) → 장소 공유 → Savvy")
        case .instagram, .threads, .xiaohongshu:
            return language.localized(english: "\(app) → Share → Savvy", traditionalChinese: "\(app) → 分享 → Savvy", simplifiedChinese: "\(app) → 分享 → Savvy", japanese: "\(app) → 共有 → Savvy", korean: "\(app) → 공유 → Savvy")
        }
    }
}

/// Storage compatibility with previous versions and the paywall.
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

}

/// Local sample IDs used by the interactive preview wall.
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

struct OnboardingView: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var step: OnboardingStep
    @State private var sources: [OnboardingSocialSource] = []
    @State private var revealed = false
    @State private var pinLanded = false
    @State private var previewSource: OnboardingSocialSource?
    private var activeSource: OnboardingSocialSource { previewSource ?? sources.first ?? .instagram }
    @State private var wallState: OnboardingCollectionWallState
    @State private var isDraggingWall = false
    @State private var recentlyStamped = false
    @State private var companionPulse = 0
    @AppStorage("savvy.hasSeenOnboardingPaywall") private var hasSeenOnboardingPaywall = false
    @State private var showsLanguage = false
    @State private var showsPostOnboardingPaywall = false

    private let isReplay: Bool
    private let showsProPreviewOption: Bool
    private let onRequestPaywall: (() -> Void)?
    private let onComplete: () -> Void

    private var language: AppLanguage { languageSettings.language }

    init(
        isReplay: Bool = false,
        showsProPreviewOption: Bool = false,
        onRequestPaywall: (() -> Void)? = nil,
        onComplete: @escaping () -> Void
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
        _wallState = State(
            initialValue: OnboardingCollectionWallState(
                step: initialStep,
                reduceMotion: reduceMotionEnabled, selectedStarterIDs: []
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
            stampedCount: wallState.stampedCount(),
            language: language,
            reduceMotion: reduceMotion
        )
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                topBar
                ScrollView {
                    tutorial
                        .padding(.horizontal, SaveLayout.screenMargin)
                        .padding(.vertical, 16)
                        .frame(maxWidth: 480)
                        .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 224))
                }
                .scrollIndicators(.hidden)
                .id(step)
                .transition(reduceMotion ? .identity : .opacity)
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
        .sheet(isPresented: $showsLanguage) { languageSheet }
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
                    onComplete()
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
                "Step \(step.stepNumber) of 4",
                "第 \(step.stepNumber) 步，共 4 步",
                "第 \(step.stepNumber) 步，共 4 步",
                "ステップ \(step.stepNumber) / 4",
                "4단계 중 \(step.stepNumber)단계"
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

    private var tutorial: some View {
        VStack(spacing: 20) {
            if step == .clue { scatteredPlaces }
            VStack(spacing: 10) {
                Text(step.title(language: language))
                    .font(.system(.largeTitle, design: .default, weight: .bold))
                    .tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                Text(step == .sources && !sources.isEmpty
                         ? text("Choose one or more.", "可以複選，下一步看各平台的示範。", "可以多选，下一步看各平台的示范。",
                                "複数選択できます。", "여러 개를 선택할 수 있어요.")
                         : step.subtitle(language: language))
                    .font(.body)
                    .foregroundStyle(OnboardingV9Palette.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            switch step {
            case .clue:
                EmptyView()
            case .sources:
                sourceChoices
            case .candidate:
                examplePost
            case .mapStamp:
                previewMap
                OnboardingInkCollectionWall(
                    step: step, wallState: $wallState,
                    onDragStateChanged: { dragging in
                        isDraggingWall = dragging
                        if dragging { recentlyStamped = false }
                    },
                    onTileToggled: { _, stamped in
                        recentlyStamped = stamped
                        companionPulse += 1
                    }
                )
            }
            if step != .sources { companionPresenceBar }
        }
        .frame(maxWidth: .infinity)
    }

    private var scatteredPlaces: some View {
        let spots = OnboardingExampleSpot.curatedCatalog
        return Color.clear
            .frame(height: 272)
            .overlay {
                GeometryReader { geometry in
                    let spread = max(0, min(79, (geometry.size.width - 220) / 2))
                    ZStack {
                        ForEach([1, 3, 0], id: \.self) { index in
                            let side: CGFloat = index == 0 ? 0 : (index == 1 ? -1 : 1)
                            VStack(spacing: 10) {
                                OnboardingVerifiedSpotImage(source: spots[index].photoSource)
                                    .frame(width: 148, height: 175)
                                    .clipShape(RoundedRectangle(cornerRadius: 13))
                                HStack {
                                    Image(systemName: index == 0 ? "paperplane" : (index == 1 ? "photo" : "map"))
                                    Spacer()
                                    Image(systemName: "bookmark.fill")
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 6)
                            }
                            .frame(width: 148)
                            .padding(9)
                            .background(OnboardingV9Palette.elevatedSurface, in: RoundedRectangle(cornerRadius: 21))
                            .overlay(RoundedRectangle(cornerRadius: 21).stroke(OnboardingV9Palette.hairline))
                            .shadow(color: .black.opacity(0.14), radius: 9, y: 5)
                            .rotationEffect(.degrees(side * 13 - 3))
                            .offset(x: side * spread, y: side == 0 ? 7 : -6)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .accessibilityHidden(true)
    }

    private var sourceChoices: some View {
        VStack(spacing: 10) {
            ForEach(OnboardingSocialSource.allCases) { source in
                let selected = sources.contains(source)
                Button {
                    SaveHaptics.select()
                    if selected { sources.removeAll { $0 == source } }
                    else { sources.append(source) }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: source.symbol).frame(width: 30)
                        Text(source.chipLabel(language: language))
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    }
                    .font(.title3)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .foregroundStyle(selected ? OnboardingV9Palette.actionInk : OnboardingV9Palette.ink)
                    .background(selected ? OnboardingV9Palette.action : OnboardingV9Palette.surface,
                                in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("onboarding.source.\(source.rawValue)")
            }
        }
    }

    private var example: OnboardingExampleSpot { OnboardingExample.venue }

    private var examplePost: some View {
        VStack(spacing: 14) {
            if sources.count > 1 {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(sources, id: \.self) { source in
                            Button(source.chipLabel(language: language)) {
                                if activeSource != source { revealed = false }
                                previewSource = source
                            }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(source == activeSource ? OnboardingV9Palette.ink : OnboardingV9Palette.muted)
                                .accessibilityAddTraits(source == activeSource ? .isSelected : [])
                                .accessibilityIdentifier("onboarding.preview.\(source.rawValue)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            VStack(alignment: .leading, spacing: 12) {
                Label(activeSource.instruction(language: language), systemImage: activeSource.symbol)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.shareCue")
                Color.clear.frame(height: 184)
                    .overlay { OnboardingVerifiedSpotImage(source: example.photoSource) }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(alignment: .topLeading) {
                        Text(OnboardingExampleSpot.exampleBadge(language: language))
                            .font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.75), in: Capsule()).padding(10)
                    }
                if !revealed {
                    HStack(spacing: 9) {
                        SavvyBrandMark(size: 30, framed: false)
                        Text(text("Savvy · Dongmen food guide", "Savvy 捷運地圖・東門站", "Savvy 地铁地图・东门站",
                                  "Savvy グルメマップ・東門駅", "Savvy 맛집 지도 · 동먼역"))
                            .font(.headline)
                            .accessibilityIdentifier("onboarding.example.post")
                    }
                } else {
                    exampleResult
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8)))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OnboardingV9Palette.surface, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    private var exampleResult: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mappin.and.ellipse").font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text(example.displayName(language: language))
                    .font(.title3.bold())
                    .accessibilityIdentifier("onboarding.example.name")
                Text(text("17, Ln 31, Sec 2, Jinshan S. Rd., Taipei", OnboardingExample.address,
                          "台北市大安区金山南路二段31巷17号", "台北市大安区金山南路二段31巷17号",
                          "타이베이 다안구 진산남로 2단 31항 17호"))
                    .font(.subheadline)
                    .foregroundStyle(OnboardingV9Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var previewMap: some View {
        OnboardingStreetSketch()
            .frame(height: 148)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay {
                VStack(spacing: 5) {
                    Label(example.displayName(language: language), systemImage: "bookmark.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .foregroundStyle(OnboardingV9Palette.actionInk)
                        .background(OnboardingV9Palette.action, in: Capsule())
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 32))
                        .background(OnboardingV9Palette.canvas, in: Circle())
                }
                .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
                .offset(y: reduceMotion || pinLanded ? -10 : -70)
                .onAppear {
                    withAnimation(reduceMotion ? nil : SaveTheme.Motion.stampSpring) { pinLanded = true }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("onboarding.example.pin")
            }
            .overlay(alignment: .bottomLeading) {
                if !dynamicType.isAccessibilitySize {
                    Label(text("Dongmen · 4 min walk", "東門站・步行約 4 分鐘", "东门站・步行约 4 分钟",
                               "東門駅・徒歩約4分", "동먼역 · 도보 약 4분"), systemImage: "tram.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(OnboardingV9Palette.canvas, in: Capsule())
                        .padding(9)
                }
            }
    }


    private var primaryButtonTitle: String {
        if step == .candidate && !revealed {
            return text("Find the place in this example", "找出範例中的店", "找出示例中的店", "サンプルのお店を探す", "예시에서 가게 찾기")
        }
        return step.primaryTitle(language: language, isReplay: isReplay)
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
        if isReplay || step != .mapStamp {
            Button(skipActionTitle) {
                SaveHaptics.tap()
                finishOnboarding()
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
        return text(
            "Skip to sign in", "跳過教學，前往登入", "跳过教程，前往登录", "スキップしてログイン", "건너뛰고 로그인"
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

    private func advance() {
        if step == .candidate && !revealed {
            SaveHaptics.select()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { revealed = true }
            return
        }
        switch Self.primaryActionOutcome(for: step, isReplay: isReplay) {
        case .advance(let next):
            recentlyStamped = false
            companionPulse += 1
            if next == .mapStamp { SaveHaptics.stamp() }
            else { SaveHaptics.tap() }
            if next == .candidate {
                previewSource = nil
                revealed = false
            }
            move(to: next)
        case .completeFirstRun:
            SaveHaptics.stamp()
            finishOnboarding()
        case .completeReplay:
            SaveHaptics.tap()
            onComplete()
        }
    }

    static func persistCompletionState(
        isReplay: Bool,
        selectedSource: OnboardingSocialSource?,
        userDefaults: UserDefaults = .standard,
        analytics: SaveFunnelAnalytics = .shared
    ) {
        guard !isReplay else { return }
        OnboardingBacklogTier.clear(from: userDefaults)
        analytics.track(.onboardingCompleted(sourceApp: selectedSource?.rawValue))
    }

    private func finishOnboarding() {
        Self.persistCompletionState(isReplay: isReplay, selectedSource: sources.first)
        if Self.shouldPresentPostOnboardingPaywall(
            isReplay: isReplay,
            hasSeenOnboardingPaywall: hasSeenOnboardingPaywall,
            hasExternalPaywallHandoff: onRequestPaywall != nil
        ) {
            hasSeenOnboardingPaywall = true
            showsPostOnboardingPaywall = true
            return
        }
        onComplete()
    }

    private func completeAfterPostOnboardingPaywall() {
        showsPostOnboardingPaywall = false
        onComplete()
    }

    static func resolvedInitialStep(arguments: [String]) -> OnboardingStep {
        guard let raw = arguments.first(where: { $0.hasPrefix("--qa-onboarding-step=") }) else {
            return .clue
        }
        switch raw.dropFirst("--qa-onboarding-step=".count) {
        case "2": return .sources
        case "3": return .candidate
        case "4": return .mapStamp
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
            if next != .mapStamp { pinLanded = false }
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
        case completeReplay
    }

    static func primaryActionOutcome(
        for step: OnboardingStep,
        isReplay: Bool
    ) -> PrimaryActionOutcome {
        if let next = step.next { return .advance(next) }
        return isReplay ? .completeReplay : .completeFirstRun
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
}

enum OnboardingStep: Int, CaseIterable, Equatable, Sendable {
    case clue, sources, candidate, mapStamp

    var stepNumber: Int { rawValue + 1 }
    var stepCounterText: String { String(format: "%02d / %02d", stepNumber, Self.allCases.count) }
    var next: Self? { Self(rawValue: rawValue + 1) }
    var previous: Self? { Self(rawValue: rawValue - 1) }

    func title(language: AppLanguage) -> String {
        switch self {
        case .clue: return language.localized(english: "Saved it somewhere.\nBut where?", traditionalChinese: "收藏了好多店，\n想去時卻找不到？", simplifiedChinese: "收藏了好多店，\n想去时却找不到？", japanese: "保存したあのお店、\nどこだっけ？", korean: "저장한 그 가게,\n어디 있었지?")
        case .sources: return language.localized(english: "Where do you save places?", traditionalChinese: "你平常把想去的地方\n存在哪裡？", simplifiedChinese: "你平常把想去的地方\n存在哪里？", japanese: "行きたい場所はどこに保存していますか？", korean: "가고 싶은 곳을 어디에 저장하세요?")
        case .candidate: return language.localized(english: "From a post to a pin", traditionalChinese: "把想去的店放上地圖", simplifiedChinese: "把想去的店放上地图", japanese: "投稿から地図へ", korean: "게시물에서 지도로")
        case .mapStamp: return language.localized(english: "Your next stop,\nat a glance.", traditionalChinese: "下次出門，\n打開地圖就知道去哪。", simplifiedChinese: "下次出门，\n打开地图就知道去哪。", japanese: "次のお出かけは、\n地図を開くだけ。", korean: "다음에 갈 곳을\n지도에서 한눈에.")
        }
    }

    func subtitle(language: AppLanguage) -> String {
        switch self {
        case .clue: return language.localized(english: "Bring your posts and screenshots together on one map.", traditionalChinese: "把貼文和截圖，整理成一張地圖。", simplifiedChinese: "把帖子和截图整理成一张地图。", japanese: "投稿もスクショも、Savvy でひとつの地図に。", korean: "게시물과 스크린샷을 Savvy 지도 한 장에 모아 보세요.")
        case .sources: return language.localized(english: "Pick any that apply, or continue with an Instagram example.", traditionalChinese: "可以複選。直接繼續會用 Instagram 示範。", simplifiedChinese: "可以多选。直接继续会用 Instagram 示范。", japanese: "複数選択できます。未選択なら Instagram の例で進みます。", korean: "여러 개를 선택하거나 Instagram 예시로 계속하세요.")
        case .candidate: return language.localized(english: "Savvy looks for a name and address. You decide what to save.", traditionalChinese: "Savvy 找出店名和地址，由你確認。", simplifiedChinese: "Savvy 找出店名和地址，由你确认。", japanese: "Savvy が店名と住所を探します。保存する前に確認しましょう。", korean: "Savvy가 찾은 가게 이름과 주소를 확인하고 저장하세요.")
        case .mapStamp: return language.localized(english: "Tap a photo to try a visit stamp on this sample map.", traditionalChinese: "試著點一下示範照片，蓋上「去過」印章。", simplifiedChinese: "试着点一下示范照片，盖上「去过」印章。", japanese: "サンプル写真をタップして訪問スタンプを体験。", korean: "예시 사진을 눌러 방문 스탬프를 찍어 보세요.")
        }
    }

    func primaryTitle(language: AppLanguage, isReplay: Bool = false) -> String {
        if isReplay && self == .mapStamp {
            return language.localized(english: "Back to Passport", traditionalChinese: "返回護照", simplifiedChinese: "返回护照", japanese: "パスポートに戻る", korean: "여권으로 돌아가기")
        }
        switch self {
        case .clue: return language.localized(english: "Organize my saves", traditionalChinese: "開始整理我的收藏", simplifiedChinese: "开始整理我的收藏", japanese: "保存した場所を整理する", korean: "저장한 장소 정리하기")
        case .sources: return language.localized(english: "Show me an example", traditionalChinese: "看看範例", simplifiedChinese: "查看示例", japanese: "サンプルを見る", korean: "예시 보기")
        case .candidate: return language.localized(english: "Add to sample map", traditionalChinese: "加入示範地圖", simplifiedChinese: "加入示范地图", japanese: "サンプル地図に追加", korean: "예시 지도에 추가")
        case .mapStamp: return language.localized(english: "Sign in to start my map", traditionalChinese: "登入並建立我的地圖", simplifiedChinese: "登录并创建我的地图", japanese: "ログインして地図を作成", korean: "로그인하고 내 지도 만들기")
        }
    }
}

/// Offline illustration only. No location permission or network tiles during the demo.
private struct OnboardingStreetSketch: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for i in -1...8 {
                let x = CGFloat(i) * w / 7
                var street = Path()
                street.move(to: CGPoint(x: x, y: -4))
                street.addLine(to: CGPoint(x: x + 31, y: h + 4))
                context.stroke(street, with: .color(OnboardingV9Palette.canvas), lineWidth: i == 1 ? 14 : 5)
            }
            for i in 0...4 {
                let y = CGFloat(i) * h / 3
                var street = Path()
                street.move(to: CGPoint(x: 0, y: y + 24))
                street.addLine(to: CGPoint(x: w, y: y - 36))
                context.stroke(street, with: .color(OnboardingV9Palette.canvas), lineWidth: i == 1 ? 12 : 5)
            }
            var walk = Path()
            walk.move(to: CGPoint(x: w * 0.18, y: h - 34))
            walk.addLine(to: CGPoint(x: w * 0.16, y: h * 0.64))
            walk.addLine(to: CGPoint(x: w * 0.32, y: h * 0.57))
            walk.addLine(to: CGPoint(x: w * 0.34, y: h * 0.68))
            walk.addLine(to: CGPoint(x: w * 0.5, y: h * 0.6))
            context.stroke(walk, with: .color(OnboardingV9Palette.ink.opacity(0.7)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 6]))
        }
        .background(OnboardingV9Palette.ink.opacity(0.10))
        .accessibilityHidden(true)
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
