#if SAVVY_MAIN_APP
import SwiftUI

enum SavvyAIMode: String, CaseIterable, Identifiable {
    case explore = "Explore", date = "Date", foodie = "Foodie", planner = "Planner"
    var id: String { rawValue }

    nonisolated var index: Int {
        switch self {
        case .explore: 0
        case .date: 1
        case .foodie: 2
        case .planner: 3
        }
    }

    func shifted(_ step: Int) -> Self {
        let modes = Self.allCases
        return modes[(index + step % modes.count + modes.count) % modes.count]
    }

    var tint: Color {
        switch self {
        case .explore: Color(hex: "6AC4FC")
        case .date: Color(hex: "FF8198")
        case .foodie: Color(hex: "FFB66C")
        case .planner: Color(hex: "968BFA")
        }
    }

    func prompt(_ language: AppLanguage, hasPlaces: Bool) -> String {
        switch self {
        case .explore where !hasPlaces:
            return language.localized(english: "Help me discover a neighborhood. Ask me which city first.",
                traditionalChinese: "我想探索新街區，先問我想去哪座城市。", simplifiedChinese: "我想探索新街区，先问我想去哪座城市。",
                japanese: "街歩きがしたい。まず行きたい都市を聞いて。", korean: "동네를 탐색하고 싶어요. 먼저 도시를 물어봐 줘.")
        case .explore:
            return language.localized(english: "Pick three of my saves for a weekend walk.",
                traditionalChinese: "從我的收藏挑三站，排一趟週末散步。", simplifiedChinese: "从我的收藏挑三站，安排周末散步。",
                japanese: "保存した場所から週末の散歩に合う3か所を選んで。", korean: "저장한 장소 세 곳으로 주말 산책 코스를 짜 줘.")
        case .date:
            return language.localized(english: "Plan a relaxed date with coffee and a walk.",
                traditionalChinese: "幫我安排一場喝咖啡、散步的午後約會。", simplifiedChinese: "帮我安排一场喝咖啡、散步的午后约会。",
                japanese: "カフェと散歩を楽しむ午後のデートを考えて。", korean: "커피와 산책을 즐길 오후 데이트를 짜 줘.")
        case .foodie:
            return language.localized(english: "Find a lunch spot and a dessert nearby.",
                traditionalChinese: "幫我挑一家午餐，再找附近的甜點。", simplifiedChinese: "帮我挑一家午餐，再找附近的甜点。",
                japanese: "ランチと近くのデザートのお店を教えて。", korean: "점심과 근처 디저트 가게를 추천해 줘.")
        case .planner:
            return language.localized(english: "Plan a half day with short walks between stops.",
                traditionalChinese: "幫我排半日行程，每站之間走路就能到。", simplifiedChinese: "帮我排半日行程，每站之间步行可达。",
                japanese: "徒歩で回れる半日コースを組んで。", korean: "걸어서 둘러볼 수 있는 반나절 코스를 짜 줘.")
        }
    }
}

/// Pure circular wheel math & physics constants for Ask Savvy's 4-item right-edge mode rail.
nonisolated enum SavvyAIModeWheelPhysics {
    static let earWidth: CGFloat = 58
    static let earHeight: CGFloat = 240
    static let itemSpacing: CGFloat = 68
    static let activeIconScale: CGFloat = 1.12
    static let inactiveOpacity: Double = 0.72
    static let fadeStartDistance: CGFloat = 1.0
    static let fadeEndDistance: CGFloat = 1.72
    static let hitTestableMaxDistance: CGFloat = 1.45
    static let maxMomentumSteps: CGFloat = 2.0
    static let momentumProjectionFactor: CGFloat = 0.45

    /// Shortest signed circular distance in `[-count/2, +count/2)`.
    static func wrappedDistance(
        itemIndex: Int,
        wheelOffset: CGFloat,
        count: Int = SavvyAIMode.allCases.count
    ) -> CGFloat {
        guard count > 0, wheelOffset.isFinite else { return 0 }
        let n = CGFloat(count)
        guard n.isFinite, n > 0 else { return 0 }
        let itemMod = CGFloat(itemIndex % count)
        let offsetMod = wheelOffset.truncatingRemainder(dividingBy: n)
        let rawMod = (itemMod - offsetMod).truncatingRemainder(dividingBy: n)
        let shifted = (rawMod + n * 0.5).truncatingRemainder(dividingBy: n)
        let positive = shifted < 0 ? shifted + n : shifted
        return positive - n * 0.5
    }

    static func nearestIndex(for wheelOffset: CGFloat, count: Int = SavvyAIMode.allCases.count) -> Int {
        guard count > 0, wheelOffset.isFinite else { return 0 }
        let n = CGFloat(count)
        guard n.isFinite, n > 0 else { return 0 }
        let wrapped = wheelOffset.rounded().truncatingRemainder(dividingBy: n)
        guard wrapped.isFinite,
              wrapped >= CGFloat(Int.min),
              wrapped < CGFloat(Int.max) else { return 0 }
        let rem = Int(wrapped) % count
        return rem < 0 ? rem + count : rem
    }

    static func nearestMode(for wheelOffset: CGFloat) -> SavvyAIMode {
        let modes = SavvyAIMode.allCases
        return modes[nearestIndex(for: wheelOffset, count: modes.count)]
    }

    static func shortestOffsetTarget(
        from currentOffset: CGFloat,
        to targetIndex: Int,
        count: Int = SavvyAIMode.allCases.count
    ) -> CGFloat {
        let safeCount = max(1, count)
        guard currentOffset.isFinite else {
            return CGFloat(((targetIndex % safeCount) + safeCount) % safeCount)
        }
        return currentOffset + wrappedDistance(itemIndex: targetIndex, wheelOffset: currentOffset, count: safeCount)
    }

    static func projectedSnapOffset(
        dragStartOffset: CGFloat,
        translationHeight: CGFloat,
        predictedEndTranslationHeight: CGFloat,
        itemSpacing: CGFloat = Self.itemSpacing,
        maxMomentumSteps: CGFloat = Self.maxMomentumSteps
    ) -> CGFloat {
        guard dragStartOffset.isFinite,
              translationHeight.isFinite,
              predictedEndTranslationHeight.isFinite,
              itemSpacing.isFinite,
              itemSpacing > 0 else {
            return dragStartOffset.isFinite ? dragStartOffset.rounded() : 0
        }
        let safeMaxMomentum = maxMomentumSteps.isFinite ? max(0, maxMomentumSteps) : Self.maxMomentumSteps
        let current = dragStartOffset - translationHeight / itemSpacing
        let predicted = dragStartOffset - predictedEndTranslationHeight / itemSpacing
        let rawMomentum = (predicted - current) * momentumProjectionFactor
        let clampedMomentum = max(-safeMaxMomentum, min(safeMaxMomentum, rawMomentum))
        let result = (current + clampedMomentum).rounded()
        return result.isFinite ? result : dragStartOffset.rounded()
    }

    /// Smooth opacity curve: `1.0` at center, `0.72` at `±1`, softly tapering to `0` by `±1.72`
    /// so the back seam (`±2.0`) wraps while completely invisible.
    static func itemOpacity(distance: CGFloat) -> Double {
        let absD = abs(distance)
        guard absD.isFinite else { return 0 }
        if absD <= fadeStartDistance {
            let t = Double(absD / fadeStartDistance)
            return 1.0 - (1.0 - inactiveOpacity) * t
        }
        if absD >= fadeEndDistance {
            return 0
        }
        let t = Double((absD - fadeStartDistance) / (fadeEndDistance - fadeStartDistance))
        let smooth = t * t * (3 - 2 * t)
        return inactiveOpacity * (1.0 - smooth)
    }

    static func activeCloseness(distance: CGFloat) -> CGFloat {
        let absD = abs(distance)
        guard absD.isFinite else { return 0 }
        return max(0, 1 - absD)
    }

    static func iconScale(distance: CGFloat) -> CGFloat {
        1.0 + (activeIconScale - 1.0) * activeCloseness(distance: distance)
    }

    /// Shortest circular swap direction (`+1` forward, `-1` backward).
    static func transitionDirection(from oldMode: SavvyAIMode, to newMode: SavvyAIMode) -> CGFloat {
        let d = wrappedDistance(itemIndex: newMode.index, wheelOffset: CGFloat(oldMode.index))
        return d < 0 ? -1 : 1
    }
}

/// 120Hz `Animatable` concave right-edge liquid-morph ear shape for Ask Savvy's mode rail.
/// Uses ONE unified 7-segment cubic Bézier contour so SwiftUI smoothly interpolates every
/// vertex and control point between:
/// - `progress == 0`: flush zero-width hairline merged invisibly into the right screen bezel
/// - `progress == 1`: `58pt` wide dark pill with `27pt` continuous left corners and `24pt` top &
///   bottom concave outer bezel fillets melting organically into the right screen edge.
nonisolated struct RightEdgeMorphingEarShape: Shape {
    var progress: CGFloat
    var cornerRadius: CGFloat = 27
    var topFillet: CGFloat = 24
    var bottomFillet: CGFloat = 24

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// Calm critically-damped liquid pour (`ζ ≈ 0.93`).
    static var openSpring: Animation {
        .interpolatingSpring(mass: 0.72, stiffness: 250, damping: 25)
    }

    /// Crisp critically-damped retraction flush into the right bezel (`ζ ≈ 1.01`).
    static var closeSpring: Animation {
        .interpolatingSpring(mass: 0.62, stiffness: 290, damping: 27)
    }

    /// Continuous wheel detent settle spring.
    static var wheelSnapSpring: Animation {
        .interpolatingSpring(mass: 0.65, stiffness: 320, damping: 28)
    }

    static func transitionAnimation(expanding: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.16)
        }
        return expanding ? openSpring : closeSpring
    }

    private struct CubicSegment {
        var p0: CGPoint
        var c1: CGPoint
        var c2: CGPoint
        var p3: CGPoint

        static func lerp(_ a: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        static func line(_ a: CGPoint, _ b: CGPoint) -> CubicSegment {
            CubicSegment(p0: a, c1: lerp(a, b, t: 1.0 / 3.0), c2: lerp(a, b, t: 2.0 / 3.0), p3: b)
        }

        static func quad(_ p0: CGPoint, control c: CGPoint, to p2: CGPoint) -> CubicSegment {
            let c1 = CGPoint(x: p0.x + (2.0 / 3.0) * (c.x - p0.x), y: p0.y + (2.0 / 3.0) * (c.y - p0.y))
            let c2 = CGPoint(x: p2.x + (2.0 / 3.0) * (c.x - p2.x), y: p2.y + (2.0 / 3.0) * (c.y - p2.y))
            return CubicSegment(p0: p0, c1: c1, c2: c2, p3: p2)
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.size.width > 1, rect.size.height > 1,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              progress.isFinite else { return Path() }

        let safeTopFillet = topFillet.isFinite ? max(0, topFillet) : 0
        let safeBottomFillet = bottomFillet.isFinite ? max(0, bottomFillet) : 0
        let safeCornerRadius = cornerRadius.isFinite ? max(0, cornerRadius) : 0
        let tfY = min(safeTopFillet, rect.height * 0.24)
        let bfY = min(safeBottomFillet, rect.height * 0.24)
        let r = min(safeCornerRadius, rect.width * 0.50, rect.height * 0.45)
        let tfX = min(safeTopFillet, max(0, rect.width - r))
        let bfX = min(safeBottomFillet, max(0, rect.width - r))
        let k: CGFloat = 0.58

        // Collapsed state (`progress == 0`): flush hairline on `rect.maxX` with monotonic y.
        let cHalfH = rect.height * 0.24
        let cTop = rect.midY - cHalfH
        let cBot = rect.midY + cHalfH
        let cSpan = cBot - cTop
        let cExt = rect.height * 0.08
        let rightX = rect.maxX

        let startSegs: [CubicSegment] = [
            .line(CGPoint(x: rightX, y: cTop - cExt), CGPoint(x: rightX, y: cTop)),
            .line(CGPoint(x: rightX, y: cTop), CGPoint(x: rightX, y: cTop + cSpan * 0.12)),
            .line(CGPoint(x: rightX, y: cTop + cSpan * 0.12), CGPoint(x: rightX, y: cTop + cSpan * 0.28)),
            .line(CGPoint(x: rightX, y: cTop + cSpan * 0.28), CGPoint(x: rightX, y: cBot - cSpan * 0.28)),
            .line(CGPoint(x: rightX, y: cBot - cSpan * 0.28), CGPoint(x: rightX, y: cBot - cSpan * 0.12)),
            .line(CGPoint(x: rightX, y: cBot - cSpan * 0.12), CGPoint(x: rightX, y: cBot)),
            .line(CGPoint(x: rightX, y: cBot), CGPoint(x: rightX, y: cBot + cExt))
        ]

        // Expanded state (`progress == 1`): 58pt dark ear with 27pt left radii & 24pt concave outer fillets.
        let endSegs: [CubicSegment] = [
            // 1. Top outer concave bezel fillet melting into the right screen edge
            .quad(
                CGPoint(x: rightX, y: rect.minY - tfY),
                control: CGPoint(x: rightX, y: rect.minY),
                to: CGPoint(x: rightX - tfX, y: rect.minY)
            ),
            // 2. Top horizontal bridge
            .line(
                CGPoint(x: rightX - tfX, y: rect.minY),
                CGPoint(x: rect.minX + r, y: rect.minY)
            ),
            // 3. Top-left continuous superellipse corner
            CubicSegment(
                p0: CGPoint(x: rect.minX + r, y: rect.minY),
                c1: CGPoint(x: rect.minX + r * (1.0 - k), y: rect.minY),
                c2: CGPoint(x: rect.minX, y: rect.minY + r * (1.0 - k)),
                p3: CGPoint(x: rect.minX, y: rect.minY + r)
            ),
            // 4. Clean left vertical wall
            .line(
                CGPoint(x: rect.minX, y: rect.minY + r),
                CGPoint(x: rect.minX, y: rect.maxY - r)
            ),
            // 5. Bottom-left continuous superellipse corner
            CubicSegment(
                p0: CGPoint(x: rect.minX, y: rect.maxY - r),
                c1: CGPoint(x: rect.minX, y: rect.maxY - r * (1.0 - k)),
                c2: CGPoint(x: rect.minX + r * (1.0 - k), y: rect.maxY),
                p3: CGPoint(x: rect.minX + r, y: rect.maxY)
            ),
            // 6. Bottom horizontal bridge
            .line(
                CGPoint(x: rect.minX + r, y: rect.maxY),
                CGPoint(x: rightX - bfX, y: rect.maxY)
            ),
            // 7. Bottom outer concave bezel fillet melting back into the right screen edge
            .quad(
                CGPoint(x: rightX - bfX, y: rect.maxY),
                control: CGPoint(x: rightX, y: rect.maxY),
                to: CGPoint(x: rightX, y: rect.maxY + bfY)
            )
        ]

        let clamped = min(max(progress, 0), 1)
        let overshoot = max(0, min(progress - 1, 0.08))

        func morphPoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            var x = a.x + (b.x - a.x) * clamped
            let y = a.y + (b.y - a.y) * clamped
            if overshoot > 0 {
                let normalizedLeft = max(0, (rightX - b.x) / rect.width)
                x -= overshoot * 5.0 * normalizedLeft
            }
            return CGPoint(x: x, y: y)
        }

        var p = Path()
        p.move(to: morphPoint(startSegs[0].p0, endSegs[0].p0))
        for i in 0..<startSegs.count {
            let s = startSegs[i]
            let e = endSegs[i]
            p.addCurve(
                to: morphPoint(s.p3, e.p3),
                control1: morphPoint(s.c1, e.c1),
                control2: morphPoint(s.c2, e.c2)
            )
        }
        p.closeSubpath()
        return p
    }
}

struct SavvyAISky: View {
    static let starFrameInterval: TimeInterval = 1.0 / 60.0

    private struct StarSpec {
        let nx: Double
        let ny: Double
        let phase: Double
        let isFlare: Bool
    }

    private static let starSpecs: [StarSpec] = (0..<46).map { (i: Int) -> StarSpec in
        let nx = Double((i * 83 + 13) % 101) / 101.0
        let ny = Double((i * 47 + 5) % 89) / 110.0
        return StarSpec(nx: nx, ny: ny, phase: Double(i), isFlare: i.isMultiple(of: 5))
    }

    let mode: SavvyAIMode
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var crossfadeOverlay: (id: UUID, mode: SavvyAIMode)?
    @State private var crossfadeTask: Task<Void, Never>?

    static func gradient(for skyMode: SavvyAIMode) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: skyMode.tint.opacity(0.56), location: 0),
            .init(color: skyMode.tint, location: 0.32),
            .init(color: skyMode.tint.opacity(0.86), location: 0.54),
            .init(color: .white, location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        GeometryReader { bounds in
            let height = compact ? min(bounds.size.height, 230) : bounds.size.height * 0.58
            ZStack {
                Self.gradient(for: mode)
                if let overlay = crossfadeOverlay {
                    SavvyAISkyCrossfadeOverlay(mode: overlay.mode)
                        .id(overlay.id)
                }
                TimelineView(.animation(minimumInterval: Self.starFrameInterval, paused: reduceMotion || phase != .active)) { clock in
                    let time = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        let w = size.width
                        let h = size.height
                        let t = time * 1.7
                        for star in Self.starSpecs {
                            let wave = sin(t + star.phase)
                            let radius = (star.isFlare ? 2.9 : 1.1) + wave * 0.5
                            context.opacity = 0.55 + wave * 0.4
                            let rect = CGRect(x: star.nx * w, y: star.ny * h + wave * 4, width: radius, height: radius)
                            context.fill(Path(ellipseIn: rect), with: .color(.white))
                            if star.isFlare {
                                context.fill(Path(ellipseIn: rect.insetBy(dx: -radius, dy: radius * 0.32)), with: .color(.white))
                                context.fill(Path(ellipseIn: rect.insetBy(dx: radius * 0.32, dy: -radius)), with: .color(.white))
                            }
                        }
                    }
                }
            }
            .frame(height: height)
            .animation(reduceMotion ? nil : .smooth(duration: 0.55), value: compact)
        }
        .background(.white)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: mode) { oldMode, _ in
            crossfadeTask?.cancel()
            guard !reduceMotion else {
                crossfadeOverlay = nil
                return
            }
            let overlayID = UUID()
            crossfadeOverlay = (id: overlayID, mode: oldMode)
            crossfadeTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, crossfadeOverlay?.id == overlayID else { return }
                crossfadeOverlay = nil
            }
        }
        .onDisappear {
            crossfadeTask?.cancel()
            crossfadeTask = nil
            crossfadeOverlay = nil
        }
    }
}

private struct SavvyAISkyCrossfadeOverlay: View {
    let mode: SavvyAIMode
    @State private var fadedOut = false

    var body: some View {
        SavvyAISky.gradient(for: mode)
            .opacity(fadedOut ? 0 : 1)
            .onAppear {
                withAnimation(.easeOut(duration: 0.42)) {
                    fadedOut = true
                }
            }
    }
}

private struct SavvyMascotBounceKeyframe {
    var offsetY: CGFloat = 0
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var rotation: Double = 0
}

private struct SavvyMascotSwapKeyframe {
    var offsetY: CGFloat = 0
    var scale: CGFloat = 1
    var opacity: Double = 1
}

private struct SavvyLeavingMascotOverlay: View {
    let mode: SavvyAIMode
    let diameter: CGFloat
    let direction: CGFloat
    @State private var exited = false

    var body: some View {
        SavvyAIWelcome.mascotSilhouette(
            for: mode,
            diameter: diameter,
            mood: .listening,
            hideAccessories: false,
            reduceMotion: false
        )
        .offset(y: exited ? -direction * diameter * 0.30 : 0)
        .scaleEffect(exited ? 0.58 : 1.0)
        .opacity(exited ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 0.26)) {
                exited = true
            }
        }
    }
}

/// 120Hz `Animatable` circular mode wheel item whose `animatableData` IS continuous `wheelOffset`.
/// Interpolating `wheelOffset` frame-by-frame ensures every tap and multi-step flick wraps
/// invisibly across the `±2.0` back seam (`opacity == 0`) instead of linearly interpolating
/// leaf `.offset(y:)` backwards through the wheel center.
nonisolated struct SavvyAIModeWheelItem: View, Animatable {
    let item: SavvyAIMode
    var wheelOffset: CGFloat
    let isSelected: Bool
    let onSelect: @MainActor () -> Void

    var animatableData: CGFloat {
        get { wheelOffset }
        set { wheelOffset = newValue }
    }

    @MainActor
    var body: some View {
        let distance = SavvyAIModeWheelPhysics.wrappedDistance(itemIndex: item.index, wheelOffset: wheelOffset)
        let closeness = SavvyAIModeWheelPhysics.activeCloseness(distance: distance)
        let itemOpacity = SavvyAIModeWheelPhysics.itemOpacity(distance: distance)
        let iconScale = SavvyAIModeWheelPhysics.iconScale(distance: distance)
        let isCentered = abs(distance) < 0.5
        let isInteractive = abs(distance) <= SavvyAIModeWheelPhysics.hitTestableMaxDistance

        Button {
            onSelect()
        } label: {
            VStack(spacing: 5 + 4 * closeness) {
                SavvyAIAvatarFace(size: 21, expression: .rest)
                    .padding(3)
                    .background(item.tint, in: Circle())
                    .overlay {
                        Circle()
                            .stroke(.white.opacity(0.42 * closeness), lineWidth: 2.5)
                            .padding(-1.5)
                    }
                    .shadow(color: item.tint.opacity(0.45 * closeness), radius: 6 * closeness)
                    .scaleEffect(iconScale)
                Text(item.rawValue)
                    .font(.system(size: 10, weight: isCentered ? .semibold : .medium))
                    .tracking(isCentered ? 0 : -0.1)
            }
            .frame(width: SavvyAIModeWheelPhysics.earWidth, height: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(itemOpacity)
        .offset(y: distance * SavvyAIModeWheelPhysics.itemSpacing)
        .allowsHitTesting(isInteractive)
        .accessibilityHidden(!isInteractive)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("live.searchAI.mode." + item.rawValue)
    }
}

struct SavvyAIWelcome: View {
    static let closeRetractDuration: Duration = .milliseconds(150)

    @Binding var mode: SavvyAIMode
    let prompt: String
    let namespace: Namespace.ID
    let onAsk: () -> Void
    let onClose: () -> Void
    let onHistory: (() -> Void)?
    var isComposerFocused: Bool = false
    var isRailPresented: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.scenePhase) private var phase

    @State private var floating = false
    @State private var hasAppeared = false

    // Continuous 4-item circular wheel state
    @State private var wheelOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0
    @State private var lastDetentOffset: CGFloat = 0
    @State private var isDraggingWheel = false
    @State private var stableEarScale: CGFloat = 1
    @State private var stableEarCenterY: CGFloat?

    // Collision-free mascot mode swap + joyful squash-and-stretch bounce state
    @State private var lastAnimatedMode: SavvyAIMode?
    @State private var leavingSnapshot: (id: UUID, mode: SavvyAIMode, direction: CGFloat)?
    @State private var swapTrigger = 0
    @State private var swapDirection: CGFloat = 1
    @State private var bounceTrigger = 0
    @State private var isJoyful = false
    @State private var appearTask: Task<Void, Never>?
    @State private var mascotSwapTask: Task<Void, Never>?
    @State private var joyfulTask: Task<Void, Never>?

    private var effectiveRailVisible: Bool {
        hasAppeared && isRailPresented && !isComposerFocused
    }

    private var activeMascotMood: SavvyCompanionMood {
        if isJoyful { return .happy }
        if isComposerFocused { return .typing }
        return .listening
    }

    private static func clampedEarScale(for height: CGFloat) -> CGFloat {
        min(1, max(0.76, (height - 80) / 300))
    }

    private static func resolvedEarCenterY(for height: CGFloat, earScale: CGFloat) -> CGFloat {
        min(
            height * 0.70,
            max(height * 0.56, height - (SavvyAIModeWheelPhysics.earHeight * earScale) * 0.5 - 36)
        )
    }

    var body: some View {
        GeometryReader { bounds in
            let height = bounds.size.height
            let diameter = min(156, max(64, height * 0.235))
            let liveEarScale = Self.clampedEarScale(for: height)
            let earScale = isComposerFocused ? stableEarScale : liveEarScale
            let liveEarCenterY = Self.resolvedEarCenterY(for: height, earScale: earScale)
            let earCenterY = isComposerFocused ? (stableEarCenterY ?? liveEarCenterY) : liveEarCenterY
            let greetingCenterY = min(height * 0.751, liveEarCenterY + 18)

            ZStack(alignment: .top) {
                HStack {
                    Button(action: onClose) {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(language.localized(english: "Close", traditionalChinese: "關閉", simplifiedChinese: "关闭", japanese: "閉じる", korean: "닫기"))
                    .accessibilityIdentifier("live.searchAI.close")
                    Spacer()
                    if let onHistory {
                        Button(action: onHistory) {
                            Image(systemName: "clock.arrow.circlepath").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(language.localized(english: "History", traditionalChinese: "歷史對話", simplifiedChinese: "历史对话", japanese: "履歴", korean: "기록"))
                        .accessibilityIdentifier("live.searchAI.history")
                    }
                }
                .font(.headline)
                .padding(16)

                // Stable outer anchor for `matchedGeometryEffect` — never duplicated during mode swaps.
                mascotStage(diameter: diameter)
                    .modifier(SavvyAIAnchor(space: reduceMotion ? nil : namespace))
                    .position(x: bounds.size.width / 2, y: height * (isComposerFocused ? 0.315 : 0.29))
                    .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: isComposerFocused)

                ScrollView {
                    Button(action: onAsk) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.localized(english: "Where to?", traditionalChinese: "今天想去哪？", simplifiedChinese: "今天想去哪？",
                                japanese: "どこに行く？", korean: "어디로 갈까요?"))
                                .font(.largeTitle.bold()).tracking(-1).multilineTextAlignment(.leading)
                            Text(prompt)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .id(prompt)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .asymmetric(
                                            insertion: .offset(y: 9).combined(with: .opacity),
                                            removal: .offset(y: -6).combined(with: .opacity)
                                        )
                                )
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: prompt)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live.searchAI.modePrompt")
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center)
                .padding(.leading, 22)
                .padding(.trailing, effectiveRailVisible ? SavvyAIModeWheelPhysics.earWidth + 16 : 22)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: effectiveRailVisible)
                .frame(height: min(252, height * 0.48))
                .position(x: bounds.size.width / 2, y: greetingCenterY)

                rightEdgeModeEar
                    .scaleEffect(earScale, anchor: .trailing)
                    .position(
                        x: bounds.size.width - (SavvyAIModeWheelPhysics.earWidth * 0.5),
                        y: earCenterY
                    )
                    .onChange(of: height, initial: true) { _, newHeight in
                        if !isComposerFocused {
                            let scale = Self.clampedEarScale(for: newHeight)
                            stableEarScale = scale
                            stableEarCenterY = Self.resolvedEarCenterY(for: newHeight, earScale: scale)
                        }
                    }
            }
        }
        .foregroundStyle(EditsPalette.ink)
        .onChange(of: effectiveRailVisible) { _, visible in
            if !visible {
                isDraggingWheel = false
                let settled = CGFloat(mode.index)
                wheelOffset = settled
                dragStartOffset = settled
                lastDetentOffset = settled
            }
        }
        .onAppear {
            wheelOffset = CGFloat(mode.index)
            dragStartOffset = wheelOffset
            lastDetentOffset = wheelOffset
            lastAnimatedMode = mode
            appearTask?.cancel()
            if reduceMotion {
                hasAppeared = true
            } else {
                appearTask = Task { @MainActor in
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    hasAppeared = true
                }
            }
        }
        .onDisappear {
            appearTask?.cancel()
            appearTask = nil
            mascotSwapTask?.cancel()
            mascotSwapTask = nil
            joyfulTask?.cancel()
            joyfulTask = nil
            leavingSnapshot = nil
            isJoyful = false
            isDraggingWheel = false
            hasAppeared = false
        }
        .onChange(of: mode) { oldMode, newMode in
            guard lastAnimatedMode != newMode else { return }
            lastAnimatedMode = newMode
            let direction = SavvyAIModeWheelPhysics.transitionDirection(from: oldMode, to: newMode)
            triggerMascotSwap(from: oldMode, to: newMode, direction: direction)
            if !isDraggingWheel {
                let target = SavvyAIModeWheelPhysics.shortestOffsetTarget(from: wheelOffset, to: newMode.index)
                withAnimation(reduceMotion ? nil : RightEdgeMorphingEarShape.wheelSnapSpring) {
                    wheelOffset = target
                }
            }
        }
        .task(id: !reduceMotion && phase == .active) {
            guard !reduceMotion, phase == .active else { floating = false; return }
            withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { floating = true }
        }
    }

    @ViewBuilder
    private func mascotStage(diameter: CGFloat) -> some View {
        ZStack {
            if let leaving = leavingSnapshot {
                SavvyLeavingMascotOverlay(
                    mode: leaving.mode,
                    diameter: diameter,
                    direction: leaving.direction
                )
                .id(leaving.id)
            }

            Button {
                triggerMascotBounce()
            } label: {
                Self.mascotSilhouette(
                    for: mode,
                    diameter: diameter,
                    mood: activeMascotMood,
                    hideAccessories: isJoyful,
                    reduceMotion: reduceMotion
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Savvy AI")
            .accessibilityIdentifier("live.searchAI.companion")
            .keyframeAnimator(
                initialValue: SavvyMascotSwapKeyframe(),
                trigger: swapTrigger
            ) { content, frame in
                content
                    .offset(y: frame.offsetY)
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.offsetY) {
                    MoveKeyframe(swapDirection * diameter * 0.40)
                    CubicKeyframe(-swapDirection * diameter * 0.03, duration: 0.30)
                    SpringKeyframe(0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.42)
                    CubicKeyframe(1.03, duration: 0.30)
                    SpringKeyframe(1.0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0)
                    LinearKeyframe(1.0, duration: 0.16)
                    LinearKeyframe(1.0, duration: 0.32)
                }
            }
            .keyframeAnimator(
                initialValue: SavvyMascotBounceKeyframe(),
                trigger: bounceTrigger
            ) { content, frame in
                content
                    .scaleEffect(x: frame.scaleX, y: frame.scaleY)
                    .rotationEffect(.degrees(frame.rotation))
                    .offset(y: frame.offsetY)
            } keyframes: { _ in
                KeyframeTrack(\.offsetY) {
                    CubicKeyframe(diameter * 0.04, duration: 0.10)
                    CubicKeyframe(-diameter * 0.08, duration: 0.16)
                    SpringKeyframe(0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
                KeyframeTrack(\.scaleX) {
                    CubicKeyframe(1.05, duration: 0.10)
                    CubicKeyframe(0.97, duration: 0.16)
                    SpringKeyframe(1.0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
                KeyframeTrack(\.scaleY) {
                    CubicKeyframe(0.94, duration: 0.10)
                    CubicKeyframe(1.04, duration: 0.16)
                    SpringKeyframe(1.0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
                KeyframeTrack(\.rotation) {
                    CubicKeyframe(0, duration: 0.10)
                    CubicKeyframe(-3, duration: 0.16)
                    SpringKeyframe(0, duration: 0.18, spring: .smooth(duration: 0.18))
                }
            }
            .rotationEffect(.degrees(isComposerFocused && !reduceMotion ? 3.5 : 0))
            .offset(y: isComposerFocused && !reduceMotion ? 8 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.92), value: isComposerFocused)
        }
        .offset(y: floating ? -6 : 4)
    }

    static func mascotSilhouette(
        for targetMode: SavvyAIMode,
        diameter: CGFloat,
        mood: SavvyCompanionMood,
        hideAccessories: Bool,
        reduceMotion: Bool
    ) -> some View {
        SavvyAIAvatar(size: diameter, mood: mood, interactive: false)
            .overlay {
                Circle().strokeBorder(.white.opacity(0.23), lineWidth: 2)
                    .overlay(alignment: .topTrailing) {
                        if targetMode == .date {
                            Image(systemName: "heart.fill")
                                .font(.title)
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(15))
                                .opacity(hideAccessories ? 0 : 1)
                        }
                    }
                    .overlay {
                        if targetMode == .planner {
                            HStack(spacing: 0) {
                                Circle().strokeBorder(lineWidth: diameter * 0.024)
                                Rectangle().frame(width: diameter * 0.07, height: diameter * 0.024)
                                Circle().strokeBorder(lineWidth: diameter * 0.024)
                            }
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: diameter * 0.77)
                            .opacity(hideAccessories ? 0 : 1)
                        } else if targetMode == .foodie {
                            UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20)
                                .fill(Color(hex: "FFB183"))
                                .frame(width: diameter * 0.19, height: diameter * 0.09)
                                .overlay(alignment: .top) { Rectangle().fill(.white).frame(height: diameter * 0.026) }
                                .offset(y: diameter * 0.245)
                                .opacity(hideAccessories ? 0 : 1)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hideAccessories)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.15), radius: 14, y: 10)
    }

    private var rightEdgeModeEar: some View {
        let earProgress: CGFloat = effectiveRailVisible ? 1 : 0
        let earShape = RightEdgeMorphingEarShape(
            progress: earProgress,
            cornerRadius: 27,
            topFillet: 24,
            bottomFillet: 24
        )
        let shapeAnimation = RightEdgeMorphingEarShape.transitionAnimation(
            expanding: effectiveRailVisible,
            reduceMotion: reduceMotion
        )
        let contentAnimation: Animation = {
            if reduceMotion {
                return .easeInOut(duration: effectiveRailVisible ? 0.16 : 0.11)
            }
            return effectiveRailVisible
                ? RightEdgeMorphingEarShape.openSpring.delay(0.03)
                : .easeOut(duration: 0.11)
        }()

        return ZStack {
            ForEach(SavvyAIMode.allCases) { item in
                SavvyAIModeWheelItem(
                    item: item,
                    wheelOffset: wheelOffset,
                    isSelected: mode == item,
                    onSelect: { selectMode(item) }
                )
            }
        }
        .foregroundStyle(.white)
        .frame(width: SavvyAIModeWheelPhysics.earWidth, height: SavvyAIModeWheelPhysics.earHeight)
        .opacity(effectiveRailVisible ? 1 : 0)
        .offset(x: effectiveRailVisible || reduceMotion ? 0 : 12)
        .blur(radius: effectiveRailVisible || reduceMotion ? 0 : 5)
        .animation(contentAnimation, value: effectiveRailVisible)
        // Clip ONLY interior items to the pill body + morphing ear mask so outer concave fillets stay unclipped!
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 27, bottomLeadingRadius: 27))
        .mask(earShape)
        .background {
            earShape
                .fill(Color.black)
                .shadow(
                    color: .black.opacity(effectiveRailVisible ? 0.18 : 0),
                    radius: effectiveRailVisible ? 12 : 2,
                    x: -3,
                    y: 4
                )
                .allowsHitTesting(false)
        }
        .animation(shapeAnimation, value: effectiveRailVisible)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    if !isDraggingWheel {
                        isDraggingWheel = true
                        dragStartOffset = wheelOffset
                        lastDetentOffset = wheelOffset
                    }
                    let liveOffset = dragStartOffset - value.translation.height / SavvyAIModeWheelPhysics.itemSpacing
                    wheelOffset = liveOffset
                    let nearest = SavvyAIModeWheelPhysics.nearestMode(for: liveOffset)
                    if nearest != mode {
                        let direction: CGFloat = liveOffset >= lastDetentOffset ? 1 : -1
                        lastDetentOffset = liveOffset
                        SaveHaptics.select()
                        commitModeChange(to: nearest, direction: direction)
                    }
                }
                .onEnded { value in
                    let start = isDraggingWheel ? dragStartOffset : wheelOffset
                    isDraggingWheel = false
                    let snapped = SavvyAIModeWheelPhysics.projectedSnapOffset(
                        dragStartOffset: start,
                        translationHeight: value.translation.height,
                        predictedEndTranslationHeight: value.predictedEndTranslation.height
                    )
                    let targetMode = SavvyAIModeWheelPhysics.nearestMode(for: snapped)
                    if targetMode != mode {
                        let direction: CGFloat = snapped >= wheelOffset ? 1 : -1
                        SaveHaptics.select()
                        commitModeChange(to: targetMode, direction: direction)
                    }
                    lastDetentOffset = snapped
                    withAnimation(reduceMotion ? nil : RightEdgeMorphingEarShape.wheelSnapSpring) {
                        wheelOffset = snapped
                    }
                }
        )
        .allowsHitTesting(effectiveRailVisible)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!effectiveRailVisible)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                selectMode(mode.shifted(1))
            case .decrement:
                selectMode(mode.shifted(-1))
            @unknown default:
                break
            }
        }
    }

    private func selectMode(_ next: SavvyAIMode) {
        guard next != mode else {
            triggerMascotBounce()
            return
        }
        SaveHaptics.select()
        let targetOffset = SavvyAIModeWheelPhysics.shortestOffsetTarget(from: wheelOffset, to: next.index)
        let direction: CGFloat = targetOffset >= wheelOffset ? 1 : -1
        lastDetentOffset = targetOffset
        commitModeChange(to: next, direction: direction)
        withAnimation(reduceMotion ? nil : RightEdgeMorphingEarShape.wheelSnapSpring) {
            wheelOffset = targetOffset
        }
    }

    private func commitModeChange(to next: SavvyAIMode, direction: CGFloat) {
        let previous = mode
        lastAnimatedMode = next
        mode = next
        triggerMascotSwap(from: previous, to: next, direction: direction)
    }

    private func triggerMascotSwap(from oldMode: SavvyAIMode, to newMode: SavvyAIMode, direction: CGFloat) {
        guard oldMode != newMode else { return }
        mascotSwapTask?.cancel()
        joyfulTask?.cancel()
        isJoyful = false

        guard !reduceMotion else {
            leavingSnapshot = nil
            return
        }

        let normalizedDirection: CGFloat = direction >= 0 ? 1 : -1
        let swapID = UUID()
        leavingSnapshot = (id: swapID, mode: oldMode, direction: normalizedDirection)
        swapDirection = normalizedDirection
        swapTrigger += 1

        mascotSwapTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, leavingSnapshot?.id == swapID else { return }
            leavingSnapshot = nil
        }
    }

    private func triggerMascotBounce() {
        SaveHaptics.tap()
        joyfulTask?.cancel()
        isJoyful = true
        if !reduceMotion {
            bounceTrigger += 1
        }
        joyfulTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            isJoyful = false
        }
    }
}

struct SavvyAIAnchor: ViewModifier {
    let space: Namespace.ID?

    @ViewBuilder func body(content: Content) -> some View {
        if let space {
            content.matchedGeometryEffect(id: "assistant", in: space)
        } else {
            content
        }
    }
}

struct SavvyAIPhotoFan: View {
    let places: [Place]
    let onOpen: (Place) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        HStack(spacing: -16) {
            ForEach(Array(places.prefix(3).enumerated()), id: \.element.id) { index, place in
                Button { onOpen(place) } label: {
                    LiveSavedPlaceCover(place: place)
                        .frame(width: 94, height: 118)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place.name)
                .rotationEffect(.degrees(Double(index - 1) * 5))
                .zIndex(index == 1 ? 1 : 0)
                .scaleEffect(x: 1, y: revealed || reduceMotion ? 1 : 0.04, anchor: .bottom)
                .opacity(revealed || reduceMotion ? 1 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.92).delay(Double(index) * 0.12), value: revealed)
            }
        }
        .padding(8)
        .onAppear { revealed = true }
    }
}

struct SavvyAIDayRoute: Identifiable {
    let id = UUID()
    let places: [Place]

    static func matches(_ turn: LiveUnifiedSearchChatTurn, in saved: [UUID: Place]) -> [Place] {
        guard turn.role == .assistant, !turn.isError, !turn.isDailyAILimitReached else { return [] }
        var seen = Set<UUID>()
        return turn.matchedPlaceIDs.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return saved[id]
        }
    }

    var stops: [TripPlanPersistableStop] {
        places.enumerated().map { index, place in
            TripPlanPersistableStop(placeID: place.id, placeName: place.name, day: 1, orderIndex: index,
                                    startTime: nil, duration: nil, note: nil)
        }
    }
}

struct SavvyAITripReview: View {
    let route: SavvyAIDayRoute
    let mode: SavvyAIMode
    @ObservedObject var store: TripPackStore
    let canSave: ([UUID]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saved: Trip?
    @State private var saving = false
    @State private var failed = false
    @State private var showDetails = false

    private var name: String {
        guard let first = route.places.first, let last = route.places.last else { return "Savvy" }
        return String(first.name.prefix(24)) + " → " + String(last.name.prefix(24))
    }

    var body: some View {
        let title = language.localized(english: "Day trip", traditionalChinese: "一日行程", simplifiedChinese: "一日行程", japanese: "日帰りプラン", korean: "당일 코스")
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).background(.white.opacity(0.5), in: Circle())
                }
                .accessibilityLabel(language.localized(english: "Close", traditionalChinese: "關閉", simplifiedChinese: "关闭", japanese: "閉じる", korean: "닫기"))
                .disabled(saving)
            }
            SavvyAIAvatar(size: 122, mood: saving ? .thinking : saved == nil ? .listening : .happy)
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: saved != nil && !reduceMotion) { face, lift in
                    face.offset(y: lift)
                } keyframes: { _ in
                    CubicKeyframe(-18, duration: 0.18)
                    SpringKeyframe(0, duration: 0.24, spring: .smooth(duration: 0.24))
                }
                .offset(y: saving && !reduceMotion ? 24 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.92), value: saving)
            if saving {
                ProgressView().padding(.top, 54)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        if saved != nil {
                            Image(systemName: "checkmark.circle.fill").font(.largeTitle)
                            Text(language.localized(english: "Trip saved", traditionalChinese: "行程已儲存", simplifiedChinese: "行程已保存", japanese: "プランを保存しました", korean: "일정을 저장했어요"))
                                .font(.largeTitle.bold())
                        } else {
                            Text(title).font(.largeTitle.bold())
                            Text(language.localized(english: "Only these saved places will be added, in this order. Other suggestions are excluded.",
                                traditionalChinese: "只會依序加入下列已收藏地點，不含其他推薦。",
                                simplifiedChinese: "只会依次加入下列已收藏地点，不含其他推荐。",
                                japanese: "下の保存済みスポットだけをこの順番で追加します。", korean: "아래 저장된 장소만 이 순서대로 추가합니다."))
                                .font(.subheadline)
                        }
                        if saved == nil || showDetails {
                            ForEach(Array(route.places.enumerated()), id: \.element.id) { i, place in
                                HStack {
                                    Text(String(i + 1)).monospacedDigit()
                                    LiveSavedPlaceCover(place: place)
                                        .frame(width: 50, height: 50).clipShape(.rect(cornerRadius: 12))
                                    Text(place.name).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            Text(name).font(.headline)
                            Label(String(route.places.count), systemImage: "mappin.and.ellipse")
                                .font(.title.bold()).contentTransition(.numericText())
                        }
                        if failed {
                            Text(language.localized(english: "Couldn’t save. Check your places and try again.", traditionalChinese: "儲存失敗，請確認地點後重試。", simplifiedChinese: "保存失败，请确认地点后重试。", japanese: "保存できません。場所を確認してください。", korean: "저장하지 못했어요. 장소를 확인하세요."))
                                .foregroundStyle(Color.saveError)
                        }
                    }
                    .padding(.vertical)
                }
                HStack {
                    if saved == nil {
                        Button { save() } label: {
                            Text(language.localized(english: "Save trip", traditionalChinese: "儲存行程", simplifiedChinese: "保存行程", japanese: "旅行を保存", korean: "일정 저장"))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(mode.tint.opacity(0.8), in: Capsule())
                        }
                        .disabled(store.isSaving || store.isLoading)
                        .accessibilityIdentifier("live.searchAI.saveTrip")
                    } else if !showDetails {
                        Button { showDetails = true } label: {
                            Text(language.localized(english: "View trip", traditionalChinese: "查看行程", simplifiedChinese: "查看行程", japanese: "プランを見る", korean: "일정 보기"))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(mode.tint.opacity(0.8), in: Capsule())
                        }
                    }
                    Button { dismiss() } label: {
                        Text(language.localized(english: "Back to chat", traditionalChinese: "回到對話", simplifiedChinese: "回到对话", japanese: "チャットに戻る", korean: "채팅으로 돌아가기"))
                            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 46)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                }
                .font(.subheadline.bold())
            }
        }
        .padding(20)
        .foregroundStyle(EditsPalette.ink)
        .background(SavvyAISky(mode: mode, compact: false))
        .interactiveDismissDisabled(saving)
        .animation(reduceMotion ? nil : .smooth(duration: 0.34), value: saving)
    }

    private func save() {
        guard !saving, saved == nil, !store.isLoading, !store.isSaving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            let ids = route.places.map(\.id)
            guard canSave(ids) else { failed = true; return }
            let result = await store.createTrip(fromPlanNamed: name, city: "", stops: route.stops)
            guard canSave(ids) else { dismiss(); return }
            saved = result
            failed = result == nil
        }
    }
}

struct SavvyAITrips: View {
    @ObservedObject var store: TripPackStore
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let title = language.localized(english: "My trips", traditionalChinese: "我的行程", simplifiedChinese: "我的行程", japanese: "旅行プラン", korean: "내 일정")
        NavigationStack {
            List(store.trips) { trip in
                NavigationLink(trip.name) {
                    List(trip.places) { stop in
                        Text(stop.placeName)
                    }.navigationTitle(trip.name)
                }
            }
            .overlay {
                if store.isLoading { ProgressView() }
                else if let message = store.errorMessage, store.trips.isEmpty {
                    ContentUnavailableView(title, systemImage: "exclamationmark.triangle", description: Text(message))
                } else if store.trips.isEmpty {
                    ContentUnavailableView(title, systemImage: "bookmark", description: Text(language.localized(
                        english: "No trips to show.", traditionalChinese: "目前沒有可顯示的行程。", simplifiedChinese: "目前没有可显示的行程。",
                        japanese: "表示できるプランはありません。", korean: "표시할 일정이 없어요.")))
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
    }
}
#endif
