import SwiftUI
import UIKit

/// Savvy Build 253 Monochrome Ink palette for first-run onboarding.
/// Pure crisp `#FFFFFF` light / `#000000` dark canvas, `#111111` ink chrome,
/// `#F4F4F5` soft gray secondary pills, and `#6E6E73` secondary text — letting
/// real venue photography and the Living Savvy Companion Avatar lead.
enum OnboardingV9Palette {
    nonisolated static let whiteCanvasHex = "FFFFFF"
    nonisolated static let darkCanvasHex = "000000"
    nonisolated static let inkBlackHex = "111111"
    nonisolated static let softGrayLightHex = "F4F4F5"
    nonisolated static let softGrayDarkHex = "1C1C1E"
    nonisolated static let mutedLightHex = "6E6E73"
    nonisolated static let mutedDarkHex = "98989D"
    nonisolated static let hairlineLightHex = "E5E5EA"
    nonisolated static let hairlineDarkHex = "2C2C2E"

    static let canvas = Color(light: whiteCanvasHex, dark: darkCanvasHex)
    static let surface = Color(light: softGrayLightHex, dark: softGrayDarkHex)
    static let elevatedSurface = Color(light: whiteCanvasHex, dark: softGrayDarkHex)
    static let soft = Color(light: softGrayLightHex, dark: softGrayDarkHex)
    static let ink = Color(light: inkBlackHex, dark: whiteCanvasHex)
    static let muted = Color(light: mutedLightHex, dark: mutedDarkHex)
    static let hairline = Color(light: hairlineLightHex, dark: hairlineDarkHex)

    /// Solid `#111111` primary pill in Light mode, crisp `#FFFFFF` in Dark mode.
    static let action = Color(light: inkBlackHex, dark: whiteCanvasHex)
    static let actionInk = Color(light: whiteCanvasHex, dark: inkBlackHex)

    /// Crisp `#111111` white-matte Polaroid/stamp frame accent matching `v9-memory-walk`.
    static let stampMatteFill = Color(light: whiteCanvasHex, dark: "141416")
    static let stampMatteStroke = Color(light: inkBlackHex, dark: whiteCanvasHex)
    static let photoBadgeBackdrop = Color.black.opacity(0.48)
}

/// Photo source for curated real Taipei & Shanghai onboarding spots:
/// either a real photo bundled in `BundledVenuePhotos/` or a verified real
/// shop imageset in `Assets.xcassets`. Zero AI-fabricated venue imagery.
enum OnboardingSpotPhotoSource: Equatable, Sendable {
    case bundledVenuePhoto(String)
    case assetCatalog(String)
}

/// Curated real Taipei & Shanghai food spot shown inside Build 253's 3D
/// interactive onboarding collection wall. Every item carries `isExample = true`
/// so pre-auth onboarding never implies personal saved records (`DESIGN.md` L47).
struct OnboardingExampleSpot: Identifiable, Equatable, Sendable {
    let id: String
    let photoSource: OnboardingSpotPhotoSource
    let cityCode: String
    let stampIcon: String
    let stampDateLabel: String
    let usesScallopedFrame: Bool
    let linkedStarterID: String?
    let nameEnglish: String
    let nameTraditionalChinese: String
    let nameSimplifiedChinese: String
    let nameJapanese: String
    let nameKorean: String
    let areaEnglish: String
    let areaTraditionalChinese: String
    let areaSimplifiedChinese: String
    let areaJapanese: String
    let areaKorean: String
    let sourcePlatform: String
    let sourceHandle: String
    let startsStampedOnPreview: Bool
    let isExample: Bool = true

    func displayName(language: AppLanguage) -> String {
        language.localized(
            english: nameEnglish,
            traditionalChinese: nameTraditionalChinese,
            simplifiedChinese: nameSimplifiedChinese,
            japanese: nameJapanese,
            korean: nameKorean
        )
    }

    func areaLabel(language: AppLanguage) -> String {
        language.localized(
            english: areaEnglish,
            traditionalChinese: areaTraditionalChinese,
            simplifiedChinese: areaSimplifiedChinese,
            japanese: areaJapanese,
            korean: areaKorean
        )
    }

    static func exampleBadge(language: AppLanguage) -> String {
        language.localized(
            english: "EXAMPLE",
            traditionalChinese: "示範範例",
            simplifiedChinese: "示范示例",
            japanese: "サンプル",
            korean: "예시"
        )
    }

    static func demoCaption(language: AppLanguage) -> String {
        language.localized(
            english: "Curated demo · Real Taipei & Shanghai spots",
            traditionalChinese: "示範相片牆 · 台北與上海真實店家",
            simplifiedChinese: "示范照片墙 · 台北与上海真实店家",
            japanese: "デモ一覧・台北と上海の実在スポット",
            korean: "데모 컬렉션 · 타이베이·상하이 실제 장소"
        )
    }

    static func savedUnvisitedLabel(language: AppLanguage) -> String {
        language.localized(
            english: "○ Saved",
            traditionalChinese: "○ 想去",
            simplifiedChinese: "○ 想去",
            japanese: "○ 行きたい",
            korean: "○ 가고 싶음"
        )
    }

    static func visitedStampLabel(language: AppLanguage) -> String {
        language.localized(
            english: "✓ Visited",
            traditionalChinese: "✓ 去過",
            simplifiedChinese: "✓ 去过",
            japanese: "✓ 行った",
            korean: "✓ 가봤음"
        )
    }

    static let curatedCatalog: [OnboardingExampleSpot] = [
        OnboardingExampleSpot(
            id: "tpe-beef-noodle",
            photoSource: .bundledVenuePhoto("yong-kang.jpg"),
            cityCode: "TPE",
            stampIcon: "fork.knife",
            stampDateLabel: "Dec 2",
            usesScallopedFrame: false,
            linkedStarterID: "starter.hidden-moon-cafe",
            nameEnglish: "Yongkang Beef Noodle",
            nameTraditionalChinese: "永康牛肉麵",
            nameSimplifiedChinese: "永康牛肉面",
            nameJapanese: "永康牛肉麺",
            nameKorean: "융캉 우육면",
            areaEnglish: "Taipei · Da'an",
            areaTraditionalChinese: "台北市・大安區",
            areaSimplifiedChinese: "台北市・大安区",
            areaJapanese: "台北・大安区",
            areaKorean: "타이베이 · 다안구",
            sourcePlatform: "Threads",
            sourceHandle: "@taipei.noodle",
            startsStampedOnPreview: true
        ),
        OnboardingExampleSpot(
            id: "sha-nanxiang",
            photoSource: .assetCatalog("OnboardingExampleNanxiang"),
            cityCode: "SHA",
            stampIcon: "star.fill",
            stampDateLabel: "Dec 3",
            usesScallopedFrame: true,
            linkedStarterID: nil,
            nameEnglish: "Nanxiang Steamed Bun",
            nameTraditionalChinese: "南翔饅頭店",
            nameSimplifiedChinese: "南翔馒头店",
            nameJapanese: "南翔饅頭店",
            nameKorean: "난샹 만두점",
            areaEnglish: "Shanghai · Yuyuan",
            areaTraditionalChinese: "上海市・豫園",
            areaSimplifiedChinese: "上海市・豫园",
            areaJapanese: "上海・豫園",
            areaKorean: "상하이 · 위위안",
            sourcePlatform: "XHS",
            sourceHandle: "@sh.foodwalk",
            startsStampedOnPreview: false
        ),
        OnboardingExampleSpot(
            id: "tpe-dtf",
            photoSource: .bundledVenuePhoto("din-tai-fung-xinyi.jpg"),
            cityCode: "TPE",
            stampIcon: "fork.knife",
            stampDateLabel: "Nov 28",
            usesScallopedFrame: true,
            linkedStarterID: "starter.fubon-art-museum",
            nameEnglish: "Din Tai Fung Xinyi",
            nameTraditionalChinese: "鼎泰豐 信義店",
            nameSimplifiedChinese: "鼎泰丰 信义店",
            nameJapanese: "鼎泰豊 信義店",
            nameKorean: "딘타이펑 신이점",
            areaEnglish: "Taipei · Dongmen",
            areaTraditionalChinese: "台北市・大安區",
            areaSimplifiedChinese: "台北市・大安区",
            areaJapanese: "台北・東門",
            areaKorean: "타이베이 · 둥먼",
            sourcePlatform: "IG",
            sourceHandle: "@dongmen.eats",
            startsStampedOnPreview: false
        ),
        OnboardingExampleSpot(
            id: "sha-jiajia",
            photoSource: .assetCatalog("OnboardingExampleJiajia"),
            cityCode: "SHA",
            stampIcon: "fork.knife",
            stampDateLabel: "Nov 22",
            usesScallopedFrame: false,
            linkedStarterID: nil,
            nameEnglish: "Jiajia Tangbao",
            nameTraditionalChinese: "佳家湯包",
            nameSimplifiedChinese: "佳家汤包",
            nameJapanese: "佳家湯包",
            nameKorean: "자자 탕바오",
            areaEnglish: "Shanghai · Jing'an",
            areaTraditionalChinese: "上海市・靜安區",
            areaSimplifiedChinese: "上海市・静安区",
            areaJapanese: "上海・静安区",
            areaKorean: "상하이 · 징안구",
            sourcePlatform: "XHS",
            sourceHandle: "@sh.tangbao",
            startsStampedOnPreview: true
        ),
        OnboardingExampleSpot(
            id: "tpe-danbing",
            photoSource: .bundledVenuePhoto("fu-hang-soy-milk.jpg"),
            cityCode: "TPE",
            stampIcon: "fork.knife",
            stampDateLabel: "Nov 18",
            usesScallopedFrame: false,
            linkedStarterID: nil,
            nameEnglish: "Fuhang Soy Milk",
            nameTraditionalChinese: "阜杭豆漿",
            nameSimplifiedChinese: "阜杭豆浆",
            nameJapanese: "阜杭豆漿",
            nameKorean: "푸항 또우장",
            areaEnglish: "Taipei · Zhongzheng",
            areaTraditionalChinese: "台北市・中正區",
            areaSimplifiedChinese: "台北市・中正区",
            areaJapanese: "台北・中正区",
            areaKorean: "타이베이 · 중정구",
            sourcePlatform: "IG",
            sourceHandle: "@morning.tpe",
            startsStampedOnPreview: false
        ),
        OnboardingExampleSpot(
            id: "tpe-raohe",
            photoSource: .bundledVenuePhoto("raohe-pepper-bun.jpg"),
            cityCode: "TPE",
            stampIcon: "star.fill",
            stampDateLabel: "Nov 12",
            usesScallopedFrame: true,
            linkedStarterID: "starter.raohe-pepper-bun",
            nameEnglish: "Raohe Pepper Bun",
            nameTraditionalChinese: "饒河胡椒餅",
            nameSimplifiedChinese: "饶河胡椒饼",
            nameJapanese: "饒河胡椒餅",
            nameKorean: "라오허 후추빵",
            areaEnglish: "Taipei · Songshan",
            areaTraditionalChinese: "台北市・松山區",
            areaSimplifiedChinese: "台北市・松山区",
            areaJapanese: "台北・松山区",
            areaKorean: "타이베이 · 숭산구",
            sourcePlatform: "Threads",
            sourceHandle: "@taipei.night",
            startsStampedOnPreview: false
        ),
    ]
}

/// Non-color + saturation visual contract for each v9 example tile so state
/// never relies on color alone (`DESIGN.md` L88).
struct OnboardingTileVisualState: Equatable, Sendable {
    let isStamped: Bool
    let usesWhiteMatteStampFrame: Bool
    let badgeSymbolName: String
    let statusGlyph: String
    let photoSaturation: Double
    let isExample: Bool
}

/// Pure, unit-testable state machine for Savvy Build 253's Living Companion
/// Avatar (`SavvyMiniCompanionEyes`) inside Onboarding.
struct OnboardingCompanionSnapshot: Equatable, Sendable {
    let mood: SavvyCompanionMood
    let faceOverride: SavvyAvatarFace?
    let caption: String
}

enum OnboardingCompanionPresenter {
    static func resolve(
        step: OnboardingStep,
        isDraggingWall: Bool,
        recentlyStamped: Bool,
        selectedSource: OnboardingSocialSource,
        selectedBacklog: OnboardingBacklogTier,
        stampedCount: Int,
        language: AppLanguage,
        reduceMotion: Bool
    ) -> OnboardingCompanionSnapshot {
        if isDraggingWall {
            return OnboardingCompanionSnapshot(
                mood: reduceMotion ? .listening : .searching,
                faceOverride: .inspecting,
                caption: language.localized(
                    english: "Browsing spots — tap any photo to stamp it",
                    traditionalChinese: "滑動瀏覽中・點任一張照片就能試蓋章",
                    simplifiedChinese: "滑动浏览中・点任一张照片就能试盖章",
                    japanese: "閲覧中・写真をタップしてスタンプを体験",
                    korean: "둘러보는 중 · 사진을 눌러 스탬프를 체험해 보세요"
                )
            )
        }

        if recentlyStamped {
            return OnboardingCompanionSnapshot(
                mood: .happy,
                faceOverride: .happy,
                caption: language.localized(
                    english: "Stamped! \(stampedCount) visited on this preview wall",
                    traditionalChinese: "蓋章完成！這面示範牆已收錄 \(stampedCount) 間去過",
                    simplifiedChinese: "盖章完成！这面示范墙已收录 \(stampedCount) 家去过",
                    japanese: "スタンプ完了！デモウォールに \(stampedCount) 件記録",
                    korean: "스탬프 완료! 데모 월에 \(stampedCount)곳 기록됐어요"
                )
            )
        }

        switch step {
        case .clue:
            let sourceName = selectedSource.shareCueShortLabel(language: language)
            return OnboardingCompanionSnapshot(
                mood: .listening,
                faceOverride: .calm,
                caption: language.localized(
                    english: "Share from \(sourceName) — drag wall or tap a spot",
                    traditionalChinese: "從 \(sourceName) 一鍵存店・滑滑相片牆或點我互動",
                    simplifiedChinese: "从 \(sourceName) 一键存店・滑滑照片墙或点我互动",
                    japanese: "\(sourceName) からワンタップ保存・壁をドラッグしてみよう",
                    korean: "\(sourceName)에서 바로 저장 · 사진 월을 드래그해 보세요"
                )
            )
        case .candidate:
            let surprisedForLarge = selectedBacklog == .large && !reduceMotion
            return OnboardingCompanionSnapshot(
                mood: surprisedForLarge ? .happy : .searching,
                faceOverride: surprisedForLarge ? .surprised : .inspecting,
                caption: surprisedForLarge
                    ? language.localized(
                        english: "100+ buried saves? I’ll turn them into your map.",
                        traditionalChinese: "100+ 則口袋名單交給我，一起變成週末地圖。",
                        simplifiedChinese: "100+ 条收藏交给我，一起变成周末地图。",
                        japanese: "100 件以上も任せて、週末マップにまとめよう。",
                        korean: "100곳 이상도 맡겨 주세요, 주말 지도로 정리할게요."
                    )
                    : language.localized(
                        english: "Checking zero-ad consensus — you have the final say",
                        traditionalChinese: "正在核對無業配真實口碑，最後由你確認",
                        simplifiedChinese: "正在核对无广真实口碑，最后由你确认",
                        japanese: "PRなしのリアルな評価を確認中・決めるのはあなた",
                        korean: "광고 없는 진짜 후기를 확인 중이에요 · 최종 선택은 직접"
                    )
            )
        case .mapStamp:
            return OnboardingCompanionSnapshot(
                mood: .happy,
                faceOverride: .happy,
                caption: language.localized(
                    english: "Your Taipei & Shanghai stamp frames are ready!",
                    traditionalChinese: "你的散步護照與郵票相框已經準備好了！",
                    simplifiedChinese: "你的散步护照与邮票相框已经准备好了！",
                    japanese: "あなただけの散歩パスポートが完成しました！",
                    korean: "나만의 산책 패스포트와 스탬프 프레임이 준비됐어요!"
                )
            )
        }
    }
}

/// Pure, deterministic state machine for Savvy Build 253's interactive 3D
/// tilted collection wall with immediate touch interruption and Reduce Motion
/// 2D fallback.
struct OnboardingCollectionWallState: Equatable, Sendable {
    static let scrollRange: ClosedRange<CGFloat> = -132...4
    static let maxYawDegrees: Double = 7.0

    private(set) var step: OnboardingStep
    private(set) var reduceMotion: Bool
    private(set) var introSettled: Bool
    private(set) var scrollOffset: CGFloat
    private(set) var horizontalYawDegrees: Double
    private(set) var selectedSpotID: String
    private(set) var selectedStarterIDs: [String]
    private(set) var manualStampOverrides: [String: Bool]

    init(
        step: OnboardingStep = .clue,
        reduceMotion: Bool = false,
        introSettled: Bool? = nil,
        selectedSpotID: String = OnboardingExampleSpot.curatedCatalog[0].id,
        selectedStarterIDs: [String] = OnboardingStarterSpot.defaultSelectedIDs
    ) {
        self.step = step
        self.reduceMotion = reduceMotion
        self.introSettled = reduceMotion ? true : (introSettled ?? false)
        self.scrollOffset = 0
        self.horizontalYawDegrees = 0
        self.selectedSpotID = selectedSpotID
        self.selectedStarterIDs = selectedStarterIDs
        self.manualStampOverrides = [:]
    }

    var is3DActive: Bool { !reduceMotion }

    var tiltDegreesX: Double {
        guard !reduceMotion else { return 0 }
        let settledPitch: Double
        switch step {
        case .clue:
            settledPitch = 22
        case .candidate:
            settledPitch = 14
        case .mapStamp:
            settledPitch = 8
        }
        return introSettled ? settledPitch : settledPitch + 12
    }

    var tiltDegreesY: Double {
        reduceMotion ? 0 : horizontalYawDegrees
    }

    var introScale: CGFloat {
        (reduceMotion || introSettled) ? 1.0 : 1.05
    }

    func visualState(for spot: OnboardingExampleSpot) -> OnboardingTileVisualState {
        let stamped = isStamped(spot)
        return OnboardingTileVisualState(
            isStamped: stamped,
            usesWhiteMatteStampFrame: step == .mapStamp && stamped,
            badgeSymbolName: stamped ? "checkmark.circle.fill" : "bookmark.fill",
            statusGlyph: stamped ? "✓" : "○",
            photoSaturation: stamped ? 1.0 : 0.0,
            isExample: spot.isExample
        )
    }

    func isStamped(_ spot: OnboardingExampleSpot) -> Bool {
        if let starterID = spot.linkedStarterID {
            return selectedStarterIDs.contains(starterID)
        }
        if let override = manualStampOverrides[spot.id] {
            return override
        }
        switch step {
        case .clue:
            return spot.startsStampedOnPreview
        case .candidate:
            return spot.startsStampedOnPreview || spot.id == selectedSpotID
        case .mapStamp:
            return true
        }
    }

    func stampedCount(in spots: [OnboardingExampleSpot] = OnboardingExampleSpot.curatedCatalog) -> Int {
        spots.filter { isStamped($0) }.count
    }

    mutating func sync(step: OnboardingStep, reduceMotion: Bool) {
        self.step = step
        self.reduceMotion = reduceMotion
        if reduceMotion {
            self.introSettled = true
            self.horizontalYawDegrees = 0
        }
    }

    mutating func completeIntroIfNotInterrupted() {
        introSettled = true
    }

    mutating func interruptIntro() {
        introSettled = true
    }

    mutating func applyDrag(baseOffset: CGFloat, translation: CGSize) {
        interruptIntro()
        let rawOffset = baseOffset + translation.height * 0.72
        scrollOffset = Self.clamp(rawOffset, to: Self.scrollRange)
        if reduceMotion {
            horizontalYawDegrees = 0
        } else {
            let normalizedX = Double(translation.width / 160)
            horizontalYawDegrees = max(-Self.maxYawDegrees, min(Self.maxYawDegrees, normalizedX * Self.maxYawDegrees))
        }
    }

    mutating func endDrag(baseOffset: CGFloat, predictedTranslation: CGSize) {
        let rawOffset = baseOffset + predictedTranslation.height * 0.45
        scrollOffset = Self.clamp(rawOffset, to: Self.scrollRange)
        horizontalYawDegrees = 0
    }

    @discardableResult
    mutating func toggleStamp(for spot: OnboardingExampleSpot) -> Bool {
        interruptIntro()
        let wasStamped = isStamped(spot)
        selectedSpotID = spot.id
        if let starterID = spot.linkedStarterID {
            return toggleStarter(starterID)
        }
        let next = !wasStamped
        manualStampOverrides[spot.id] = next
        return next
    }

    @discardableResult
    mutating func toggleStarter(_ starterID: String) -> Bool {
        selectedStarterIDs = OnboardingStarterSpot.toggle(starterID, in: selectedStarterIDs)
        return selectedStarterIDs.contains(starterID)
    }

    private static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Subtle postage-stamp scalloped frame matching Savvy `v9-memory-walk.webp`.
private struct V9ScallopedStampShape: Shape {
    var scallopDiameter: CGFloat = 12
    var cornerRadius: CGFloat = 14

    nonisolated func path(in rect: CGRect) -> Path {
        let inset = scallopDiameter * 0.22
        let inner = rect.insetBy(dx: inset, dy: inset)
        var path = Path()

        let topCount = max(4, Int((inner.width - cornerRadius * 2) / scallopDiameter))
        let sideCount = max(4, Int((inner.height - cornerRadius * 2) / scallopDiameter))

        let topStart = CGPoint(x: inner.minX + cornerRadius, y: inner.minY)
        path.move(to: topStart)

        let topSpan = (inner.width - cornerRadius * 2) / CGFloat(topCount)
        for index in 0..<topCount {
            let x0 = inner.minX + cornerRadius + CGFloat(index) * topSpan
            let x1 = x0 + topSpan
            path.addQuadCurve(
                to: CGPoint(x: x1, y: inner.minY),
                control: CGPoint(x: (x0 + x1) / 2, y: inner.minY - inset * 1.45)
            )
        }
        path.addQuadCurve(
            to: CGPoint(x: inner.maxX, y: inner.minY + cornerRadius),
            control: CGPoint(x: inner.maxX, y: inner.minY)
        )

        let sideSpan = (inner.height - cornerRadius * 2) / CGFloat(sideCount)
        for index in 0..<sideCount {
            let y0 = inner.minY + cornerRadius + CGFloat(index) * sideSpan
            let y1 = y0 + sideSpan
            path.addQuadCurve(
                to: CGPoint(x: inner.maxX, y: y1),
                control: CGPoint(x: inner.maxX + inset * 1.45, y: (y0 + y1) / 2)
            )
        }
        path.addQuadCurve(
            to: CGPoint(x: inner.maxX - cornerRadius, y: inner.maxY),
            control: CGPoint(x: inner.maxX, y: inner.maxY)
        )

        for index in (0..<topCount).reversed() {
            let x1 = inner.minX + cornerRadius + CGFloat(index) * topSpan
            let x0 = x1 + topSpan
            path.addQuadCurve(
                to: CGPoint(x: x1, y: inner.maxY),
                control: CGPoint(x: (x0 + x1) / 2, y: inner.maxY + inset * 1.45)
            )
        }
        path.addQuadCurve(
            to: CGPoint(x: inner.minX, y: inner.maxY - cornerRadius),
            control: CGPoint(x: inner.minX, y: inner.maxY)
        )

        for index in (0..<sideCount).reversed() {
            let y1 = inner.minY + cornerRadius + CGFloat(index) * sideSpan
            let y0 = y1 + sideSpan
            path.addQuadCurve(
                to: CGPoint(x: inner.minX, y: y1),
                control: CGPoint(x: inner.minX - inset * 1.45, y: (y0 + y1) / 2)
            )
        }
        path.addQuadCurve(
            to: topStart,
            control: CGPoint(x: inner.minX, y: inner.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Renders a verified real venue photograph from either `BundledVenuePhotos/`
/// or a compressed real shop asset in `Assets.xcassets`.
private struct OnboardingVerifiedSpotImage: View {
    let source: OnboardingSpotPhotoSource

    var body: some View {
        switch source {
        case .bundledVenuePhoto(let fileName):
            if let uiImage = SavvyLocalImageCache.bundledImage(named: fileName, subdirectory: "BundledVenuePhotos") {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(OnboardingV9Palette.surface)
            }
        case .assetCatalog(let assetName):
            Image(assetName)
                .resizable()
                .scaledToFill()
        }
    }
}

/// Restrained, 60fps native SwiftUI Interactive 3D Tilted Collection Wall
/// floating directly on Savvy Build 253's crisp `#FFFFFF` / `#000000` canvas
/// with soft feathering, `v9-saved-wall` borderless photo cards, `v9-memory-walk`
/// white-matte Polaroid/scalloped stamp frames on Step 3, and live hooks for
/// the Living Savvy Companion Avatar (`SavvyMiniCompanionEyes`).
struct OnboardingInkCollectionWall: View {
    let step: OnboardingStep
    @Binding var wallState: OnboardingCollectionWallState
    var compact: Bool = false
    var onDragStateChanged: ((Bool) -> Void)? = nil
    var onTileToggled: ((OnboardingExampleSpot, Bool) -> Void)? = nil

    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var dragStartOffset: CGFloat = 0
    @State private var isDragging = false

    private let spots = OnboardingExampleSpot.curatedCatalog
    private var language: AppLanguage { languageSettings.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            quietHeaderRow
            wallViewport
            quietFooterRow
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.collectionWall")
        .onAppear {
            wallState.sync(step: step, reduceMotion: reduceMotion)
            dragStartOffset = wallState.scrollOffset
        }
        .onChange(of: step) { _, newStep in
            let anim: Animation? = reduceMotion
                ? nil
                : .spring(response: 0.42, dampingFraction: 0.84)
            withAnimation(anim) {
                wallState.sync(step: newStep, reduceMotion: reduceMotion)
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            wallState.sync(step: step, reduceMotion: reduced)
        }
        .task(id: reduceMotion) {
            guard !reduceMotion, !wallState.introSettled else { return }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, !wallState.introSettled else { return }
            withAnimation(.easeOut(duration: 0.72)) {
                wallState.completeIntroIfNotInterrupted()
            }
        }
    }

    private var quietHeaderRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                demoMicroLabel
                Spacer(minLength: 4)
                v9StatePillPair
            }
            VStack(alignment: .leading, spacing: 6) {
                demoMicroLabel
                v9StatePillPair
            }
        }
    }

    private var demoMicroLabel: some View {
        Text(OnboardingExampleSpot.demoCaption(language: language))
            .font(.system(.caption, design: .rounded, weight: .medium))
            .foregroundStyle(OnboardingV9Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("onboarding.wall.exampleHeader")
    }

    private var v9StatePillPair: some View {
        let stampedCount = wallState.stampedCount(in: spots)
        return HStack(spacing: 6) {
            Text(OnboardingExampleSpot.savedUnvisitedLabel(language: language))
                .font(.system(.caption2, design: .rounded, weight: .semibold))
                .foregroundStyle(OnboardingV9Palette.ink)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(OnboardingV9Palette.surface, in: Capsule())

            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
                Text("\(stampedCount)/\(spots.count)")
                    .monospacedDigit()
            }
            .font(.system(.caption2, design: .rounded, weight: .bold))
            .foregroundStyle(OnboardingV9Palette.actionInk)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(OnboardingV9Palette.action, in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.wall.legend")
    }

    private var wallViewport: some View {
        let viewportHeight: CGFloat = {
            if dynamicType.isAccessibilitySize {
                return step == .clue ? 236 : 248
            }
            if compact {
                return step == .clue ? 154 : 172
            }
            return step == .clue ? 182 : 206
        }()
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]

        return ZStack(alignment: .top) {
            if reduceMotion {
                ScrollView(.vertical) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(spots) { spot in
                            tileButton(spot)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("onboarding.wall.2dFallback")
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(spots) { spot in
                        tileButton(spot)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 22)
                .offset(y: wallState.scrollOffset)
                .scaleEffect(wallState.introScale)
                .rotation3DEffect(
                    .degrees(wallState.tiltDegreesX),
                    axis: (x: 1, y: 0, z: 0),
                    anchor: .center,
                    perspective: 0.55
                )
                .rotation3DEffect(
                    .degrees(wallState.tiltDegreesY),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: .center,
                    perspective: 0.65
                )
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                dragStartOffset = wallState.scrollOffset
                                onDragStateChanged?(true)
                            }
                            wallState.applyDrag(baseOffset: dragStartOffset, translation: value.translation)
                        }
                        .onEnded { value in
                            isDragging = false
                            onDragStateChanged?(false)
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                wallState.endDrag(
                                    baseOffset: dragStartOffset,
                                    predictedTranslation: value.predictedEndTranslation
                                )
                            }
                            dragStartOffset = wallState.scrollOffset
                        }
                )
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [
                            OnboardingV9Palette.canvas.opacity(0.92),
                            OnboardingV9Palette.canvas.opacity(0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [
                            OnboardingV9Palette.canvas.opacity(0),
                            OnboardingV9Palette.canvas.opacity(0.96),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 28)
                    .allowsHitTesting(false)
                }
                .accessibilityIdentifier("onboarding.wall.3dStage")
            }
        }
        .frame(height: viewportHeight, alignment: .top)
        .clipped()
    }

    private func tileButton(_ spot: OnboardingExampleSpot) -> some View {
        let visual = wallState.visualState(for: spot)
        let tileHeight: CGFloat = compact ? 86 : 96

        return Button {
            let nowStamped = withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78)) {
                wallState.toggleStamp(for: spot)
            }
            if nowStamped {
                SaveHaptics.stamp()
            } else {
                SaveHaptics.tap()
            }
            onTileToggled?(spot, nowStamped)
        } label: {
            Group {
                if visual.usesWhiteMatteStampFrame {
                    v9MemoryWalkStampCard(spot: spot, visual: visual, tileHeight: tileHeight)
                } else {
                    v9SavedWallPhotoCard(spot: spot, visual: visual, tileHeight: tileHeight)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.wall.tile.\(spot.id)")
        .accessibilityLabel(
            "\(OnboardingExampleSpot.exampleBadge(language: language)), \(spot.displayName(language: language)), \(spot.areaLabel(language: language)), \(visual.isStamped ? OnboardingExampleSpot.visitedStampLabel(language: language) : OnboardingExampleSpot.savedUnvisitedLabel(language: language))"
        )
        .accessibilityHint(
            language.localized(
                english: "Double tap to toggle saved versus visited photo state",
                traditionalChinese: "點兩下切換「想去」與「去過」示範狀態",
                simplifiedChinese: "点两下切换“想去”与“去过”示例状态",
                japanese: "ダブルタップで「行きたい」と「行った」を切り替えます",
                korean: "두 번 탭해 가고 싶음과 가봤음 상태를 전환합니다"
            )
        )
    }

    private func v9SavedWallPhotoCard(
        spot: OnboardingExampleSpot,
        visual: OnboardingTileVisualState,
        tileHeight: CGFloat
    ) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: tileHeight)
                .overlay {
                    OnboardingVerifiedSpotImage(source: spot.photoSource)
                        .saturation(visual.photoSaturation)
                        .contrast(visual.isStamped ? 1.03 : 0.98)
                        .brightness(visual.isStamped ? 0.0 : -0.02)
                }
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.0),
                    Color.black.opacity(0.18),
                    Color.black.opacity(0.72),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Spacer(minLength: 0)
                    Image(systemName: visual.badgeSymbolName)
                        .font(.system(size: visual.isStamped ? 13 : 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 24, height: 24)
                        .background(OnboardingV9Palette.photoBadgeBackdrop, in: Circle())
                        .accessibilityHidden(true)
                }

                Spacer(minLength: 6)

                Text(spot.displayName(language: language))
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                Text(spot.areaLabel(language: language))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(1)
            }
            .padding(9)
        }
        .frame(minHeight: max(SaveLayout.minTap, tileHeight))
        .clipShape(cardShape)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.09),
            radius: 10,
            x: 0,
            y: 4
        )
        .contentShape(cardShape)
    }

    private func v9MemoryWalkStampCard(
        spot: OnboardingExampleSpot,
        visual: OnboardingTileVisualState,
        tileHeight: CGFloat
    ) -> some View {
        let innerHeight = max(SaveLayout.minTap, tileHeight - 10)
        let innerShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let outerRect = RoundedRectangle(cornerRadius: 15, style: .continuous)

        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: innerHeight)
                .overlay {
                    OnboardingVerifiedSpotImage(source: spot.photoSource)
                        .saturation(visual.photoSaturation)
                }
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.02),
                    Color.black.opacity(0.68),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Image(systemName: spot.stampIcon)
                            .font(.system(size: 8.5, weight: .bold))
                        Text(spot.cityCode)
                            .font(.system(size: 9.5, weight: .black, design: .rounded))
                            .tracking(0.5)
                    }
                    .foregroundStyle(OnboardingV9Palette.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(OnboardingV9Palette.stampMatteFill, in: Capsule())
                    .overlay(
                        Capsule().stroke(OnboardingV9Palette.stampMatteStroke, lineWidth: 1.1)
                    )

                    Spacer(minLength: 2)

                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(OnboardingV9Palette.photoBadgeBackdrop, in: Circle())
                        .accessibilityHidden(true)
                }

                Spacer(minLength: 4)

                Text(spot.displayName(language: language))
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                Text("\(spot.stampDateLabel) · \(spot.areaLabel(language: language))")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(1)
            }
            .padding(8)
        }
        .clipShape(innerShape)
        .padding(5)
        .background {
            if spot.usesScallopedFrame {
                V9ScallopedStampShape(scallopDiameter: 13, cornerRadius: 12)
                    .fill(OnboardingV9Palette.stampMatteFill)
            } else {
                outerRect.fill(OnboardingV9Palette.stampMatteFill)
            }
        }
        .overlay {
            if spot.usesScallopedFrame {
                V9ScallopedStampShape(scallopDiameter: 13, cornerRadius: 12)
                    .stroke(OnboardingV9Palette.stampMatteStroke, lineWidth: 1.6)
            } else {
                outerRect.stroke(OnboardingV9Palette.stampMatteStroke, lineWidth: 1.7)
            }
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.08),
            radius: 8,
            x: 0,
            y: 3
        )
        .contentShape(outerRect)
    }

    private var quietFooterRow: some View {
        HStack(spacing: 6) {
            Image(systemName: reduceMotion ? "hand.tap" : "hand.draw")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(OnboardingV9Palette.ink)
                .accessibilityHidden(true)

            Text(
                reduceMotion
                    ? language.localized(
                        english: "Tap a photo to toggle Saved / Visited · Stamps only when you tap “I’m here” (zero background GPS)",
                        traditionalChinese: "點擊照片切換想去／去過・只在按「我到了」時確認，不背景追蹤",
                        simplifiedChinese: "点击照片切换想去／去过・仅在点“我到了”时确认，不后台追踪",
                        japanese: "タップで行きたい／行ったを切替・「到着した」を押した時のみ記録（バックグラウンド追跡なし）",
                        korean: "사진을 눌러 가고 싶음/가봤음 전환 · ‘도착했어요’를 누를 때만 기록 (백그라운드 추적 없음)"
                    )
                    : language.localized(
                        english: "Drag wall · Tap to toggle Saved / Visited · Stamps only on “I’m here” (zero background GPS)",
                        traditionalChinese: "上下拖曳相片牆・輕點切換想去／去過・只在按「我到了」時確認，不背景追蹤",
                        simplifiedChinese: "上下拖动照片墙・轻点切换想去／去过・仅在点“我到了”时确认，不后台追踪",
                        japanese: "上下にドラッグ・タップで切替・「到着した」を押した時のみ記録（バックグラウンド追跡なし）",
                        korean: "위아래로 드래그 · 탭해 상태 전환 · ‘도착했어요’를 누를 때만 기록 (백그라운드 추적 없음)"
                    )
            )
            .font(.system(.caption2, design: .rounded, weight: .medium))
            .foregroundStyle(OnboardingV9Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }
}
