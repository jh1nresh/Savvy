import SwiftUI
import UIKit

/// A hint for the first signed-in session only. Never persist a pre-login preference across accounts.
private struct FirstSaveSourceKey: EnvironmentKey {
    static let defaultValue: OnboardingSocialSource? = nil
}

extension EnvironmentValues {
    var firstSaveSource: OnboardingSocialSource? {
        get { self[FirstSaveSourceKey.self] }
        set { self[FirstSaveSourceKey.self] = newValue }
    }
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
            english: "Rednote",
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

struct OnboardingView: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var step: OnboardingStep
    @State private var sources: [OnboardingSocialSource] = []
    @State private var companionPulse = 0
    @AppStorage("savvy.hasSeenOnboardingPaywall") private var hasSeenOnboardingPaywall = false
    @State private var showsLanguage = false
    @State private var showsPostOnboardingPaywall = false

    private let isReplay: Bool
    private let showsProPreviewOption: Bool
    private let onRequestPaywall: (() -> Void)?
    private let onSelectSource: (OnboardingSocialSource?) -> Void
    private let onComplete: () -> Void

    private var language: AppLanguage { languageSettings.language }

    init(
        isReplay: Bool = false,
        showsProPreviewOption: Bool = false,
        onRequestPaywall: (() -> Void)? = nil,
        onSelectSource: @escaping (OnboardingSocialSource?) -> Void = { _ in },
        onComplete: @escaping () -> Void
    ) {
        self.isReplay = isReplay
        self.showsProPreviewOption = showsProPreviewOption
        self.onRequestPaywall = onRequestPaywall
        self.onSelectSource = onSelectSource
        self.onComplete = onComplete
#if DEBUG
        let initialStep = Self.resolvedInitialStep(arguments: ProcessInfo.processInfo.arguments)
#else
        let initialStep: OnboardingStep = .clue
#endif
        _step = State(initialValue: initialStep)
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
        let count = OnboardingStep.allCases.count
        return HStack(spacing: 5) {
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
                "Step \(step.stepNumber) of \(count)",
                "第 \(step.stepNumber) 步，共 \(count) 步",
                "第 \(step.stepNumber) 步，共 \(count) 步",
                "ステップ \(step.stepNumber) / \(count)",
                "\(count)단계 중 \(step.stepNumber)단계"
            )
        )
    }

    // MARK: - Living Savvy Companion Presence (Build 253)

    private var companionPresenceBar: some View {
        let caption = step == .demo
            ? language.localized(english: "Example only. You choose what to save.", traditionalChinese: "這是示範。要不要收藏，由你決定。", simplifiedChinese: "这是演示。是否收藏，由你决定。", japanese: "これはデモです。保存するかは自分で選べます。", korean: "예시예요. 저장할 장소는 직접 선택하세요.")
            : language.localized(english: "See how a post becomes a pin.", traditionalChinese: "一起看看怎麼收藏一個地方。", simplifiedChinese: "一起看看怎么收藏一个地方。", japanese: "投稿が地図のピンに変わる様子を見てみましょう。", korean: "게시물이 지도 핀으로 바뀌는 과정을 보세요.")
        return HStack(spacing: 10) {
            SavvyMiniCompanionEyes(
                size: 34,
                mood: step == .demo ? .happy : .listening,
                typingPulse: companionPulse,
                faceOverride: step == .demo ? .happy : .calm,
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

                Text(caption)
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: caption)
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
                Text(step.subtitle(language: language))
                    .font(.body)
                    .foregroundStyle(OnboardingV9Palette.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            switch step {
            case .clue:
                EmptyView()
            case .demo:
                OnboardingPostDemo(language: language)
            case .sources:
                sourceChoices
            }
            if step != .sources { companionPresenceBar }
        }
        .frame(maxWidth: .infinity)
    }

    private var scatteredPlaces: some View {
        let spots = OnboardingPostDemo.photos
        return Color.clear
            .frame(height: 272)
            .overlay {
                GeometryReader { geometry in
                    let spread = max(0, min(79, (geometry.size.width - 220) / 2))
                    ZStack {
                        ForEach([1, 2, 0], id: \.self) { index in
                            let side: CGFloat = index == 0 ? 0 : (index == 1 ? -1 : 1)
                            VStack(spacing: 10) {
                                OnboardingVerifiedSpotImage(source: spots[index])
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
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.chipLabel(language: language))
                                .font(.headline)
                            if selected {
                                Text(source.instruction(language: language))
                                    .font(.footnote.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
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
        if step != .sources {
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
        switch Self.primaryActionOutcome(for: step, isReplay: isReplay) {
        case .advance(let next):
            companionPulse += 1
            SaveHaptics.tap()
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
        if !isReplay { onSelectSource(sources.first) }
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
        case "2": return .demo
        case "3": return .sources
        default: return .clue
        }
    }

    private func move(to next: OnboardingStep) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80)) {
            step = next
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
        step == .sources && showsProPreviewOption && !isReplay && hasPaywallHandler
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
    case clue, demo, sources

    var stepNumber: Int { rawValue + 1 }
    var stepCounterText: String { String(format: "%02d / %02d", stepNumber, Self.allCases.count) }
    var next: Self? { Self(rawValue: rawValue + 1) }
    var previous: Self? { Self(rawValue: rawValue - 1) }

    func title(language: AppLanguage) -> String {
        switch self {
        case .clue: return language.localized(english: "Saved it somewhere.\nBut where?", traditionalChinese: "收藏了好多店，\n想去時卻找不到？", simplifiedChinese: "收藏了好多店，\n想去时却找不到？", japanese: "保存したあのお店、\nどこだっけ？", korean: "저장한 그 가게,\n어디 있었지?")
        case .demo: return language.localized(english: "From a post to a pin", traditionalChinese: "把貼文變成地圖收藏", simplifiedChinese: "把帖子变成地图收藏", japanese: "投稿から地図のピンへ", korean: "게시물에서 지도 핀으로")
        case .sources: return language.localized(english: "Where do you save places?", traditionalChinese: "你平常把想去的地方\n存在哪裡？", simplifiedChinese: "你平常把想去的地方\n存在哪里？", japanese: "行きたい場所はどこに保存していますか？", korean: "가고 싶은 곳을 어디에 저장하세요?")
        }
    }

    func subtitle(language: AppLanguage) -> String {
        switch self {
        case .clue: return language.localized(english: "Bring your posts and screenshots together on one map.", traditionalChinese: "把貼文和截圖，整理成一張地圖。", simplifiedChinese: "把帖子和截图整理成一张地图。", japanese: "投稿もスクショも、Savvy でひとつの地図に。", korean: "게시물과 스크린샷을 Savvy 지도 한 장에 모아 보세요.")
        case .demo: return language.localized(english: "Share a post with Savvy. Check the place before you save it.", traditionalChinese: "分享貼文給 Savvy，確認地點後就能收藏。", simplifiedChinese: "分享帖子给 Savvy，确认地点后就能收藏。", japanese: "投稿を Savvy にシェア。場所を確認して保存できます。", korean: "Savvy로 게시물을 공유하고 장소를 확인한 뒤 저장하세요.")
        case .sources: return language.localized(english: "Choose any to see how to share, or continue without selecting.", traditionalChinese: "可複選，也可以直接繼續。", simplifiedChinese: "可多选，也可以直接继续。", japanese: "複数選択して共有方法を確認できます。未選択でも進めます。", korean: "여러 개를 선택해 공유 방법을 보거나 선택 없이 계속하세요.")
        }
    }

    func primaryTitle(language: AppLanguage, isReplay: Bool = false) -> String {
        if isReplay && self == .sources {
            return language.localized(english: "Back to Passport", traditionalChinese: "返回護照", simplifiedChinese: "返回护照", japanese: "パスポートに戻る", korean: "여권으로 돌아가기")
        }
        switch self {
        case .clue: return language.localized(english: "Organize my saves", traditionalChinese: "開始整理我的收藏", simplifiedChinese: "开始整理我的收藏", japanese: "保存した場所を整理する", korean: "저장한 장소 정리하기")
        case .demo: return language.localized(english: "Continue", traditionalChinese: "繼續", simplifiedChinese: "继续", japanese: "次へ", korean: "계속")
        case .sources: return language.localized(english: "Sign in to start my map", traditionalChinese: "登入並建立我的地圖", simplifiedChinese: "登录并创建我的地图", japanese: "ログインして地図を作成", korean: "로그인하고 내 지도 만들기")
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
