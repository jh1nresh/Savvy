#if SAVVY_MAIN_APP
#if canImport(Darwin)
import Darwin
#endif
import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum LiveCityFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case taipei
    case shanghai
    case beijing

    var id: String { rawValue }

    func displayName(language: AppLanguage) -> String {
        switch self {
        case .all:
            return language.localized(
                english: "All cities",
                traditionalChinese: "全部城市",
                simplifiedChinese: "全部城市",
                japanese: "すべての都市",
                korean: "모든 도시"
            )
        case .taipei:
            return language.localized(
                english: "Taipei",
                traditionalChinese: "台北",
                simplifiedChinese: "台北",
                japanese: "台北",
                korean: "타이베이"
            )
        case .shanghai:
            return language.localized(
                english: "Shanghai",
                traditionalChinese: "上海",
                simplifiedChinese: "上海",
                japanese: "上海",
                korean: "상하이"
            )
        case .beijing:
            return language.localized(
                english: "Beijing",
                traditionalChinese: "北京",
                simplifiedChinese: "北京",
                japanese: "北京",
                korean: "베이징"
            )
        }
    }

    func pillTitle(language: AppLanguage) -> String {
        switch self {
        case .all:
            return language.localized(
                english: "City",
                traditionalChinese: "城市",
                simplifiedChinese: "城市",
                japanese: "都市",
                korean: "도시"
            )
        default:
            return displayName(language: language)
        }
    }

    var defaultRegion: MKCoordinateRegion? {
        switch self {
        case .all:
            nil
        case .taipei:
            MKCoordinateRegion(center: .init(latitude: 25.04, longitude: 121.54),
                               span: .init(latitudeDelta: 0.07, longitudeDelta: 0.07))
        case .shanghai:
            MKCoordinateRegion(center: .init(latitude: 31.2304, longitude: 121.4737),
                               span: .init(latitudeDelta: 0.08, longitudeDelta: 0.08))
        case .beijing:
            MKCoordinateRegion(center: .init(latitude: 39.9042, longitude: 116.4074),
                               span: .init(latitudeDelta: 0.09, longitudeDelta: 0.09))
        }
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard CLLocationCoordinate2DIsValid(coordinate),
              coordinate.latitude.isFinite, coordinate.longitude.isFinite,
              !(abs(coordinate.latitude) < 0.0001 && abs(coordinate.longitude) < 0.0001) else { return false }
        switch self {
        case .all:
            return true
        case .taipei:
            return (24.82...25.32).contains(coordinate.latitude)
                && (121.30...121.85).contains(coordinate.longitude)
        case .shanghai:
            return (30.68...31.88).contains(coordinate.latitude)
                && (120.85...122.15).contains(coordinate.longitude)
        case .beijing:
            return (39.42...41.08).contains(coordinate.latitude)
                && (115.40...117.52).contains(coordinate.longitude)
        }
    }

    static func detect(address: String, coordinate: CLLocationCoordinate2D?) -> LiveCityFilter? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let normalized = trimmed.replacingOccurrences(of: "臺", with: "台")
            let lower = normalized.lowercased()
            if normalized.contains("上海") || lower.contains("shanghai") {
                return .shanghai
            }
            if normalized.contains("北京") || lower.contains("beijing") || lower.contains("peking") {
                return .beijing
            }
            if normalized.contains("台北") || normalized.contains("新北") || normalized.contains("基隆")
                || lower.contains("taipei") || lower.contains("keelung") {
                return .taipei
            }
            if let resolved = SaveAddressLocality.resolve(trimmed) {
                if resolved.metroKey == "taipei"
                    || resolved.metroKey == "newTaipei"
                    || resolved.metroKey == "keelung"
                    || resolved.cityID.hasPrefix("taipei")
                    || resolved.cityID.hasPrefix("new taipei") {
                    return .taipei
                }
                if resolved.cityID.hasPrefix("shanghai") || resolved.label.contains("上海") {
                    return .shanghai
                }
                if resolved.cityID.hasPrefix("beijing") || resolved.label.contains("北京") {
                    return .beijing
                }
            }
        }
        if let coordinate {
            for candidate in [LiveCityFilter.taipei, .shanghai, .beijing] where candidate.contains(coordinate) {
                return candidate
            }
        }
        return nil
    }

    func matches(address: String, coordinate: CLLocationCoordinate2D?) -> Bool {
        if self == .all { return true }
        return Self.detect(address: address, coordinate: coordinate) == self
    }

    func matches(place: Place) -> Bool {
        let coord: CLLocationCoordinate2D? = place.hasValidCoordinate ? place.coordinate : nil
        return matches(address: place.address, coordinate: coord)
    }
}

/// Pure Edits Monochrome Light design tokens (`#FFFFFF` canvas, `#F2F2F5` cards, `#111111` ink).
/// Locked to Light values so white capsules never invert to white-on-white on dark-mode devices.
enum EditsPalette {
    static let canvas = Color.white
    static let card = Color(hex: "F2F2F5")
    static let tile = Color(hex: "F3F3F6")
    static let searchField = Color(hex: "F2F2F5")
    static let activePill = Color(hex: "EBEBEF")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let hairline = Color(hex: "E5E5EA")
    static let accent = Color(hex: "FF4D6D")
}

/// Silent, text-free, spinner-free 2-column Edits Monochrome Light skeleton grid
/// matching `editsPhotoGrid` (`3:4` aspect ratio, `16pt` corner radius, `10pt` gutter).
/// Honors `accessibilityReduceMotion` strictly with a static placeholder state.
struct LiveSavedSkeletonGrid: View {
    var isAccessibilitySize: Bool = false
    var accessibilityText: String = "Loading saved places"
    var cardCount: Int = 6
    var debugOpacity: Double? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    private var activeOpacity: Double {
        if let debugOpacity { return debugOpacity }
        if reduceMotion { return 1.0 }
        return isPulsing ? 0.58 : 1.0
    }

    var body: some View {
        let columns = isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(0..<cardCount, id: \.self) { index in
                    skeletonCard(index: index)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .opacity(activeOpacity)
        .onAppear {
            guard debugOpacity == nil, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("live.saved.loading")
    }

    private func skeletonCard(index: Int) -> some View {
        let primaryFraction: CGFloat = index.isMultiple(of: 2) ? 0.64 : 0.56
        let secondaryFraction: CGFloat = index.isMultiple(of: 2) ? 0.38 : 0.44

        return Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .background(EditsPalette.card)
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(EditsPalette.hairline)
                    .frame(width: 24, height: 24)
                    .padding(8)
            }
            .overlay(alignment: .bottomLeading) {
                GeometryReader { proxy in
                    VStack(alignment: .leading, spacing: 6) {
                        Spacer(minLength: 0)
                        Capsule()
                            .fill(EditsPalette.hairline)
                            .frame(width: max(48, (proxy.size.width - 20) * primaryFraction), height: 11)
                        Capsule()
                            .fill(EditsPalette.hairline.opacity(0.8))
                            .frame(width: max(32, (proxy.size.width - 20) * secondaryFraction), height: 9)
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(EditsPalette.hairline.opacity(0.75), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

@MainActor
/// Saved Tab (`收藏`) visual presentation mode, persisted via `@AppStorage("savvy.saved.viewMode")`.
/// Trimmed to 2 editorial modes (`畫廊` / `卡片`), with safe persistence migration for legacy stored values.
enum LiveSavedViewMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case gallery
    case cards

    static let storageKey = "savvy.saved.viewMode"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .gallery: return "square.grid.2x2"
        case .cards: return "rectangle.stack"
        }
    }

    var selectedIconName: String {
        switch self {
        case .gallery: return "square.grid.2x2.fill"
        case .cards: return "rectangle.stack.fill"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .gallery:
            return language.localized(
                english: "Gallery",
                traditionalChinese: "畫廊",
                simplifiedChinese: "画廊",
                japanese: "ギャラリー",
                korean: "갤러리"
            )
        case .cards:
            return language.localized(
                english: "Cards",
                traditionalChinese: "卡片",
                simplifiedChinese: "卡片",
                japanese: "カード",
                korean: "카드"
            )
        }
    }

    var accessibilityIdentifier: String {
        "live.saved.viewMode.\(rawValue)"
    }

    static func resolved(from raw: String) -> LiveSavedViewMode {
        switch raw {
        case "cards", "rolodex":
            return .cards
        case "gallery", "bytes":
            return .gallery
        default:
            return LiveSavedViewMode(rawValue: raw) ?? .gallery
        }
    }
}

/// Five Elo card arrangements rendered on one persistent GPU-transform canvas.
enum LiveSavedCardArrangement: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case stacked
    case cascade
    case carousel3D
    case collage
    case list

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .stacked: "square.stack"
        case .cascade: "rectangle.stack"
        case .carousel3D: "square.3.layers.3d"
        case .collage: "sparkles.rectangle.stack"
        case .list: "rectangle.grid.1x2"
        }
    }

    var usesNativeScroll: Bool {
        self == .cascade || self == .list
    }

    var showsScrubber: Bool {
        self == .cascade || self == .list || self == .carousel3D
    }

    var accessibilityIdentifier: String {
        self == .list ? "live.saved.cards.layout" : "live.saved.cards.arrangement.\(rawValue)"
    }
}

/// Selection belongs to the filtered collection. Changing a view never writes a place.
struct LiveSavedCardDeckState: Equatable, Sendable {
    var focused: UUID?
    var arrangement: LiveSavedCardArrangement = .cascade

    var spread: Bool {
        get { arrangement == .list }
        set { arrangement = newValue ? .list : .cascade }
    }

    mutating func reconcile(_ ids: [UUID]) {
        reconcile(ids, preferredIndex: nil)
    }

    /// Reconciles focus after deletion/filtering; when the focused card disappears and a prior index
    /// is known, preserves local context by focusing `min(preferredIndex, ids.count - 1)`.
    mutating func reconcile(_ ids: [UUID], preferredIndex: Int?) {
        if let focused, ids.contains(focused) { return }
        guard !ids.isEmpty else {
            focused = nil
            return
        }
        if let preferredIndex {
            let clamped = Swift.min(Swift.max(0, preferredIndex), ids.count - 1)
            focused = ids[clamped]
        } else {
            focused = ids.first
        }
    }

    func wouldOpenOnTap(_ id: UUID) -> Bool {
        arrangement == .list || id == focused
    }

    /// A partially covered or background card focuses first; an already-open card opens detail.
    mutating func tap(_ id: UUID) -> Bool {
        let open = wouldOpenOnTap(id)
        focused = id
        return open
    }
}

/// Pure GPU-transform descriptor for one card on the Elo persistent canvas.
struct LiveSavedCardTransform: Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat
    let rotationZ: Double
    let rotationY: Double
    let opacity: Double
    let dimOpacity: Double
    let zIndex: Double
    let shadowRadius: CGFloat
    let shadowY: CGFloat
    let shadowOpacity: Double
    let isInteractive: Bool

    var isFinite: Bool {
        x.isFinite && y.isFinite && scale.isFinite && scale > 0
            && rotationZ.isFinite && rotationY.isFinite
            && opacity.isFinite && dimOpacity.isFinite && zIndex.isFinite
            && shadowRadius.isFinite && shadowY.isFinite && shadowOpacity.isFinite
    }
}

/// Pure, deterministic continuous layout math for all 5 Elo card arrangements.
enum LiveSavedCardLayoutMath {
    static let defaultCascadeLip: CGFloat = 78
    static let listSpacing: CGFloat = 14
    static let topPadding: CGFloat = 12
    static let bottomPadding: CGFloat = 128
    static let fanCommitThreshold: CGFloat = 0.34
    static let carouselDragPitch: CGFloat = 138

    static func finite(_ value: CGFloat, fallback: CGFloat = 0) -> CGFloat {
        value.isFinite ? value : fallback
    }

    static func finite(_ value: Double, fallback: Double = 0) -> Double {
        value.isFinite ? value : fallback
    }

    static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        let v = finite(value, fallback: lower)
        let lo = finite(lower, fallback: 0)
        let hi = max(lo, finite(upper, fallback: lo))
        return Swift.min(hi, Swift.max(lo, v))
    }

    /// Fixed editorial postcard geometry shared across all 5 arrangements (zero height mutation).
    static func cardSize(containerWidth: CGFloat) -> CGSize {
        let safeContainer = max(64, finite(containerWidth, fallback: 360))
        let width = max(1, min(540, safeContainer - 32))
        let height = max(196, (width * 0.615).rounded())
        return CGSize(width: width, height: height)
    }

    /// Bounded rendering window around `activeIndex` so 100-200+ saved places stay locked at 120Hz.
    static func visibleWindow(count: Int, activeIndex: Int, leading: Int = 10, trailing: Int = 14) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let clampedActive = Swift.min(Swift.max(0, activeIndex), count - 1)
        let safeLeading = Swift.max(0, leading)
        let safeTrailing = Swift.max(0, trailing)
        let lower = Swift.max(0, clampedActive - safeLeading)
        let upper = Swift.min(count, clampedActive + safeTrailing + 1)
        return lower..<upper
    }

    /// Mounted indices for `arrangement`, preserving wrapped peeking cards in `.stacked` even at `count >= 16`.
    static func visibleIndices(
        arrangement: LiveSavedCardArrangement,
        count: Int,
        activeIndex: Int,
        leading: Int = 10,
        trailing: Int = 14
    ) -> [Int] {
        guard count > 0 else { return [] }
        let base = visibleWindow(count: count, activeIndex: activeIndex, leading: leading, trailing: trailing)
        guard arrangement == .stacked, count > 1 else {
            return Array(base)
        }
        let clampedActive = Swift.min(Swift.max(0, activeIndex), count - 1)
        var included = Set(base)
        for delta in [-1, 1, 2, 3] {
            let wrapped = ((clampedActive + delta) % count + count) % count
            included.insert(wrapped)
        }
        return included.sorted()
    }

    /// Picks the anchor card when switching arrangements so on-screen cards stay mounted and morph in place.
    static func transitionFocusIndex(
        from current: LiveSavedCardArrangement,
        focusedIndex: Int,
        carouselPosition: CGFloat,
        scrollWindowAnchor: Int,
        count: Int
    ) -> Int {
        guard count > 0 else { return 0 }
        let maxIdx = count - 1
        let safeFocus = Swift.min(Swift.max(0, focusedIndex), maxIdx)
        if current == .carousel3D {
            let rounded = Int(finite(carouselPosition, fallback: CGFloat(safeFocus)).rounded())
            return Swift.min(Swift.max(0, rounded), maxIdx)
        }
        if current.usesNativeScroll {
            let safeAnchor = Swift.min(Swift.max(0, scrollWindowAnchor), maxIdx)
            if abs(safeFocus - safeAnchor) > 3 {
                return safeAnchor
            }
        }
        return safeFocus
    }

    /// Smooth asymptotic rubber-band resistance for overscroll and carousel endpoints.
    static func rubberBand(_ overshoot: CGFloat, limit: CGFloat) -> CGFloat {
        let d = Swift.max(0, finite(overshoot, fallback: 0))
        let c = Swift.max(0.001, finite(limit, fallback: 0.45))
        return (c * d) / (c + d)
    }

    /// Clamped velocity-coupled elastic breathing amplitude for `.cascade` and `.list`.
    static func elasticBreath(velocityY: CGFloat, arrangement: LiveSavedCardArrangement) -> CGFloat {
        let v = abs(finite(velocityY, fallback: 0))
        let normalized = Swift.min(1, v / 1400)
        switch arrangement {
        case .cascade: return normalized * 14
        case .list: return normalized * 10
        case .stacked, .carousel3D, .collage: return 0
        }
    }

    /// Center-anchored elastic spacing offset so cards breathe around the user's thumb without diverging.
    static func elasticDeltaY(index: Int, anchorIndex: CGFloat, breath: CGFloat) -> CGFloat {
        let safeBreath = clamp(breath, min: 0, max: 20)
        guard safeBreath > 0.01 else { return 0 }
        let rel = clamp(CGFloat(index) - finite(anchorIndex, fallback: 0), min: -8, max: 8)
        return rel * safeBreath
    }

    static func cascadeRevealShift(cardHeight: CGFloat, lip: CGFloat) -> CGFloat {
        Swift.max(0, finite(cardHeight, fallback: 220) - Swift.max(44, finite(lip, fallback: defaultCascadeLip)) + 14)
    }

    static func cascadeCardY(index: Int, focusedIndex: Int, count: Int, cardHeight: CGFloat, lip: CGFloat) -> CGFloat {
        let safeIndex = Swift.max(0, index)
        let safeLip = Swift.max(44, finite(lip, fallback: defaultCascadeLip))
        let base = topPadding + CGFloat(safeIndex) * safeLip
        if count > 1 && focusedIndex >= 0 && focusedIndex < count - 1 && safeIndex > focusedIndex {
            return base + cascadeRevealShift(cardHeight: cardHeight, lip: safeLip)
        }
        return base
    }

    static func listCardY(index: Int, cardHeight: CGFloat, spacing: CGFloat = listSpacing) -> CGFloat {
        let safeIndex = Swift.max(0, index)
        let step = Swift.max(120, finite(cardHeight, fallback: 220)) + Swift.max(0, finite(spacing, fallback: listSpacing))
        return topPadding + CGFloat(safeIndex) * step
    }

    static func contentHeight(
        arrangement: LiveSavedCardArrangement,
        count: Int,
        cardHeight: CGFloat,
        lip: CGFloat,
        focusedIndex: Int,
        viewportHeight: CGFloat,
        minRetainedHeight: CGFloat = 0
    ) -> CGFloat {
        let safeViewport = Swift.max(240, finite(viewportHeight, fallback: 600))
        let safeCardH = Swift.max(196, finite(cardHeight, fallback: 220))
        let safeLip = Swift.max(44, finite(lip, fallback: defaultCascadeLip))
        let safeRetained = Swift.max(safeViewport, finite(minRetainedHeight, fallback: safeViewport))
        guard count > 1 else { return safeViewport }
        switch arrangement {
        case .cascade:
            let lastY = cascadeCardY(index: count - 1, focusedIndex: focusedIndex, count: count, cardHeight: safeCardH, lip: safeLip)
            return Swift.max(safeViewport, lastY + safeCardH + bottomPadding)
        case .list:
            let lastY = listCardY(index: count - 1, cardHeight: safeCardH)
            return Swift.max(safeViewport, lastY + safeCardH + bottomPadding)
        case .stacked, .carousel3D, .collage:
            return safeRetained
        }
    }

    static func anchorIndex(
        arrangement: LiveSavedCardArrangement,
        scrollOffsetY: CGFloat,
        viewportHeight: CGFloat,
        cardHeight: CGFloat,
        lip: CGFloat,
        focusedIndex: Int,
        count: Int
    ) -> CGFloat {
        guard count > 1 else { return 0 }
        let safeScroll = Swift.max(0, finite(scrollOffsetY, fallback: 0))
        let safeViewport = Swift.max(240, finite(viewportHeight, fallback: 600))
        let probeY = safeScroll + safeViewport * 0.36
        let safeCardH = Swift.max(196, finite(cardHeight, fallback: 220))
        let safeLip = Swift.max(44, finite(lip, fallback: defaultCascadeLip))
        switch arrangement {
        case .cascade:
            let focusY = cascadeCardY(index: Swift.min(Swift.max(0, focusedIndex), count - 1),
                                      focusedIndex: focusedIndex, count: count, cardHeight: safeCardH, lip: safeLip)
            let reveal = (focusedIndex >= 0 && focusedIndex < count - 1) ? cascadeRevealShift(cardHeight: safeCardH, lip: safeLip) : 0
            let adjusted = probeY > focusY + safeLip ? Swift.max(focusY, probeY - reveal) : probeY
            let raw = (adjusted - topPadding) / safeLip
            return clamp(raw, min: 0, max: CGFloat(count - 1))
        case .list:
            let step = safeCardH + listSpacing
            let raw = (probeY - topPadding) / Swift.max(1, step)
            return clamp(raw, min: 0, max: CGFloat(count - 1))
        case .stacked, .carousel3D, .collage:
            return clamp(CGFloat(focusedIndex), min: 0, max: CGFloat(count - 1))
        }
    }

    static func targetScrollOffset(
        arrangement: LiveSavedCardArrangement,
        targetIndex: Int,
        focusedIndex: Int,
        count: Int,
        cardHeight: CGFloat,
        lip: CGFloat,
        viewportHeight: CGFloat
    ) -> CGFloat {
        guard count > 1, arrangement.usesNativeScroll else { return 0 }
        let safeTarget = Swift.min(Swift.max(0, targetIndex), count - 1)
        let safeFocus = Swift.min(Swift.max(0, focusedIndex), count - 1)
        let safeViewport = Swift.max(240, finite(viewportHeight, fallback: 600))
        let safeCardH = Swift.max(196, finite(cardHeight, fallback: 220))
        let safeLip = Swift.max(44, finite(lip, fallback: defaultCascadeLip))
        let total = contentHeight(arrangement: arrangement, count: count, cardHeight: safeCardH,
                                  lip: safeLip, focusedIndex: safeFocus, viewportHeight: safeViewport)
        let maxScroll = Swift.max(0, total - safeViewport)
        let cardY: CGFloat = arrangement == .list
            ? listCardY(index: safeTarget, cardHeight: safeCardH)
            : cascadeCardY(index: safeTarget, focusedIndex: safeFocus, count: count, cardHeight: safeCardH, lip: safeLip)
        let desired = cardY - Swift.max(topPadding, safeViewport * 0.22)
        return clamp(desired, min: 0, max: maxScroll)
    }

    static func projectedCarouselTarget(currentPosition: CGFloat, velocityCards: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let pos = finite(currentPosition, fallback: 0)
        let momentum = clamp(finite(velocityCards, fallback: 0) * 0.65, min: -4, max: 4)
        let projected = clamp(pos + momentum, min: 0, max: CGFloat(count - 1))
        return Swift.min(count - 1, Swift.max(0, Int(projected.rounded())))
    }

    /// Deterministic SplitMix64 hash in `[0, 1]` for organic, flicker-free collage placement.
    static func deterministicUnit(index: Int, salt: UInt64) -> Double {
        var z = UInt64(bitPattern: Int64(index)) &+ salt &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }

    static func transform(
        arrangement: LiveSavedCardArrangement,
        index: Int,
        count: Int,
        focusedIndex: Int,
        continuousPosition: CGFloat,
        containerSize: CGSize,
        cardSize: CGSize,
        lip: CGFloat = defaultCascadeLip,
        scrollOffsetY: CGFloat = 0,
        elasticBreath: CGFloat = 0,
        fanProgress: CGFloat = 0,
        stackDragOffset: CGSize = .zero
    ) -> LiveSavedCardTransform {
        guard count > 0 else {
            return LiveSavedCardTransform(
                x: 0, y: 0, scale: 1, rotationZ: 0, rotationY: 0,
                opacity: 0, dimOpacity: 0, zIndex: 0,
                shadowRadius: 0, shadowY: 0, shadowOpacity: 0, isInteractive: false
            )
        }
        let safeIndex = Swift.min(Swift.max(0, index), count - 1)
        let safeFocus = Swift.min(Swift.max(0, focusedIndex), count - 1)
        let safeWidth = Swift.max(64, finite(containerSize.width, fallback: 360))
        let safeHeight = Swift.max(240, finite(containerSize.height, fallback: 600))
        let safeCardW = Swift.max(1, finite(cardSize.width, fallback: 328))
        let safeCardH = Swift.max(196, finite(cardSize.height, fallback: 220))
        let safeLip = Swift.max(44, finite(lip, fallback: defaultCascadeLip))
        let safeScrollY = Swift.max(0, finite(scrollOffsetY, fallback: 0))
        let viewportCenterCardTop = safeScrollY + Swift.max(24, (safeHeight - safeCardH) * 0.40)

        switch arrangement {
        case .stacked:
            let stacked = stackedTransform(
                index: safeIndex,
                count: count,
                focusedIndex: safeFocus,
                centerTopY: viewportCenterCardTop,
                stackDragOffset: stackDragOffset
            )
            let clampedFan = clamp(fanProgress, min: 0, max: 1)
            guard clampedFan > 0.001 else { return stacked }
            let previewAnchorY = safeScrollY + topPadding
            let relSlot = safeIndex - safeFocus
            let cascadePreviewY = previewAnchorY + CGFloat(relSlot) * safeLip
                + (relSlot > 0 ? cascadeRevealShift(cardHeight: safeCardH, lip: safeLip) : 0)
            let cascadeTarget = LiveSavedCardTransform(
                x: 0,
                y: cascadePreviewY,
                scale: 1,
                rotationZ: 0,
                rotationY: 0,
                opacity: relSlot >= -1 && relSlot <= 8 ? 1 : 0,
                dimOpacity: 0,
                zIndex: Double(safeIndex + 1),
                shadowRadius: 10,
                shadowY: 4,
                shadowOpacity: 0.16,
                isInteractive: true
            )
            return interpolate(from: stacked, to: cascadeTarget, t: clampedFan)

        case .cascade:
            let baseY = cascadeCardY(index: safeIndex, focusedIndex: safeFocus, count: count, cardHeight: safeCardH, lip: safeLip)
            let anchor = anchorIndex(arrangement: .cascade, scrollOffsetY: safeScrollY, viewportHeight: safeHeight,
                                     cardHeight: safeCardH, lip: safeLip, focusedIndex: safeFocus, count: count)
            let elastic = elasticDeltaY(index: safeIndex, anchorIndex: anchor, breath: elasticBreath)
            let isFocused = safeIndex == safeFocus
            return LiveSavedCardTransform(
                x: 0,
                y: baseY + elastic,
                scale: 1,
                rotationZ: 0,
                rotationY: 0,
                opacity: 1,
                dimOpacity: isFocused || safeIndex == count - 1 ? 0 : 0.04,
                zIndex: Double(safeIndex + 1),
                shadowRadius: isFocused ? 16 : 8,
                shadowY: isFocused ? 6 : -2,
                shadowOpacity: isFocused ? 0.22 : 0.14,
                isInteractive: true
            )

        case .carousel3D:
            let safePos = clamp(continuousPosition, min: -0.6, max: CGFloat(count - 1) + 0.6)
            let d = CGFloat(safeIndex) - safePos
            let ad = abs(d)
            let x: CGFloat = d < 0 ? d * 42 : d * 36
            let y: CGFloat = viewportCenterCardTop + (d < 0 ? d * 88 : d * 82)
            let rotationY: Double = d < 0
                ? Swift.max(-46.0, Double(d) * 24.0)
                : Swift.min(42.0, Double(d) * 22.0)
            let scale: CGFloat = d < 0
                ? Swift.max(0.72, 1.0 + d * 0.08)
                : Swift.max(0.74, 1.0 - d * 0.075)
            let opacity: Double = ad >= 3.2 ? 0 : Swift.max(0, 1.0 - pow(Double(ad) / 3.2, 1.8))
            let dimOpacity = Swift.min(0.24, Double(ad) * 0.07)
            let focusWeight = Swift.max(0, 1.0 - Double(ad))
            return LiveSavedCardTransform(
                x: x,
                y: y,
                scale: scale,
                rotationZ: 0,
                rotationY: rotationY,
                opacity: opacity,
                dimOpacity: dimOpacity,
                zIndex: 100.0 - Double(ad) * 10.0,
                shadowRadius: CGFloat(8.0 + focusWeight * 16.0),
                shadowY: CGFloat(4.0 + focusWeight * 10.0),
                shadowOpacity: 0.10 + focusWeight * 0.16,
                isInteractive: opacity > 0.15
            )

        case .collage:
            if safeIndex == safeFocus {
                return LiveSavedCardTransform(
                    x: 0,
                    y: viewportCenterCardTop - 12,
                    scale: 1,
                    rotationZ: 0,
                    rotationY: 0,
                    opacity: 1,
                    dimOpacity: 0,
                    zIndex: 200,
                    shadowRadius: 24,
                    shadowY: 14,
                    shadowOpacity: 0.28,
                    isInteractive: true
                )
            }
            let dist = abs(safeIndex - safeFocus)
            let goldenAngle = 2.399963229728653
            let angle = Double(safeIndex) * goldenAngle + 0.55
            let u1 = deterministicUnit(index: safeIndex, salt: 0xA1B2C3D4)
            let u2 = deterministicUnit(index: safeIndex, salt: 0x5E6F7A8B)
            let radial = 0.54 + 0.46 * sqrt(Double((safeIndex % 9) + 1) / 9.0)
            let maxX = Swift.max(44, (safeWidth - safeCardW * 0.72) * 0.5 + safeCardW * 0.22)
            let maxY = Swift.max(96, (safeHeight - safeCardH * 0.74) * 0.42)
            let x = CGFloat(cos(angle) * radial) * maxX
            let y = viewportCenterCardTop + CGFloat(sin(angle) * radial) * maxY
            let rotationZ = (u1 * 2.0 - 1.0) * 16.0
            let scale = CGFloat(0.72 + u2 * 0.10)
            let opacity: Double = dist <= 8 ? 1.0 : (dist >= 12 ? 0.0 : Double(12 - dist) / 4.0)
            return LiveSavedCardTransform(
                x: x,
                y: y,
                scale: scale,
                rotationZ: rotationZ,
                rotationY: 0,
                opacity: opacity,
                dimOpacity: 0.10,
                zIndex: 50.0 + Double(Swift.max(0, 12 - dist)),
                shadowRadius: 10,
                shadowY: 6,
                shadowOpacity: 0.16,
                isInteractive: opacity > 0.15
            )

        case .list:
            let baseY = listCardY(index: safeIndex, cardHeight: safeCardH)
            let anchor = anchorIndex(arrangement: .list, scrollOffsetY: safeScrollY, viewportHeight: safeHeight,
                                     cardHeight: safeCardH, lip: safeLip, focusedIndex: safeFocus, count: count)
            let elastic = elasticDeltaY(index: safeIndex, anchorIndex: anchor, breath: elasticBreath)
            return LiveSavedCardTransform(
                x: 0,
                y: baseY + elastic,
                scale: 1,
                rotationZ: 0,
                rotationY: 0,
                opacity: 1,
                dimOpacity: 0,
                zIndex: Double(safeIndex + 1),
                shadowRadius: 12,
                shadowY: 5,
                shadowOpacity: 0.16,
                isInteractive: true
            )
        }
    }

    private static func stackedTransform(
        index: Int,
        count: Int,
        focusedIndex: Int,
        centerTopY: CGFloat,
        stackDragOffset: CGSize
    ) -> LiveSavedCardTransform {
        let slot = (index - focusedIndex + count) % count
        let dragX = finite(stackDragOffset.width, fallback: 0)
        let dragY = finite(stackDragOffset.height, fallback: 0)
        let dragProgress = clamp(hypot(dragX, dragY) / 140, min: 0, max: 1)

        if slot == 0 {
            let tilt = clamp(dragX * 0.035, min: -12, max: 12)
            return LiveSavedCardTransform(
                x: dragX,
                y: centerTopY + dragY,
                scale: 1.0,
                rotationZ: Double(tilt),
                rotationY: 0,
                opacity: 1.0,
                dimOpacity: 0,
                zIndex: 100,
                shadowRadius: 20,
                shadowY: 11,
                shadowOpacity: 0.24,
                isInteractive: true
            )
        }

        let effectiveDepth = Swift.max(0, CGFloat(slot) - dragProgress * 0.85)
        let peekY: CGFloat = -(12.0 * effectiveDepth - 0.5 * effectiveDepth * Swift.max(0, effectiveDepth - 1))
        let scale = Swift.max(0.82, 1.0 - effectiveDepth * 0.045)
        let dim = Swift.min(0.28, Double(effectiveDepth) * 0.08)
        let visible = slot <= 3
        return LiveSavedCardTransform(
            x: 0,
            y: centerTopY + peekY,
            scale: scale,
            rotationZ: 0,
            rotationY: 0,
            opacity: visible ? 1.0 : 0.0,
            dimOpacity: dim,
            zIndex: 100.0 - Double(slot),
            shadowRadius: Swift.max(4, 14 - CGFloat(slot) * 3),
            shadowY: Swift.max(1, 5 - CGFloat(slot)),
            shadowOpacity: Swift.max(0.05, 0.16 - Double(slot) * 0.03),
            isInteractive: false
        )
    }

    private static func interpolate(from a: LiveSavedCardTransform, to b: LiveSavedCardTransform, t rawT: CGFloat) -> LiveSavedCardTransform {
        let t = clamp(rawT, min: 0, max: 1)
        let td = Double(t)
        return LiveSavedCardTransform(
            x: a.x + (b.x - a.x) * t,
            y: a.y + (b.y - a.y) * t,
            scale: a.scale + (b.scale - a.scale) * t,
            rotationZ: a.rotationZ + (b.rotationZ - a.rotationZ) * td,
            rotationY: a.rotationY + (b.rotationY - a.rotationY) * td,
            opacity: a.opacity + (b.opacity - a.opacity) * td,
            dimOpacity: a.dimOpacity + (b.dimOpacity - a.dimOpacity) * td,
            zIndex: t < 0.5 ? a.zIndex : b.zIndex,
            shadowRadius: a.shadowRadius + (b.shadowRadius - a.shadowRadius) * t,
            shadowY: a.shadowY + (b.shadowY - a.shadowY) * t,
            shadowOpacity: a.shadowOpacity + (b.shadowOpacity - a.shadowOpacity) * td,
            isInteractive: b.isInteractive
        )
    }
}

private struct EloScrollCommand: Equatable {
    let id = UUID()
    let targetY: CGFloat
    let animated: Bool
}

@MainActor
private final class EloScrollTracker {
    var offsetY: CGFloat = 0
}

private struct EloScrollContainer<Content: View>: View {
    let isScrollEnabled: Bool
    let scrollCommand: EloScrollCommand?
    let onScrollMetrics: (_ offsetY: CGFloat, _ velocityY: CGFloat, _ isIdle: Bool) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 18.0, *) {
            EloModernScrollView(
                isScrollEnabled: isScrollEnabled,
                scrollCommand: scrollCommand,
                onScrollMetrics: onScrollMetrics,
                content: content
            )
        } else {
            EloLegacyScrollView(
                isScrollEnabled: isScrollEnabled,
                scrollCommand: scrollCommand,
                onScrollMetrics: onScrollMetrics,
                content: content
            )
        }
    }
}

@available(iOS 18.0, *)
private struct EloModernScrollView<Content: View>: View {
    let isScrollEnabled: Bool
    let scrollCommand: EloScrollCommand?
    let onScrollMetrics: (_ offsetY: CGFloat, _ velocityY: CGFloat, _ isIdle: Bool) -> Void
    @ViewBuilder let content: () -> Content

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var lastOffsetY: CGFloat = 0
    @State private var lastTimestamp: TimeInterval = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
        }
        .scrollPosition($scrollPosition)
        .scrollDisabled(!isScrollEnabled)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, newPhase in
            if newPhase == .idle {
                onScrollMetrics(lastOffsetY, 0, true)
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, newOffset in
            let safeOffset = LiveSavedCardLayoutMath.finite(newOffset, fallback: 0)
            let now = CACurrentMediaTime()
            let dt = lastTimestamp > 0 ? now - lastTimestamp : 0
            let velocity: CGFloat = dt > 0.001 && dt < 0.25 ? (safeOffset - lastOffsetY) / CGFloat(dt) : 0
            lastOffsetY = safeOffset
            lastTimestamp = now
            onScrollMetrics(safeOffset, velocity, false)
        }
        .onChange(of: scrollCommand) { _, command in
            guard let command else { return }
            let target = Swift.max(0, LiveSavedCardLayoutMath.finite(command.targetY, fallback: 0))
            if command.animated {
                withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
                    scrollPosition.scrollTo(y: target)
                }
            } else {
                scrollPosition.scrollTo(y: target)
            }
        }
    }
}

private struct EloLegacyScrollView<Content: View>: View {
    let isScrollEnabled: Bool
    let scrollCommand: EloScrollCommand?
    let onScrollMetrics: (_ offsetY: CGFloat, _ velocityY: CGFloat, _ isIdle: Bool) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
                .background {
                    EloLegacyScrollBridge(scrollCommand: scrollCommand, onScrollMetrics: onScrollMetrics)
                }
        }
        .scrollDisabled(!isScrollEnabled)
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct EloLegacyScrollBridge: UIViewRepresentable {
    let scrollCommand: EloScrollCommand?
    let onScrollMetrics: (_ offsetY: CGFloat, _ velocityY: CGFloat, _ isIdle: Bool) -> Void

    func makeUIView(context: Context) -> BridgeView { BridgeView() }

    func updateUIView(_ view: BridgeView, context: Context) {
        view.onScrollMetrics = onScrollMetrics
        view.connectIfNeeded()
        if let command = scrollCommand, view.lastCommandID != command.id {
            view.lastCommandID = command.id
            view.scrollTo(y: command.targetY, animated: command.animated)
        }
    }

    static func dismantleUIView(_ view: BridgeView, coordinator: ()) {
        view.disconnect()
    }

    final class BridgeView: UIView {
        var onScrollMetrics: ((CGFloat, CGFloat, Bool) -> Void)?
        var lastCommandID: UUID?
        private weak var scrollView: UIScrollView?
        private var offsetObs: NSKeyValueObservation?
        private var lastOffset: CGFloat = 0
        private var lastTime: TimeInterval = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            connectIfNeeded()
        }

        func connectIfNeeded() {
            guard window != nil else { disconnect(); return }
            if scrollView != nil { return }
            var current = superview
            while let v = current, !(v is UIScrollView) { current = v.superview }
            guard let owner = current as? UIScrollView else { return }
            scrollView = owner
            offsetObs = owner.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let y = sv.contentOffset.y + sv.adjustedContentInset.top
                    let now = CACurrentMediaTime()
                    let dt = self.lastTime > 0 ? now - self.lastTime : 0
                    let vel: CGFloat = dt > 0.001 && dt < 0.25 ? (y - self.lastOffset) / CGFloat(dt) : 0
                    let idle = !sv.isDragging && !sv.isDecelerating
                    self.lastOffset = y
                    self.lastTime = now
                    self.onScrollMetrics?(y, idle ? 0 : vel, idle)
                }
            }
        }

        func scrollTo(y: CGFloat, animated: Bool) {
            guard let scrollView else { return }
            let target = Swift.max(-scrollView.adjustedContentInset.top, y - scrollView.adjustedContentInset.top)
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: animated)
        }

        func disconnect() {
            offsetObs?.invalidate()
            offsetObs = nil
            scrollView = nil
        }
    }
}

private struct EloCardPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.982 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

@MainActor
private struct LiveSavedPlaceCards: View {
    let entries: [LiveLibraryCollection.Entry]
    let onOpen: (Place) -> Void
    var onDeletePlace: ((Place) async throws -> Void)? = nil
    var onRefresh: (@MainActor () async -> Void)? = nil

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ScaledMetric(relativeTo: .headline) private var lip: CGFloat = LiveSavedCardLayoutMath.defaultCascadeLip

    @Namespace private var switcherNamespace
    @State private var deck = LiveSavedCardDeckState()
    @State private var lastFocusedIndex: Int = 0
    @State private var removal = LiveSavedGalleryRemovalState()
    @State private var disarmTask: Task<Void, Never>?

    // Continuous GPU-transform engine state (non-reactive tracker avoids 120Hz full-body invalidation)
    @State private var scrollTracker = EloScrollTracker()
    @State private var pinnedScrollY: CGFloat = 0
    @State private var scrollWindowAnchor: Int = 0
    @State private var elasticBreath: CGFloat = 0
    @State private var retainedContentHeight: CGFloat = 600
    @State private var scrollCommand: EloScrollCommand?

    // Direct-manipulation gesture state (.stacked, .carousel3D, .collage)
    @State private var carouselPosition: CGFloat = 0
    @State private var carouselDragStart: CGFloat?
    @State private var lastCarouselHapticIndex: Int = 0
    @State private var fanProgress: CGFloat = 0
    @State private var fanDidHaptic = false
    @State private var stackDragOffset: CGSize = .zero
    @State private var activeDragMode: ActiveDragMode = .none

    // Right-edge scrubber state
    @State private var isScrubbing = false
    @State private var scrubIndex: Int = 0

    private enum ActiveDragMode {
        case none
        case stackedFan
        case stackedCycle
        case carouselScrub
        case collageSwipe
    }

    private var useAccessibleList: Bool { typeSize.isAccessibilitySize || voiceOver || reduceMotion }
    private var morphSpring: Animation { .spring(response: 0.46, dampingFraction: 0.80) }
    private var collageSpring: Animation { .spring(response: 0.44, dampingFraction: 0.78) }
    private var carouselSnapSpring: Animation { .interpolatingSpring(stiffness: 280, damping: 26) }

    private var focusedIndex: Int {
        guard !entries.isEmpty else { return 0 }
        if let focused = deck.focused, let idx = entries.firstIndex(where: { $0.id == focused }) {
            return idx
        }
        return 0
    }

    var body: some View {
        Group {
            if useAccessibleList {
                accessibleListBody
            } else {
                eloCanvasBody
            }
        }
        .onChange(of: entries.map(\.id), initial: true) { _, ids in
            let lostFocus = deck.focused.map { !ids.contains($0) } ?? false
            let preferred = lostFocus ? lastFocusedIndex : nil
            if lostFocus && !reduceMotion {
                withAnimation(morphSpring) {
                    deck.reconcile(ids, preferredIndex: preferred)
                }
            } else {
                deck.reconcile(ids, preferredIndex: preferred)
            }
            scrollWindowAnchor = Swift.min(scrollWindowAnchor, Swift.max(0, ids.count - 1))
            if ids.count <= 1 {
                pinnedScrollY = 0
                scrollTracker.offsetY = 0
                retainedContentHeight = 0
                elasticBreath = 0
                scrollCommand = EloScrollCommand(targetY: 0, animated: false)
            }
            if let focused = deck.focused, let idx = ids.firstIndex(of: focused) {
                lastFocusedIndex = idx
                let target = CGFloat(idx)
                if abs(carouselPosition - target) > 0.01 {
                    if lostFocus && !reduceMotion {
                        withAnimation(morphSpring) { carouselPosition = target }
                    } else {
                        carouselPosition = target
                    }
                }
                lastCarouselHapticIndex = idx
            } else {
                lastFocusedIndex = 0
                carouselPosition = 0
                lastCarouselHapticIndex = 0
            }
        }
        .onChange(of: deck.focused) { _, _ in
            lastFocusedIndex = focusedIndex
        }
        .onDisappear {
            disarmTask?.cancel()
            disarmTask = nil
            removal.disarm()
        }
        .alert(
            copy(
                "Couldn’t remove this place right now. Please try again.",
                "暫時無法移除這個地點，請稍後再試。",
                "暂时无法移除该地点，请稍后再试。",
                "現在この場所を削除できませんでした。もう一度お試しください。",
                "지금은 이 장소를 삭제할 수 없어요. 다시 시도해 주세요."
            ),
            isPresented: $removal.removalFailed
        ) {}
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.saved.cards")
    }

    // MARK: - Safe Accessible / Reduce-Motion List Fallback

    private var accessibleListBody: some View {
        GeometryReader { space in
            let cardSize = LiveSavedCardLayoutMath.cardSize(containerWidth: space.size.width)
            SavedPullToRefreshHost(onRefresh: onRefresh) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: LiveSavedCardLayoutMath.listSpacing) {
                        ForEach(entries) { entry in
                            eloCardUnit(
                                entry: entry,
                                cardSize: cardSize,
                                isOpen: true,
                                dimOpacity: 0,
                                shadowRadius: 8,
                                shadowY: 3,
                                shadowOpacity: 0.14,
                                onCardTap: {
                                    SaveHaptics.tap()
                                    disarmRemoval()
                                    onOpen(entry.place)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    // MARK: - Persistent Single-Canvas Elo Card Engine

    private var eloCanvasBody: some View {
        GeometryReader { space in
            let cardSize = LiveSavedCardLayoutMath.cardSize(containerWidth: space.size.width)
            let headerHeight: CGFloat = entries.count > 1 ? 46 : 0
            let viewportHeight = Swift.max(260, space.size.height - headerHeight)
            let safeFocus = focusedIndex
            let contentHeight = LiveSavedCardLayoutMath.contentHeight(
                arrangement: deck.arrangement,
                count: entries.count,
                cardHeight: cardSize.height,
                lip: lip,
                focusedIndex: safeFocus,
                viewportHeight: viewportHeight,
                minRetainedHeight: Swift.max(retainedContentHeight, pinnedScrollY + viewportHeight)
            )
            let windowAnchor: Int = {
                switch deck.arrangement {
                case .stacked, .collage:
                    return safeFocus
                case .carousel3D:
                    return Swift.min(Swift.max(0, Int(carouselPosition.rounded())), Swift.max(0, entries.count - 1))
                case .cascade, .list:
                    return Swift.min(Swift.max(0, scrollWindowAnchor), Swift.max(0, entries.count - 1))
                }
            }()
            let mountedIndices = LiveSavedCardLayoutMath.visibleIndices(
                arrangement: deck.arrangement,
                count: entries.count,
                activeIndex: windowAnchor,
                leading: 10,
                trailing: 14
            )
            let visibleEntries = mountedIndices.map { (offset: $0, entry: entries[$0]) }

            VStack(spacing: 6) {
                if entries.count > 1 {
                    arrangementHeaderBar(cardWidth: cardSize.width, cardSize: cardSize, viewportHeight: viewportHeight)
                }

                ZStack(alignment: .trailing) {
                    SavedPullToRefreshHost(onRefresh: onRefresh) {
                        EloScrollContainer(
                            isScrollEnabled: deck.arrangement.usesNativeScroll && !isScrubbing,
                            scrollCommand: scrollCommand,
                            onScrollMetrics: { offsetY, velocityY, isIdle in
                                handleScrollMetrics(
                                    offsetY: offsetY,
                                    velocityY: velocityY,
                                    isIdle: isIdle,
                                    viewportHeight: viewportHeight,
                                    cardHeight: cardSize.height
                                )
                            }
                        ) {
                            ZStack(alignment: .top) {
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .frame(height: contentHeight)

                                ForEach(visibleEntries, id: \.entry.id) { item in
                                    let index = item.offset
                                    let entry = item.entry
                                    let t = LiveSavedCardLayoutMath.transform(
                                        arrangement: deck.arrangement,
                                        index: index,
                                        count: entries.count,
                                        focusedIndex: safeFocus,
                                        continuousPosition: carouselPosition,
                                        containerSize: CGSize(width: space.size.width, height: viewportHeight),
                                        cardSize: cardSize,
                                        lip: lip,
                                        scrollOffsetY: deck.arrangement.usesNativeScroll ? scrollTracker.offsetY : pinnedScrollY,
                                        elasticBreath: elasticBreath,
                                        fanProgress: fanProgress,
                                        stackDragOffset: stackDragOffset
                                    )
                                    let isOpen = isCardOpen(index: index, entry: entry)
                                    let isRemoving = removal.removingID == entry.id

                                    eloCardUnit(
                                        entry: entry,
                                        cardSize: cardSize,
                                        isOpen: isOpen,
                                        dimOpacity: t.dimOpacity,
                                        shadowRadius: t.shadowRadius,
                                        shadowY: t.shadowY,
                                        shadowOpacity: t.shadowOpacity,
                                        onCardTap: {
                                            handleCardTap(
                                                entry: entry,
                                                index: index,
                                                cardSize: cardSize,
                                                viewportHeight: viewportHeight
                                            )
                                        }
                                    )
                                    .scaleEffect(isRemoving ? 0.82 : t.scale)
                                    .rotationEffect(.degrees(t.rotationZ))
                                    .rotation3DEffect(
                                        .degrees(t.rotationY),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.45
                                    )
                                    .offset(x: t.x, y: t.y)
                                    .opacity(isRemoving ? 0 : t.opacity)
                                    .zIndex(t.zIndex)
                                    .allowsHitTesting(t.isInteractive && !isRemoving)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .top)
                        }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        canvasDragGesture(cardSize: cardSize, viewportHeight: viewportHeight),
                        including: deck.arrangement.usesNativeScroll ? .none : .all
                    )

                    if deck.arrangement.showsScrubber && entries.count > 2 {
                        rightEdgeScrubber(
                            viewportHeight: viewportHeight,
                            cardSize: cardSize,
                            activeIndex: windowAnchor
                        )
                    }
                }
            }
            .onChange(of: contentHeight, initial: true) { _, newHeight in
                if deck.arrangement.usesNativeScroll {
                    retainedContentHeight = Swift.max(viewportHeight, newHeight)
                }
            }
        }
    }

    // MARK: - Top Arrangement Switcher Bar

    private func arrangementHeaderBar(cardWidth: CGFloat, cardSize: CGSize, viewportHeight: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(copy(
                "\(entries.count) places",
                "\(entries.count) 個地點",
                "\(entries.count) 个地点",
                "\(entries.count) 件",
                "장소 \(entries.count)곳"
            ))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(EditsPalette.muted)
            .monospacedDigit()

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(LiveSavedCardArrangement.allCases) { option in
                    let isSelected = deck.arrangement == option
                    Button {
                        let target: LiveSavedCardArrangement = (option == .list && deck.arrangement == .list) ? .cascade : option
                        switchArrangement(to: target, cardSize: cardSize, viewportHeight: viewportHeight)
                    } label: {
                        ZStack {
                            if isSelected {
                                Circle()
                                    .fill(EditsPalette.ink)
                                    .frame(width: 32, height: 32)
                                    .matchedGeometryEffect(id: "elo.arrangement.active", in: switcherNamespace)
                            }
                            Image(systemName: option.symbolName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : EditsPalette.muted)
                        }
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(arrangementLabel(option))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier(option.accessibilityIdentifier)
                }
            }
            .padding(.horizontal, 4)
            .background(EditsPalette.activePill, in: Capsule())
            .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.6))
        }
        .frame(width: cardWidth)
        .frame(maxWidth: .infinity)
    }

    private func switchArrangement(
        to target: LiveSavedCardArrangement,
        cardSize: CGSize,
        viewportHeight: CGFloat
    ) {
        guard target != deck.arrangement else { return }
        SaveHaptics.select()
        disarmRemoval()
        let activeIdx = LiveSavedCardLayoutMath.transitionFocusIndex(
            from: deck.arrangement,
            focusedIndex: focusedIndex,
            carouselPosition: carouselPosition,
            scrollWindowAnchor: scrollWindowAnchor,
            count: entries.count
        )
        if entries.indices.contains(activeIdx) {
            deck.focused = entries[activeIdx].id
            lastFocusedIndex = activeIdx
        }
        carouselPosition = CGFloat(activeIdx)
        lastCarouselHapticIndex = activeIdx
        fanProgress = 0
        fanDidHaptic = false
        stackDragOffset = .zero
        activeDragMode = .none
        elasticBreath = 0

        if target.usesNativeScroll {
            let desiredY = LiveSavedCardLayoutMath.targetScrollOffset(
                arrangement: target,
                targetIndex: activeIdx,
                focusedIndex: activeIdx,
                count: entries.count,
                cardHeight: cardSize.height,
                lip: lip,
                viewportHeight: viewportHeight
            )
            retainedContentHeight = Swift.max(
                viewportHeight,
                LiveSavedCardLayoutMath.contentHeight(
                    arrangement: target,
                    count: entries.count,
                    cardHeight: cardSize.height,
                    lip: lip,
                    focusedIndex: activeIdx,
                    viewportHeight: viewportHeight
                )
            )
            withAnimation(morphSpring) {
                deck.arrangement = target
            }
            scrollTracker.offsetY = desiredY
            scrollWindowAnchor = activeIdx
            scrollCommand = EloScrollCommand(targetY: desiredY, animated: true)
        } else {
            let currentY = Swift.max(0, scrollTracker.offsetY)
            pinnedScrollY = currentY
            retainedContentHeight = Swift.max(retainedContentHeight, currentY + viewportHeight)
            withAnimation(morphSpring) {
                deck.arrangement = target
            }
        }
    }

    // MARK: - Editorial Postcard + Independent Bookmark-to-Delete Overlay

    private func eloCardUnit(
        entry: LiveLibraryCollection.Entry,
        cardSize: CGSize,
        isOpen: Bool,
        dimOpacity: Double,
        shadowRadius: CGFloat,
        shadowY: CGFloat,
        shadowOpacity: Double,
        onCardTap: @escaping () -> Void
    ) -> some View {
        let place = entry.place
        let isVisited = place.status == .visited
        let showTrash = removal.showsTrash(for: entry.id, isVisited: isVisited)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let title = place.name.isEmpty
            ? copy("Untitled saved place", "未命名收藏", "未命名收藏", "名称未設定の場所", "이름 없는 저장 장소")
            : place.name

        return Button(action: onCardTap) {
            ZStack(alignment: .topLeading) {
                LiveSavedPlaceCover(place: place)
                    .frame(width: cardSize.width, height: cardSize.height)
                    .clipped()

                // Soft top + bottom editorial scrims for crisp legibility on any photograph.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [.black.opacity(0.62), .black.opacity(0.24), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: cardSize.height * 0.48)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.46)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: cardSize.height * 0.40)
                }

                if dimOpacity > 0.001 {
                    Color.black.opacity(dimOpacity)
                }

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(useAccessibleList ? nil : (isOpen ? 2 : 1))
                            .multilineTextAlignment(.leading)
                            .shadow(color: .black.opacity(0.22), radius: 2, y: 1)

                        let sub = subtitle(entry)
                        if !sub.isEmpty {
                            Text(verbatim: sub)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(useAccessibleList ? nil : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.trailing, 46)

                    Spacer(minLength: 6)

                    HStack(alignment: .center, spacing: 8) {
                        Label(
                            status(place),
                            systemImage: isVisited ? "checkmark" : "bookmark"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.46), in: Capsule())

                        Spacer(minLength: 4)

                        if isOpen {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(.black.opacity(0.46), in: Circle())
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .opacity(isOpen ? 1 : 0.72)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 14)
                .frame(width: cardSize.width, height: cardSize.height, alignment: .topLeading)
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.6))
            .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: shadowY)
            .contentShape(shape)
        }
        .buttonStyle(EloCardPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(accessibleName(entry))
        .accessibilityValue(
            isOpen
                ? copy("Open place", "查看地點", "查看地点", "場所を開く", "장소 보기")
                : copy("Unfold", "展開卡片", "展开卡片", "カードを開く", "카드 펼치기")
        )
        .accessibilityIdentifier("live.saved.cards.\(entry.id.uuidString)")
        .overlay(alignment: .topTrailing) {
            bookmarkDeleteBadge(entry: entry, title: title, isVisited: isVisited, showTrash: showTrash)
        }
    }

    @ViewBuilder
    private func bookmarkDeleteBadge(
        entry: LiveLibraryCollection.Entry,
        title: String,
        isVisited: Bool,
        showTrash: Bool
    ) -> some View {
        let symbol = isVisited ? "checkmark.circle.fill" : (showTrash ? "trash.fill" : "bookmark.fill")
        let badge = Image(systemName: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .frame(width: 28, height: 28)
            .background(showTrash ? Color.red : .black.opacity(0.46), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.6))
            .scaleEffect(showTrash && !reduceMotion ? 1.14 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: showTrash)
            .padding(10)

        if !isVisited, let onDeletePlace {
            Button {
                handleBookmarkTap(entry: entry, isVisited: isVisited, onDeletePlace: onDeletePlace)
            } label: {
                badge
                    .frame(width: 48, height: 48, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(removal.removingID != nil)
            .accessibilityLabel(
                (showTrash
                    ? copy("Remove from Saved", "取消收藏", "取消收藏", "保存から削除", "저장 취소")
                    : copy("Show remove button", "顯示移除按鈕", "显示移除按钮", "削除ボタンを表示", "삭제 버튼 표시"))
                    + ", " + title
            )
            .accessibilityIdentifier("live.saved.cards.\(showTrash ? "trash" : "bookmark").\(entry.id.uuidString)")
            .onDisappear {
                removal.disarmIfMatching(entry.id)
            }
        } else {
            badge
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    private func handleBookmarkTap(
        entry: LiveLibraryCollection.Entry,
        isVisited: Bool,
        onDeletePlace: @escaping (Place) async throws -> Void
    ) {
        var next = removal
        switch next.tapBadge(for: entry.id, isVisited: isVisited) {
        case .ignore:
            return
        case .armed(let armedID):
            SaveHaptics.tap()
            removal = next
            disarmTask?.cancel()
            disarmTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    removal.disarmIfMatching(armedID)
                }
            }
        case .beginRemoval:
            disarmTask?.cancel()
            disarmTask = nil
            SaveHaptics.tap()
            withAnimation(.easeIn(duration: reduceMotion ? 0.12 : 0.24)) {
                removal = next
            } completion: {
                removal.beginDeletionRequest()
                Task {
                    var failed = false
                    var cancelled = false
                    do {
                        try await onDeletePlace(entry.place)
                    } catch is CancellationError {
                        cancelled = true
                    } catch {
                        failed = true
                    }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        removal.finishDeletion(failed: failed, isCancelled: cancelled)
                    }
                }
            }
        }
    }

    private func disarmRemoval() {
        disarmTask?.cancel()
        disarmTask = nil
        removal.disarm()
    }

    // MARK: - Card Tap & Gesture Mechanics

    private func isCardOpen(index: Int, entry: LiveLibraryCollection.Entry) -> Bool {
        switch deck.arrangement {
        case .list:
            return true
        case .carousel3D:
            return abs(CGFloat(index) - carouselPosition) < 0.35
        case .stacked, .cascade, .collage:
            return deck.focused == entry.id
        }
    }

    private func handleCardTap(
        entry: LiveLibraryCollection.Entry,
        index: Int,
        cardSize: CGSize,
        viewportHeight: CGFloat
    ) {
        guard activeDragMode == .none else { return }
        disarmRemoval()
        switch deck.arrangement {
        case .list:
            SaveHaptics.tap()
            deck.focused = entry.id
            onOpen(entry.place)
        case .stacked:
            if index == focusedIndex {
                SaveHaptics.tap()
                onOpen(entry.place)
            } else {
                SaveHaptics.select()
                withAnimation(morphSpring) {
                    deck.focused = entry.id
                    carouselPosition = CGFloat(index)
                }
            }
        case .cascade:
            if deck.wouldOpenOnTap(entry.id) {
                _ = deck.tap(entry.id)
                SaveHaptics.tap()
                onOpen(entry.place)
            } else {
                SaveHaptics.select()
                withAnimation(morphSpring) {
                    _ = deck.tap(entry.id)
                    carouselPosition = CGFloat(index)
                }
                let cardY = LiveSavedCardLayoutMath.cascadeCardY(
                    index: index,
                    focusedIndex: index,
                    count: entries.count,
                    cardHeight: cardSize.height,
                    lip: lip
                )
                let visibleTop = scrollTracker.offsetY + 12
                let visibleBottom = scrollTracker.offsetY + viewportHeight - cardSize.height - 24
                if cardY < visibleTop || cardY > visibleBottom {
                    let targetY = LiveSavedCardLayoutMath.targetScrollOffset(
                        arrangement: .cascade,
                        targetIndex: index,
                        focusedIndex: index,
                        count: entries.count,
                        cardHeight: cardSize.height,
                        lip: lip,
                        viewportHeight: viewportHeight
                    )
                    scrollCommand = EloScrollCommand(targetY: targetY, animated: true)
                }
            }
        case .carousel3D:
            let currentCenter = Swift.min(Swift.max(0, Int(carouselPosition.rounded())), Swift.max(0, entries.count - 1))
            if index == currentCenter {
                SaveHaptics.tap()
                deck.focused = entry.id
                onOpen(entry.place)
            } else {
                SaveHaptics.select()
                deck.focused = entry.id
                lastCarouselHapticIndex = index
                withAnimation(carouselSnapSpring) {
                    carouselPosition = CGFloat(index)
                }
            }
        case .collage:
            if deck.wouldOpenOnTap(entry.id) {
                _ = deck.tap(entry.id)
                SaveHaptics.tap()
                onOpen(entry.place)
            } else {
                SaveHaptics.select()
                withAnimation(collageSpring) {
                    _ = deck.tap(entry.id)
                    carouselPosition = CGFloat(index)
                }
            }
        }
    }

    private func handleScrollMetrics(
        offsetY: CGFloat,
        velocityY: CGFloat,
        isIdle: Bool,
        viewportHeight: CGFloat,
        cardHeight: CGFloat
    ) {
        let clampedOffset = Swift.max(0, offsetY)
        scrollTracker.offsetY = clampedOffset
        guard deck.arrangement.usesNativeScroll else { return }

        let nextAnchor = Int(LiveSavedCardLayoutMath.anchorIndex(
            arrangement: deck.arrangement,
            scrollOffsetY: clampedOffset,
            viewportHeight: viewportHeight,
            cardHeight: cardHeight,
            lip: lip,
            focusedIndex: focusedIndex,
            count: entries.count
        ).rounded())
        if nextAnchor != scrollWindowAnchor {
            scrollWindowAnchor = nextAnchor
        }

        if isIdle {
            if elasticBreath > 0.05 {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                    elasticBreath = 0
                }
            } else if elasticBreath != 0 {
                elasticBreath = 0
            }
            return
        }
        let targetBreath = LiveSavedCardLayoutMath.elasticBreath(velocityY: velocityY, arrangement: deck.arrangement)
        let smoothed = elasticBreath * 0.72 + targetBreath * 0.28
        if abs(smoothed - elasticBreath) >= 0.6 {
            elasticBreath = smoothed
        }
    }

    private func canvasDragGesture(cardSize: CGSize, viewportHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard entries.count > 1 else { return }
                let tx = value.translation.width
                let ty = value.translation.height

                switch deck.arrangement {
                case .stacked:
                    if activeDragMode == .none {
                        if ty > 10 && ty > abs(tx) * 1.1 {
                            activeDragMode = .stackedFan
                            fanDidHaptic = false
                        } else {
                            activeDragMode = .stackedCycle
                        }
                    }
                    if activeDragMode == .stackedFan {
                        let raw = Swift.max(0, ty / 175)
                        let bounded = raw <= 1 ? raw : 1 + LiveSavedCardLayoutMath.rubberBand(raw - 1, limit: 0.18)
                        fanProgress = bounded
                        if bounded >= LiveSavedCardLayoutMath.fanCommitThreshold && !fanDidHaptic {
                            fanDidHaptic = true
                            SaveHaptics.select()
                        } else if bounded < LiveSavedCardLayoutMath.fanCommitThreshold * 0.8 {
                            fanDidHaptic = false
                        }
                    } else if activeDragMode == .stackedCycle {
                        stackDragOffset = CGSize(width: tx, height: Swift.min(28, ty))
                    }

                case .carousel3D:
                    if activeDragMode == .none {
                        activeDragMode = .carouselScrub
                        carouselDragStart = carouselPosition
                        lastCarouselHapticIndex = Swift.min(Swift.max(0, Int(carouselPosition.rounded())), entries.count - 1)
                    }
                    let base = carouselDragStart ?? carouselPosition
                    let rawPos = base - ty / LiveSavedCardLayoutMath.carouselDragPitch
                    let maxPos = CGFloat(entries.count - 1)
                    let boundedPos: CGFloat
                    if rawPos < 0 {
                        boundedPos = -LiveSavedCardLayoutMath.rubberBand(-rawPos, limit: 0.45)
                    } else if rawPos > maxPos {
                        boundedPos = maxPos + LiveSavedCardLayoutMath.rubberBand(rawPos - maxPos, limit: 0.45)
                    } else {
                        boundedPos = rawPos
                    }
                    carouselPosition = boundedPos
                    let nearest = Swift.min(Swift.max(0, Int(boundedPos.rounded())), entries.count - 1)
                    if nearest != lastCarouselHapticIndex {
                        lastCarouselHapticIndex = nearest
                        SaveHaptics.select()
                    }

                case .collage:
                    if activeDragMode == .none && abs(tx) > abs(ty) * 1.1 {
                        activeDragMode = .collageSwipe
                    }

                case .cascade, .list:
                    break
                }
            }
            .onEnded { value in
                let mode = activeDragMode
                activeDragMode = .none
                carouselDragStart = nil
                guard entries.count > 1 else {
                    fanProgress = 0
                    stackDragOffset = .zero
                    return
                }

                switch mode {
                case .stackedFan:
                    let predictedDown = value.predictedEndTranslation.height
                    if fanProgress >= LiveSavedCardLayoutMath.fanCommitThreshold || predictedDown >= 135 {
                        fanProgress = 0
                        fanDidHaptic = false
                        switchArrangement(to: .cascade, cardSize: cardSize, viewportHeight: viewportHeight)
                    } else {
                        withAnimation(morphSpring) {
                            fanProgress = 0
                        }
                        fanDidHaptic = false
                    }

                case .stackedCycle:
                    let px = value.predictedEndTranslation.width
                    let py = value.predictedEndTranslation.height
                    let current = focusedIndex
                    var nextIndex = current
                    if px < -85 || py < -85 {
                        nextIndex = (current + 1) % entries.count
                    } else if px > 85 {
                        nextIndex = (current - 1 + entries.count) % entries.count
                    }
                    if nextIndex != current {
                        SaveHaptics.select()
                    }
                    withAnimation(morphSpring) {
                        stackDragOffset = .zero
                        deck.focused = entries[nextIndex].id
                        carouselPosition = CGFloat(nextIndex)
                        lastCarouselHapticIndex = nextIndex
                    }

                case .carouselScrub:
                    let velocityCards = -(value.predictedEndTranslation.height - value.translation.height) / LiveSavedCardLayoutMath.carouselDragPitch
                    let targetIndex = LiveSavedCardLayoutMath.projectedCarouselTarget(
                        currentPosition: carouselPosition,
                        velocityCards: velocityCards,
                        count: entries.count
                    )
                    if targetIndex != lastCarouselHapticIndex {
                        SaveHaptics.select()
                        lastCarouselHapticIndex = targetIndex
                    }
                    deck.focused = entries[targetIndex].id
                    withAnimation(carouselSnapSpring) {
                        carouselPosition = CGFloat(targetIndex)
                    }

                case .collageSwipe:
                    let px = value.predictedEndTranslation.width
                    let current = focusedIndex
                    var nextIndex = current
                    if px < -80 {
                        nextIndex = (current + 1) % entries.count
                    } else if px > 80 {
                        nextIndex = (current - 1 + entries.count) % entries.count
                    }
                    if nextIndex != current {
                        SaveHaptics.select()
                        withAnimation(collageSpring) {
                            deck.focused = entries[nextIndex].id
                            carouselPosition = CGFloat(nextIndex)
                        }
                    }

                case .none:
                    break
                }
            }
    }

    // MARK: - Right-Edge Vertical Index Scrubber

    private func rightEdgeScrubber(
        viewportHeight: CGFloat,
        cardSize: CGSize,
        activeIndex: Int
    ) -> some View {
        let tickCount = Swift.min(entries.count, 15)
        let trackHeight = Swift.min(Swift.max(110, CGFloat(tickCount) * 12), viewportHeight * 0.56)
        let activeFraction: CGFloat = entries.count > 1
            ? CGFloat(isScrubbing ? scrubIndex : activeIndex) / CGFloat(entries.count - 1)
            : 0
        let activeTick = Int((activeFraction * CGFloat(Swift.max(1, tickCount - 1))).rounded())

        return HStack(spacing: 8) {
            if isScrubbing {
                Text("\(scrubIndex + 1) / \(entries.count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(EditsPalette.ink.opacity(0.88), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            VStack(spacing: 0) {
                ForEach(0..<tickCount, id: \.self) { tick in
                    let isCurrent = tick == activeTick
                    Capsule()
                        .fill(isCurrent ? EditsPalette.ink : EditsPalette.muted.opacity(0.45))
                        .frame(width: isCurrent ? 7 : 3, height: isCurrent ? 7 : 3)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 24, height: trackHeight)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let fraction = LiveSavedCardLayoutMath.clamp(value.location.y / Swift.max(1, trackHeight), min: 0, max: 1)
                        let continuous = fraction * CGFloat(Swift.max(0, entries.count - 1))
                        let idx = Swift.min(entries.count - 1, Swift.max(0, Int(continuous.rounded())))
                        if !isScrubbing {
                            withAnimation(.snappy(duration: 0.16)) { isScrubbing = true }
                            scrubIndex = idx
                            SaveHaptics.select()
                        } else if idx != scrubIndex {
                            scrubIndex = idx
                            SaveHaptics.select()
                        }
                        if deck.arrangement == .carousel3D {
                            carouselPosition = continuous
                            deck.focused = entries[idx].id
                            lastCarouselHapticIndex = idx
                        } else if deck.arrangement.usesNativeScroll {
                            let targetY = LiveSavedCardLayoutMath.targetScrollOffset(
                                arrangement: deck.arrangement,
                                targetIndex: idx,
                                focusedIndex: focusedIndex,
                                count: entries.count,
                                cardHeight: cardSize.height,
                                lip: lip,
                                viewportHeight: viewportHeight
                            )
                            scrollCommand = EloScrollCommand(targetY: targetY, animated: false)
                        }
                    }
                    .onEnded { _ in
                        if deck.arrangement == .carousel3D {
                            let snapped = Swift.min(entries.count - 1, Swift.max(0, scrubIndex))
                            deck.focused = entries[snapped].id
                            withAnimation(carouselSnapSpring) {
                                carouselPosition = CGFloat(snapped)
                            }
                        }
                        withAnimation(.snappy(duration: 0.2)) {
                            isScrubbing = false
                        }
                    }
            )
            .accessibilityHidden(true)
        }
        .padding(.trailing, 2)
        .padding(.bottom, 64)
    }

    // MARK: - Localization & Formatting

    private func arrangementLabel(_ option: LiveSavedCardArrangement) -> String {
        switch option {
        case .stacked: copy("Stacked deck", "疊放卡片", "叠放卡片", "重ねる", "스택 보기")
        case .cascade: copy("Cascade stack", "展開層疊", "展开层叠", "カスケード", "계단 보기")
        case .carousel3D: copy("3D flow", "3D 瀏覽", "3D 浏览", "3D フロー", "3D 흐름")
        case .collage: copy("Postcard desk", "拼貼桌面", "拼贴桌面", "コラージュ", "콜라주")
        case .list: copy("Expanded list", "完整列表", "完整列表", "リスト表示", "펼쳐 보기")
        }
    }

    private func status(_ place: Place) -> String {
        place.status == .visited
            ? place.status.memoryCardLabel(language: language.language)
            : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음")
    }

    private func subtitle(_ entry: LiveLibraryCollection.Entry) -> String {
        [entry.location, entry.place.category.displayName(language: language.language)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func accessibleName(_ entry: LiveLibraryCollection.Entry) -> String {
        [entry.place.name, subtitle(entry), status(entry.place)].joined(separator: ", ")
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

/// Deterministic two-tap removal state machine for Saved gallery cards.
struct LiveSavedGalleryRemovalState: Equatable {
    enum TapOutcome: Equatable {
        case ignore
        case armed(UUID)
        case beginRemoval(UUID)
    }

    private(set) var pendingID: UUID?
    private(set) var removingID: UUID?
    var removalFailed = false

    func showsTrash(for id: UUID, isVisited: Bool) -> Bool {
        !isVisited && pendingID == id
    }

    mutating func tapBadge(for id: UUID, isVisited: Bool) -> TapOutcome {
        guard !isVisited, removingID == nil else { return .ignore }
        guard pendingID == id else {
            pendingID = id
            return .armed(id)
        }
        removingID = id
        return .beginRemoval(id)
    }

    mutating func beginDeletionRequest() {
        pendingID = nil
    }

    mutating func finishDeletion(failed: Bool, isCancelled: Bool) {
        removingID = nil
        if failed && !isCancelled {
            removalFailed = true
        }
    }

    mutating func disarm() {
        pendingID = nil
    }

    mutating func disarmIfMatching(_ id: UUID) {
        if pendingID == id { pendingID = nil }
    }
}

// MARK: - Saved pull to refresh

/// Pure, deterministic state machine for the Saved tab's Savvy wordmark pull-to-refresh.
/// Zero work when scrolling downward (`rawDistance <= 0` while idle), smooth scrub during both
/// pull and bounce-back, haptic detent on crossing threshold, and clean reset on cancel/completion.
struct SavedPullToRefreshState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case pulling
        case armed
        case refreshing
    }

    enum Event: Equatable, Sendable {
        case none
        case crossedThreshold
        case triggerRefresh
        case reset
    }

    static let startDistance: CGFloat = 6
    static let threshold: CGFloat = 88

    private(set) var phase: Phase = .idle
    private(set) var pullDistance: CGFloat = 0
    private(set) var progress: CGFloat = 0

    var isRefreshing: Bool { phase == .refreshing }
    var isVisible: Bool { phase == .refreshing || pullDistance > 2 }

    var stageOpacity: Double {
        if phase == .refreshing { return 1 }
        let normalized = pullDistance / Self.threshold
        return Double(min(1, max(0, (normalized - 0.08) * 5)))
    }

    var stageScale: CGFloat {
        if phase == .refreshing { return 1 }
        let normalized = pullDistance / Self.threshold
        return 0.76 + 0.24 * min(1, max(0, normalized * 1.5))
    }

    var stageOffsetY: CGFloat {
        let travel = phase == .refreshing ? Self.threshold * 0.85 : min(Self.threshold * 1.15, pullDistance)
        return max(-6, (travel - 58) * 0.35)
    }

    mutating func updateOverscroll(_ rawDistance: CGFloat, isDragging: Bool) -> Event {
        guard phase != .refreshing else { return .none }
        let clamped = rawDistance.isFinite ? max(0, rawDistance) : 0
        if clamped <= 0 {
            if phase == .armed && !isDragging {
                phase = .refreshing
                pullDistance = Self.threshold
                progress = 1
                return .triggerRefresh
            }
            guard pullDistance > 0 || phase != .idle || progress > 0 else { return .none }
            phase = .idle
            pullDistance = 0
            progress = 0
            return .reset
        }

        let nextProgress = min(1, max(0, (clamped - Self.startDistance) / (Self.threshold - Self.startDistance)))

        if isDragging {
            let wasArmed = phase == .armed
            pullDistance = clamped
            progress = nextProgress
            if clamped >= Self.threshold {
                phase = .armed
                return wasArmed ? .none : .crossedThreshold
            } else {
                phase = .pulling
                return .none
            }
        } else {
            if phase == .armed {
                phase = .refreshing
                pullDistance = Self.threshold
                progress = 1
                return .triggerRefresh
            }
            pullDistance = clamped
            progress = nextProgress
            phase = clamped > Self.startDistance ? .pulling : .idle
            return .none
        }
    }

    mutating func handleDragEnded() -> Event {
        guard phase == .armed else { return .none }
        phase = .refreshing
        pullDistance = Self.threshold
        progress = 1
        return .triggerRefresh
    }

    mutating func finishRefresh() {
        phase = .idle
        pullDistance = 0
        progress = 0
    }

    mutating func cancel() {
        phase = .idle
        pullDistance = 0
        progress = 0
    }
}

/// 5-stroke brush mask matching `/pull-preview/index.html` (`viewBox 0 0 2172 724`).
/// One continuous subpath order reveals S -> a -> v -> v -> y without drawing across pen lifts.
/// Caches both the unscaled `CGPath` and the standard 136pt SwiftUI `Path` as `static let`
/// for zero per-frame `CGMutablePath` allocation while scrubbing pull-to-refresh.
nonisolated struct SavedSignatureMaskShape: Shape {
    static let sourceWidth: CGFloat = 2172
    static let sourceHeight: CGFloat = 724
    static let sourceStrokeWidth: CGFloat = 148
    static let cachedWordmarkWidth: CGFloat = 136

    private static let cachedSourcePath: Path = {
        let path = CGMutablePath()
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
        }
        func quad(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: a, y: b))
        }
        move(499, 142)
        curve(555, 14, 293, 63, 276, 212)
        curve(262, 326, 474, 326, 472, 450)
        curve(469, 610, 203, 680, 171, 554)
        quad(155, 493, 250, 424)
        move(839, 207)
        curve(755, 39, 507, 430, 625, 490)
        quad(681, 527, 880, 179)
        curve(790, 476, 838, 602, 976, 366)
        move(1026, 142)
        quad(1066, 588, 1124, 468)
        quad(1250, 174, 1290, 90)
        move(1378, 138)
        quad(1400, 596, 1466, 451)
        quad(1589, 148, 1629, 80)
        move(1738, 124)
        curve(1614, 558, 1773, 478, 1975, 116)
        curve(1912, 552, 1763, 690, 1603, 686)
        quad(1484, 683, 1486, 592)
        return Path(path.copy() ?? path)
    }()

    static let cachedWordmarkPath: Path = cachedSourcePath.applying(
        CGAffineTransform(scaleX: cachedWordmarkWidth / sourceWidth, y: cachedWordmarkWidth / sourceWidth)
    )

    func path(in rect: CGRect) -> Path {
        if abs(rect.width - Self.cachedWordmarkWidth) < 0.5 {
            return Self.cachedWordmarkPath
        }
        let scale = rect.width / Self.sourceWidth
        return Self.cachedSourcePath.applying(CGAffineTransform(scaleX: scale, y: scale))
    }

    static func signature(width: CGFloat) -> CGPath {
        let scale = width / sourceWidth
        return cachedSourcePath.applying(CGAffineTransform(scaleX: scale, y: scale)).cgPath
    }
}

/// Isolated overscroll & refresh state model observed ONLY by `SavedPullToRefreshStageOverlay`,
/// keeping `SavedPullToRefreshHost` and the wrapped `ScrollView` / `LazyVGrid` completely free of
/// per-frame SwiftUI body re-evaluations.
@MainActor
private final class SavedPullToRefreshModel: ObservableObject {
    @Published private(set) var state = SavedPullToRefreshState()
    @Published private(set) var isFadingOut = false

    private var isDragging = false
    private var refreshTask: Task<Void, Never>?
    var onRefreshingPinnedChanged: ((Bool) -> Void)?

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
    }

    func handleOverscroll(
        _ distance: CGFloat,
        reduceMotion: Bool,
        onRefresh: (@MainActor () async -> Void)?
    ) {
        guard !isFadingOut else { return }
        // Fast path: ignore zero overscroll when already completely idle so zero objectWillChange fires.
        if distance <= 0 && state.phase == .idle && state.pullDistance == 0 && state.progress == 0 {
            return
        }
        var next = state
        let event = next.updateOverscroll(distance, isDragging: isDragging)
        if next != state {
            state = next
        }
        switch event {
        case .none, .reset:
            break
        case .crossedThreshold:
            SaveHaptics.select()
        case .triggerRefresh:
            startRefresh(reduceMotion: reduceMotion, onRefresh: onRefresh)
        }
    }

    func handleDragEnded(
        reduceMotion: Bool,
        onRefresh: (@MainActor () async -> Void)?
    ) {
        guard !isFadingOut else { return }
        var next = state
        let event = next.handleDragEnded()
        if next != state {
            state = next
        }
        if event == .triggerRefresh {
            startRefresh(reduceMotion: reduceMotion, onRefresh: onRefresh)
        }
    }

    private func startRefresh(
        reduceMotion: Bool,
        onRefresh: (@MainActor () async -> Void)?
    ) {
        guard refreshTask == nil, let onRefresh else {
            state.finishRefresh()
            onRefreshingPinnedChanged?(false)
            return
        }
        SaveHaptics.tap()
        isFadingOut = false
        onRefreshingPinnedChanged?(true)
        refreshTask = Task { @MainActor [weak self] in
            let start = ContinuousClock.now
            await onRefresh()
            guard let self, !Task.isCancelled else { return }
            if !reduceMotion {
                try? await Task.sleep(until: start + .milliseconds(460), clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            self.onRefreshingPinnedChanged?(false)
            if reduceMotion {
                self.state.finishRefresh()
                self.isFadingOut = false
            } else {
                // Fade opacity smoothly to 0 BEFORE resetting progress so the wordmark never flashes.
                withAnimation(.easeOut(duration: 0.22)) {
                    self.isFadingOut = true
                }
                try? await Task.sleep(for: .milliseconds(230))
                guard !Task.isCancelled else { return }
                self.state.finishRefresh()
                self.isFadingOut = false
            }
            self.refreshTask = nil
        }
    }

    func cancel() {
        refreshTask?.cancel()
        refreshTask = nil
        isDragging = false
        isFadingOut = false
        if state.phase != .idle || state.pullDistance != 0 || state.progress != 0 {
            state.cancel()
        }
        onRefreshingPinnedChanged?(false)
    }
}

/// Permanently mounted wordmark overlay — never inserted/removed mid-gesture so zero 1-frame flash occurs.
@MainActor
private struct SavedPullToRefreshStageOverlay: View {
    @ObservedObject var model: SavedPullToRefreshModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguageSettings) private var language
    @State private var isBreathingDim = false

    private let wordmarkWidth: CGFloat = SavedSignatureMaskShape.cachedWordmarkWidth

    var body: some View {
        let state = model.state
        let resolvedOpacity: Double = {
            if model.isFadingOut { return 0 }
            if state.isRefreshing {
                return reduceMotion ? 1.0 : (isBreathingDim ? 0.56 : 1.0)
            }
            return state.stageOpacity
        }()

        Group {
            if reduceMotion {
                HStack(spacing: 8) {
                    if state.isRefreshing {
                        ProgressView().controlSize(.small)
                    }
                    Text(
                        state.isRefreshing
                            ? language.localized(english: "Updating…", traditionalChinese: "更新中…", simplifiedChinese: "更新中…", japanese: "更新中…", korean: "업데이트 중…")
                            : (state.phase == .armed
                               ? language.localized(english: "Release to refresh", traditionalChinese: "放開更新", simplifiedChinese: "放开更新", japanese: "離して更新", korean: "놓아서 새로고침")
                               : language.localized(english: "Pull to refresh", traditionalChinese: "下拉更新", simplifiedChinese: "下拉更新", japanese: "引っ張って更新", korean: "당겨서 새로고침"))
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(EditsPalette.canvas.opacity(0.92), in: Capsule())
                .frame(height: 52)
                .opacity(resolvedOpacity)
                .accessibilityIdentifier("live.saved.refresh.stage")
            } else {
                let wordmarkHeight = wordmarkWidth * SavedSignatureMaskShape.sourceHeight / SavedSignatureMaskShape.sourceWidth
                let strokeWidth = wordmarkWidth * SavedSignatureMaskShape.sourceStrokeWidth / SavedSignatureMaskShape.sourceWidth
                Image("SavvyWordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: wordmarkWidth, height: wordmarkHeight)
                    .mask {
                        SavedSignatureMaskShape()
                            .trim(from: 0, to: state.progress)
                            .stroke(
                                Color.black,
                                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                            )
                            .frame(width: wordmarkWidth, height: wordmarkHeight)
                    }
                    .scaleEffect(state.stageScale)
                    .opacity(resolvedOpacity)
                    .offset(y: state.stageOffsetY)
                    .frame(height: 56)
                    .accessibilityIdentifier("live.saved.refresh.stage")
            }
        }
        .onChange(of: state.isRefreshing) { _, refreshing in
            guard !reduceMotion else {
                isBreathingDim = false
                return
            }
            if refreshing {
                withAnimation(.easeInOut(duration: 0.72).repeatForever(autoreverses: true)) {
                    isBreathingDim = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    isBreathingDim = false
                }
            }
        }
    }
}

/// Native SwiftUI Savvy wordmark signature pull-to-refresh stage driven by real scroll overscroll.
/// Works identically across `.gallery`, `.cards`, and empty state.
/// Holds `SavedPullToRefreshModel` via `@State` (not `@StateObject`) so per-frame overscroll updates
/// only invalidate `SavedPullToRefreshStageOverlay`, never the wrapped `ScrollView` / `LazyVGrid`.
@MainActor
private struct SavedPullToRefreshHost<Content: View>: View {
    let onRefresh: (@MainActor () async -> Void)?
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = SavedPullToRefreshModel()
    @State private var isRefreshingPinned = false

    var body: some View {
        ZStack(alignment: .top) {
            if onRefresh != nil {
                content()
                    .scrollBounceBehavior(.always)
                    .modifier(SavedScrollOverscrollObserver(
                        onDraggingChanged: { dragging in
                            model.setDragging(dragging)
                        },
                        onOverscroll: { distance in
                            model.handleOverscroll(distance, reduceMotion: reduceMotion, onRefresh: onRefresh)
                        },
                        onDragEnded: {
                            model.handleDragEnded(reduceMotion: reduceMotion, onRefresh: onRefresh)
                        }
                    ))
                    .offset(y: isRefreshingPinned ? 56 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: isRefreshingPinned)

                SavedPullToRefreshStageOverlay(model: model)
                    .padding(.top, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(5)
            } else {
                content()
            }
        }
        .onAppear {
            model.onRefreshingPinnedChanged = { pinned in
                if isRefreshingPinned != pinned {
                    isRefreshingPinned = pinned
                }
            }
        }
        .onDisappear {
            model.cancel()
        }
    }
}

/// Drives real scroll overscroll on iOS 18+ via native `onScrollGeometryChange` + `onScrollPhaseChange`,
/// with a lightweight KVO `contentOffset` fallback on iOS 17. Performs zero work when scrolling down.
private struct SavedScrollOverscrollObserver: ViewModifier {
    let onDraggingChanged: (Bool) -> Void
    let onOverscroll: (CGFloat) -> Void
    let onDragEnded: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { oldPhase, newPhase in
                    let dragging = newPhase == .interacting
                    onDraggingChanged(dragging)
                    if oldPhase == .interacting && !dragging {
                        onDragEnded()
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
                } action: { _, overscroll in
                    onOverscroll(overscroll)
                }
        } else {
            content.background {
                SavedLegacyOverscrollAnchor(
                    onOverscroll: { distance, dragging in
                        onDraggingChanged(dragging)
                        onOverscroll(distance)
                    },
                    onDragEnded: onDragEnded
                )
            }
        }
    }
}

private struct SavedLegacyOverscrollAnchor: UIViewRepresentable {
    let onOverscroll: (CGFloat, Bool) -> Void
    let onDragEnded: () -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.onOverscroll = onOverscroll
        view.onDragEnded = onDragEnded
        view.connectIfNeeded()
    }

    static func dismantleUIView(_ view: Anchor, coordinator: ()) {
        view.disconnect()
    }

    final class Anchor: UIView {
        var onOverscroll: ((CGFloat, Bool) -> Void)?
        var onDragEnded: (() -> Void)?
        private weak var scroll: UIScrollView?
        private var offsetObservation: NSKeyValueObservation?
        private var lastOverscroll: CGFloat = 0
        private var wasDragging = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            connectIfNeeded()
        }

        func connectIfNeeded() {
            guard window != nil else { disconnect(); return }
            if scroll != nil { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let owner = ancestor as? UIScrollView else { return }
            scroll = owner
            offsetObservation = owner.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let overscroll = max(0, -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top))
                    let dragging = scrollView.isDragging
                    if overscroll <= 0 && self.lastOverscroll <= 0 && !self.wasDragging {
                        return
                    }
                    let endedDrag = self.wasDragging && !dragging
                    self.wasDragging = dragging
                    self.lastOverscroll = overscroll
                    self.onOverscroll?(overscroll, dragging)
                    if endedDrag {
                        self.onDragEnded?()
                    }
                }
            }
        }

        func disconnect() {
            offsetObservation?.invalidate()
            offsetObservation = nil
            scroll = nil
            lastOverscroll = 0
            wasDragging = false
        }
    }
}

struct LivePlanningLibraryView: View {
    let onRefresh: (@MainActor () async -> Void)?
    private var activeRefresh: (@MainActor () async -> Void)? {
        isActive && scenePhase == .active && !reviewOnly ? onRefresh : nil
    }

    let places: [Place]
    let isLoading: Bool
    let onOpen: (Place) -> Void
    let onCapture: () -> Void
    let onCapturePhoto: (() -> Void)?
    let onDeletePlace: ((Place) async throws -> Void)?
    let reviewCandidates: [PlaceReviewCandidate]
    let reviewBatchIDs: [UUID]?
    let onOpenReview: (UUID) -> Void
    let onClearReviewBatch: () -> Void
    let sharedQuery: Binding<String>?
    let category: PlaceCategory?
    let city: LiveCityFilter
    let status: PlaceStatus?
    let onSelectCategory: ((PlaceCategory?) -> Void)?
    let onSelectStatus: ((PlaceStatus?) -> Void)?
    let onClearCity: (() -> Void)?
    let onClearFilters: (() -> Void)?
    let reviewOnly: Bool
    let isActive: Bool
    let isSearchBarVisible: Bool
    let onDismissSearch: (() -> Void)?
    let bulkActions: LiveReviewBulkActions?
    let onImportStarterPack: (() -> Void)?
    let isImportingStarterPack: Bool
    let overrideViewMode: LiveSavedViewMode?
    @AppStorage(LiveSavedViewMode.storageKey) private var savedViewModeRaw: String = LiveSavedViewMode.gallery.rawValue
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.liveReviewBulkActions) private var environmentBulkActions
    @Environment(\.scenePhase) private var scenePhase
    @State private var starterPreview: StarterBundle?
    @State private var starterPreviewLanguage: AppLanguage?
    @State private var query = ""
    @State private var removal = LiveSavedGalleryRemovalState()
    @State private var pendingBulkConfirmation: LiveReviewBulkConfirmation?
    @State private var activeBulkOperation: LiveReviewBulkOperationKind?
    @State private var bulkOperationTask: Task<Void, Never>?
    @State private var bulkStatusNotice: String?
    @State private var deletingReviewIDs: Set<UUID> = []
    @FocusState private var searchFocused: Bool

    init(places: [Place], isLoading: Bool, onOpen: @escaping (Place) -> Void,
         onCapture: @escaping () -> Void, onCapturePhoto: (() -> Void)? = nil, onDeletePlace: ((Place) async throws -> Void)? = nil,
         reviewCandidates: [PlaceReviewCandidate] = [],
         reviewBatchIDs: [UUID]? = nil, onOpenReview: @escaping (UUID) -> Void = { _ in },
         onClearReviewBatch: @escaping () -> Void = {}, sharedQuery: Binding<String>? = nil,
         reviewOnly: Bool = false, isActive: Bool = true, isSearchBarVisible: Bool = true,
         onDismissSearch: (() -> Void)? = nil, category: PlaceCategory? = nil,
         city: LiveCityFilter = .all, status: PlaceStatus? = nil,
         onSelectCategory: ((PlaceCategory?) -> Void)? = nil,
         onSelectStatus: ((PlaceStatus?) -> Void)? = nil,
         onClearCity: (() -> Void)? = nil,
         onClearFilters: (() -> Void)? = nil,
         bulkActions: LiveReviewBulkActions? = nil,
         onImportStarterPack: (() -> Void)? = nil,
         isImportingStarterPack: Bool = false,
         overrideViewMode: LiveSavedViewMode? = nil,
         onRefresh: (@MainActor () async -> Void)? = nil) {
        self.onRefresh = onRefresh
        self.places = places
        self.isLoading = isLoading
        self.onOpen = onOpen
        self.onCapture = onCapture
        self.onCapturePhoto = onCapturePhoto
        self.onDeletePlace = onDeletePlace
        self.reviewCandidates = reviewCandidates
        self.reviewBatchIDs = reviewBatchIDs
        self.onOpenReview = onOpenReview
        self.onClearReviewBatch = onClearReviewBatch
        self.sharedQuery = sharedQuery
        self.category = category
        self.city = city
        self.status = status
        self.onSelectCategory = onSelectCategory
        self.onSelectStatus = onSelectStatus
        self.onClearCity = onClearCity
        self.onClearFilters = onClearFilters
        self.reviewOnly = reviewOnly
        self.isActive = isActive
        self.isSearchBarVisible = isSearchBarVisible
        self.onDismissSearch = onDismissSearch
        self.bulkActions = bulkActions
        self.onImportStarterPack = onImportStarterPack
        self.isImportingStarterPack = isImportingStarterPack
        self.overrideViewMode = overrideViewMode
    }

    private var activeViewMode: LiveSavedViewMode {
        overrideViewMode ?? LiveSavedViewMode.resolved(from: savedViewModeRaw)
    }

    private var resolvedBulkActions: LiveReviewBulkActions? { bulkActions ?? environmentBulkActions }

    private var activeQueryBinding: Binding<String> { sharedQuery ?? $query }
    private var searchText: String { activeQueryBinding.wrappedValue }
    private var hasActiveFilters: Bool { city != .all || category != nil || status != nil }
    private var showsSearchField: Bool { reviewOnly || isSearchBarVisible || !searchText.isEmpty }

    private func clearSearch() {
        activeQueryBinding.wrappedValue = ""
        searchFocused = false
        onDismissSearch?()
    }

    private var review: LiveLibraryReviewProjection {
        LiveLibraryReviewProjection(candidates: reviewCandidates, batchIDs: reviewBatchIDs, query: searchText)
    }

    var body: some View {
        let collection = LiveLibraryCollection(places: places, query: searchText, regionID: nil,
                                               category: category, city: city, status: status)
        let pending = review
        VStack(spacing: 12) {
            if showsSearchField {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(EditsPalette.muted)
                        .accessibilityHidden(true)
                    TextField(
                        reviewOnly
                            ? copy("Search name or address", "搜尋名稱或地址", "搜索名称或地址", "名前や住所を検索", "이름 또는 주소 검색")
                            : copy("Search saved places, city, or food…", "搜尋已收藏地點、城市或食物…", "搜索已收藏地点、城市或美食…", "保存済みの場所・都市・グルメを検索…", "저장한 장소, 도시, 음식 검색…"),
                        text: activeQueryBinding,
                        prompt: Text(reviewOnly
                                     ? copy("Search name or address", "搜尋名稱或地址", "搜索名称或地址", "名前や住所を検索", "이름 또는 주소 검색")
                                     : copy("Search saved places, city, or food…", "搜尋已收藏地點、城市或食物…", "搜索已收藏地点、城市或美食…", "保存済みの場所・都市・グルメを検索…", "저장한 장소, 도시, 음식 검색…"))
                            .foregroundColor(EditsPalette.muted)
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(EditsPalette.ink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .accessibilityIdentifier("live.library.search")
                    .savvyInputFeedback()
                    if !searchText.isEmpty || onDismissSearch != nil {
                        Button(action: clearSearch) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(EditsPalette.muted)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copy("Close search", "關閉搜尋", "关闭搜索", "検索を閉じる", "검색 닫기"))
                    }
                }
                .padding(.leading, 14).padding(.trailing, 2).frame(height: 44)
                .background(EditsPalette.searchField, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, reviewOnly ? 0 : 16)
            }

            if !reviewOnly, hasActiveFilters {
                activeSavedFilterSummaryBar
            }

            if reviewOnly {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if reviewBatchIDs == nil {
                            Text(copy("To review", "待確認", "待确认", "確認待ち", "확인 대기"))
                                .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            Text(copy("Check these clues before adding them to Saved.", "確認這些線索後，才會加入收藏。", "确认这些线索后，才会加入收藏。", "これらの手がかりを確認してから保存済みに追加します。", "이 단서들을 확인한 뒤 저장 목록에 추가해요."))
                                .font(.subheadline).foregroundStyle(EditsPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        reviewSection(pending)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                if isLoading && collection.matches.isEmpty {
                    LiveSavedSkeletonGrid(
                        isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                        accessibilityText: copy("Loading saved places", "正在載入收藏", "正在加载收藏", "保存済みの場所を読み込み中", "저장한 장소 불러오는 중")
                    )
                } else if collection.matches.isEmpty {
                    SavedPullToRefreshHost(onRefresh: activeRefresh) {
                        ScrollView {
                            emptyState.padding(.horizontal, 16)
                        }
                        .scrollIndicators(.hidden)
                    }
                } else {
                    switch activeViewMode {
                    case .gallery:
                        editsPhotoGrid(collection)
                    case .cards:
                        LiveSavedPlaceCards(
                            entries: collection.matches,
                            onOpen: onOpen,
                            onDeletePlace: onDeletePlace,
                            onRefresh: activeRefresh
                        )
                    }
                }
            }

            if sharedQuery == nil {
                Button(action: onCapture) {
                    Label(dynamicTypeSize.isAccessibilitySize ? copy("Add", "新增", "添加", "追加", "추가") : copy("Add from a post or screenshot", "從貼文或截圖新增", "从帖子或截图添加", "投稿やスクショから追加", "게시물이나 스크린샷에서 추가"),
                          systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 48)
                        .padding(.horizontal, 16)
                        .foregroundStyle(.white).background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityLabel(copy("Add from a post or screenshot", "從貼文或截圖新增", "从帖子或截图添加", "投稿やスクショから追加", "게시물이나 스크린샷에서 추가"))
                .accessibilityIdentifier("live.library.add")
            }
        }
        .foregroundStyle(EditsPalette.ink)
        .onChange(of: isActive) { _, active in
            if !active {
                searchFocused = false
                removal.disarm()
            }
        }
        .onChange(of: isSearchBarVisible) { _, visible in
            if visible && isActive { searchFocused = true }
            else if !visible { searchFocused = false }
        }
        .onDisappear {
            removal.disarm()
            bulkOperationTask?.cancel()
            bulkOperationTask = nil
            activeBulkOperation = nil
        }
        .alert(copy("Couldn’t remove this place right now. Please try again.",
                    "暫時無法移除這個地點，請稍後再試。", "暂时无法移除该地点，请稍后再试。",
                    "現在この場所を削除できませんでした。もう一度お試しください。",
                    "지금은 이 장소를 삭제할 수 없어요. 다시 시도해 주세요."),
               isPresented: $removal.removalFailed) {}
        .confirmationDialog(
            bulkDialogTitle,
            isPresented: Binding(
                get: { pendingBulkConfirmation != nil },
                set: { if !$0 { pendingBulkConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let confirmation = pendingBulkConfirmation {
                switch confirmation {
                case .saveReady(let candidates):
                    Button(
                        candidates.count == 1
                            ? copy("Save 1 place", "加入 1 個地點", "添加 1 个地点", "1件を保存", "장소 1곳 저장")
                            : copy("Save \(candidates.count) places", "加入 \(candidates.count) 個地點", "添加 \(candidates.count) 个地点", "\(candidates.count)件を保存", "장소 \(candidates.count)곳 저장")
                    ) {
                        pendingBulkConfirmation = nil
                        runBulkSaveReady(candidates)
                    }
                    .accessibilityIdentifier("live.review.bulk.confirmSaveReady")
                case .clearAll(let candidates):
                    Button(
                        copy("Clear all (\(candidates.count))", "全部移除 (\(candidates.count))", "全部移除 (\(candidates.count))", "すべて削除 (\(candidates.count))", "모두 삭제 (\(candidates.count))"),
                        role: .destructive
                    ) {
                        pendingBulkConfirmation = nil
                        runBulkClearAll(candidates)
                    }
                    .accessibilityIdentifier("live.review.bulk.confirmClearAll")
                }
            }
            Button(copy("Cancel", "取消", "取消", "キャンセル", "취소"), role: .cancel) {
                pendingBulkConfirmation = nil
            }
        } message: {
            Text(bulkDialogMessage)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.library")
    }

    private func editsPhotoGrid(_ collection: LiveLibraryCollection) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return SavedPullToRefreshHost(onRefresh: activeRefresh) {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(collection.matches) { entry in
                        editsPhotoCard(entry)
                            .scaleEffect(!reduceMotion && removal.removingID == entry.id ? 0.76 : 1)
                            .opacity(removal.removingID == entry.id ? 0 : 1)
                            .allowsHitTesting(removal.removingID != entry.id)
                            .disabled(removal.removingID == entry.id)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.34), value: places.count)
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func editsPhotoCard(_ entry: LiveLibraryCollection.Entry) -> some View {
        let title = entry.place.name.isEmpty ? copy("Untitled saved place", "未命名收藏", "未命名收藏", "名称未設定の場所", "이름 없는 저장 장소") : entry.place.name
        let isVisited = entry.place.status == .visited
        let showTrash = removal.showsTrash(for: entry.id, isVisited: isVisited)
        let coverSource = LiveSavedPlaceCoverSource.resolve(entry.place)
        let sourceImageLabel: String? = if coverSource.isPostPreview {
            copy("Original post preview", "原文預覽圖片", "原帖预览图片", "元投稿のプレビュー画像", "원본 게시물 미리보기")
        } else if coverSource.isSavedSource {
            copy("Saved source image", "收藏來源圖片", "收藏来源图片", "保存した元画像", "저장한 출처 이미지")
        } else {
            nil
        }
        let accessibilitySummary = [
            title,
            entry.location.isEmpty ? nil : entry.location,
            sourceImageLabel,
        ].compactMap { $0 }.joined(separator: language.localized(
            english: ", ",
            traditionalChinese: "，",
            simplifiedChinese: "，",
            japanese: "、",
            korean: ", "
        ))
        return Button {
            SaveHaptics.tap()
            removal.disarm()
            onOpen(entry.place)
        } label: {
            Color.clear
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    LiveSavedPlaceCover(place: entry.place)
                        .clipped()
                        .overlay(Color.black.opacity(isVisited ? 0 : 0.12))
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.18), .black.opacity(0.68)],
                        startPoint: .center, endPoint: .bottom
                    )
                }
                .overlay(alignment: .topLeading) {
                    if let sourceImageLabel {
                        Label(sourceImageLabel, systemImage: "link")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.56), in: Capsule())
                            .padding(.leading, 8)
                            .padding(.top, 8)
                            .padding(.trailing, 40)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)
                        if !entry.location.isEmpty {
                            Text(entry.location)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .savvyPressFeedback()
        .accessibilityLabel(accessibilitySummary)
        .accessibilityValue(isVisited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"))
        .accessibilityIdentifier("live.library.place.\(entry.id.uuidString)")
        .overlay(alignment: .topTrailing) {
            let symbol = isVisited ? "checkmark.circle.fill" : (showTrash ? "trash.fill" : "bookmark.fill")
            let badge = Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 24, height: 24)
                .background(showTrash ? Color.red : .black.opacity(0.42), in: Circle())
                .scaleEffect(showTrash && !reduceMotion ? 1.16 : 1)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: showTrash)
                .padding(8)
            if !isVisited, let onDeletePlace {
                Button {
                    var next = removal
                    switch next.tapBadge(for: entry.id, isVisited: isVisited) {
                    case .ignore:
                        return
                    case .armed:
                        SaveHaptics.tap()
                        removal = next
                    case .beginRemoval:
                        // Finish the exit before the optimistic delete removes this grid cell.
                        withAnimation(.easeIn(duration: reduceMotion ? 0.12 : 0.24)) {
                            removal = next
                        } completion: {
                            removal.beginDeletionRequest()
                            Task {
                                var failed = false
                                var cancelled = false
                                do {
                                    try await onDeletePlace(entry.place)
                                } catch is CancellationError {
                                    cancelled = true
                                } catch {
                                    failed = true
                                }
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                    removal.finishDeletion(failed: failed, isCancelled: cancelled)
                                }
                            }
                        }
                    }
                } label: {
                    badge.frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .disabled(removal.removingID != nil)
                .accessibilityLabel((showTrash
                    ? copy("Remove from Saved", "取消收藏", "取消收藏", "保存から削除", "저장 취소")
                    : copy("Show remove button", "顯示移除按鈕", "显示移除按钮", "削除ボタンを表示", "삭제 버튼 표시")) + ", " + title)
                .accessibilityIdentifier("live.library.\(showTrash ? "trash" : "bookmark").\(entry.id.uuidString)")
                .onDisappear {
                    removal.disarmIfMatching(entry.id)
                }
            } else {
                badge.accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }

    private func reviewSection(_ projection: LiveLibraryReviewProjection) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            if reviewBatchIDs != nil {
                Text(copy("To review", "待確認", "待确认", "確認待ち", "확인 대기"))
                    .font(.headline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("live.library.review.heading")
                VStack(alignment: .leading, spacing: 4) {
                    Label(copy("This capture · review before saving", "本次線索 · 確認後才會收藏", "本次线索 · 确认后才会收藏", "今回の取り込み・確認してから保存", "이번 수집 · 확인 후 저장"), systemImage: "magnifyingglass")
                        .font(.subheadline).foregroundStyle(EditsPalette.muted)
                    Button(copy("Show all to review", "顯示全部待確認", "显示全部待确认", "確認待ちをすべて表示", "확인 대기 모두 보기")) {
                        SaveHaptics.tap()
                        onClearReviewBatch()
                    }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44).foregroundStyle(EditsPalette.ink)
                        .accessibilityIdentifier("live.library.review.showAll")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live.library.review.batch")
            }
            if let bulkStatusNotice, !bulkStatusNotice.isEmpty {
                Text(bulkStatusNotice)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("live.review.bulk.status")
            }
            if projection.matches.isEmpty {
                if isLoading {
                    Text(copy("Loading clues…", "載入線索…", "正在加载线索…", "手がかりを読み込み中…", "단서 불러오는 중…"))
                        .font(.subheadline).foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.library.review.empty")
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: projection.emptyState == .noSearchMatches ? "magnifyingglass" : "tray")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(EditsPalette.muted)
                            .frame(width: 72, height: 72)
                            .background(EditsPalette.activePill, in: Circle())
                            .accessibilityHidden(true)

                        Text(reviewEmptyCopy(projection.emptyState))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        if projection.emptyState == .nonePending {
                            Text(copy(
                                "Share a post or link from IG, Threads, or Google Maps to review places here.",
                                "分享 IG、Threads 或 Google Maps 貼文與連結後，待確認地點會出現在這裡。",
                                "分享 IG、Threads 或 Google Maps 帖子与链接后，待确认地点会出现在这里。",
                                "IG・Threads・Google Maps の投稿やリンクを共有すると、確認待ちの場所がここに届きます。",
                                "IG, Threads 또는 Google Maps 게시물이나 링크를 공유하면 확인할 장소가 여기에 모여요."
                            ))
                                .font(.subheadline)
                                .foregroundStyle(EditsPalette.muted)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)

                            Button {
                                SaveHaptics.tap()
                                onCapture()
                            } label: {
                                Label(
                                    copy("Paste a link", "貼上連結", "粘贴链接", "リンクを貼り付け", "링크 붙여넣기"),
                                    systemImage: "link.badge.plus"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 20)
                                .frame(minHeight: 48)
                                .background(EditsPalette.ink, in: Capsule())
                            }
                            .savvyPressFeedback(prominent: true)
                            .padding(.top, 4)
                            .accessibilityIdentifier("live.library.review.emptyCapture")
                        } else if projection.emptyState == .noSearchMatches {
                            Button(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"), action: clearSearch)
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44).foregroundStyle(EditsPalette.ink)
                                .accessibilityIdentifier("live.library.review.clearSearch")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .padding(.horizontal, 16)
                    .modifier(LiveLibraryCard())
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("live.library.review.empty")
                }
            } else {
                if reviewOnly, resolvedBulkActions != nil {
                    reviewBulkActionBar(matches: projection.matches)
                }
                if projection.matches.contains(where: \.isUnplacedInbox) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityIdentifier("saves.unplaced")
                }
                ForEach(projection.matches) { candidate in
                    let id = candidate.id
                    let isDeleting = deletingReviewIDs.contains(id)
                    let rowDisabled = activeBulkOperation != nil || isDeleting
                    let rowIdentifier = candidate.isUnplacedInbox
                        ? "saves.unplaced.row.\(id.uuidString)"
                        : "live.library.review.\(id.uuidString)"
                    if resolvedBulkActions != nil {
                        HStack(spacing: 4) {
                            Button { onOpenReview(id) } label: {
                                LiveLibraryReviewRow(candidate: candidate, embedsCardChrome: false)
                            }
                            .savvyPressFeedback()
                            .disabled(rowDisabled)
                            .accessibilityHint(copy("Open this clue to check it before saving", "打開線索，確認後才會收藏", "打开线索，确认后才会收藏", "この手がかりを開いて保存前に確認します", "이 단서를 열어 저장 전에 확인하세요"))
                            .accessibilityIdentifier(rowIdentifier)

                            Button {
                                deleteSingleReviewCandidate(candidate)
                            } label: {
                                Group {
                                    if isDeleting {
                                        ProgressView()
                                            .controlSize(.small)
                                            .tint(EditsPalette.muted)
                                    } else {
                                        Image(systemName: "trash")
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(EditsPalette.muted)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(rowDisabled)
                            .padding(.trailing, 8)
                            .accessibilityLabel(copy("Remove from To review", "從待確認移除", "从待确认移除", "確認待ちから削除", "확인 대기에서 삭제"))
                            .accessibilityIdentifier("live.review.delete.\(id.uuidString)")
                        }
                        .modifier(LiveLibraryCard())
                        .opacity(isDeleting ? 0.55 : 1)
                        .contextMenu {
                            Button(role: .destructive) {
                                deleteSingleReviewCandidate(candidate)
                            } label: {
                                Label(
                                    copy("Remove from To review", "從待確認移除", "从待确认移除", "確認待ちから削除", "확인 대기에서 삭제"),
                                    systemImage: "trash"
                                )
                            }
                        }
                    } else {
                        Button { onOpenReview(id) } label: { LiveLibraryReviewRow(candidate: candidate) }
                            .savvyPressFeedback()
                            .disabled(rowDisabled)
                            .accessibilityHint(copy("Open this clue to check it before saving", "打開線索，確認後才會收藏", "打开线索，确认后才會收藏", "この手がかりを開いて保存前に確認します", "이 단서를 열어 저장 전에 확인하세요"))
                            .accessibilityIdentifier(rowIdentifier)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.library.review")
    }

    @ViewBuilder
    private func reviewBulkActionBar(matches: [PlaceReviewCandidate]) -> some View {
        let ready = LiveReviewBulkActionPolicy.readyToSave(in: matches)
        let clearable = LiveReviewBulkActionPolicy.clearable(in: matches)
        let isBusy = activeBulkOperation != nil || !deletingReviewIDs.isEmpty
        if !clearable.isEmpty {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if !ready.isEmpty {
                    Button {
                        SaveHaptics.tap()
                        bulkStatusNotice = nil
                        pendingBulkConfirmation = .saveReady(ready)
                    } label: {
                        HStack(spacing: 6) {
                            if activeBulkOperation == .saveReady {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            Text(copy("Save ready (\(ready.count))", "全部加入收藏 (\(ready.count))", "全部加入收藏 (\(ready.count))", "確認済みを保存 (\(ready.count))", "준비된 장소 저장 (\(ready.count))"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil)
                        .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .disabled(isBusy)
                    .opacity(isBusy && activeBulkOperation != .saveReady ? 0.45 : 1)
                    .accessibilityIdentifier("live.review.bulk.saveReady")
                }

                Button {
                    SaveHaptics.warning()
                    bulkStatusNotice = nil
                    pendingBulkConfirmation = .clearAll(clearable)
                } label: {
                    HStack(spacing: 6) {
                        if activeBulkOperation == .clearAll {
                            ProgressView()
                                .controlSize(.small)
                                .tint(EditsPalette.ink)
                        } else {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text(copy("Clear all", "全部移除", "全部移除", "すべて削除", "모두 삭제"))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil)
                    .background(EditsPalette.activePill, in: Capsule())
                }
                .savvyPressFeedback()
                .disabled(isBusy)
                .opacity(isBusy && activeBulkOperation != .clearAll ? 0.45 : 1)
                .accessibilityIdentifier("live.review.bulk.clearAll")

                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.review.bulk.bar")
        }
    }

    private var bulkDialogTitle: String {
        switch pendingBulkConfirmation {
        case .saveReady(let candidates):
            candidates.count == 1
                ? copy("Add 1 ready place to Saved?", "將 1 個已準備好的地點加入收藏？", "将 1 个已准备好的地点加入收藏？", "準備できた1件を保存済みに追加しますか？", "준비된 장소 1곳을 저장 목록에 추가할까요?")
                : copy("Add \(candidates.count) ready places to Saved?", "將 \(candidates.count) 個已準備好的地點加入收藏？", "将 \(candidates.count) 个已准备好的地点加入收藏？", "準備できた\(candidates.count)件を保存済みに追加しますか？", "준비된 장소 \(candidates.count)곳을 저장 목록에 추가할까요?")
        case .clearAll(let candidates):
            candidates.count == 1
                ? copy("Remove 1 clue from To review?", "從待確認移除 1 筆線索？", "从待确认移除 1 条线索？", "確認待ちから1件の手がかりを削除しますか？", "확인 대기에서 단서 1건을 삭제할까요?")
                : copy("Remove all \(candidates.count) clues from To review?", "從待確認移除全部 \(candidates.count) 筆線索？", "从待确认移除全部 \(candidates.count) 条线索？", "確認待ちの\(candidates.count)件をすべて削除しますか？", "확인 대기의 단서 \(candidates.count)건을 모두 삭제할까요?")
        case nil:
            ""
        }
    }

    private var bulkDialogMessage: String {
        switch pendingBulkConfirmation {
        case .saveReady:
            copy(
                "Only clues with verified locations will be added to your Saved places and map.",
                "只會將已有明確地點的線索加入你的收藏與地圖，其他線索會保留在待確認。",
                "只会将已有明确地点的线索加入你的收藏与地图，其他线索会保留在待确认。",
                "場所が確定している手がかりのみが保存済みとマップに追加されます。その他は確認待ちに残ります。",
                "위치가 확인된 단서만 저장 목록과 지도에 추가되며, 나머지는 확인 대기에 남아요."
            )
        case .clearAll:
            copy(
                "These unconfirmed clues will be removed from To review. Your Saved places will not change.",
                "這些未確認的線索會從待確認移除，已收藏的地點不會受影響。",
                "这些未确认的线索会从待确认移除，已收藏的地点不会受影响。",
                "未確認の手がかりは確認待ちから削除されます。保存済みの場所には影響しません。",
                "미확인 단서만 확인 대기에서 삭제되며, 이미 저장한 장소는 그대로 유지돼요."
            )
        case nil:
            ""
        }
    }

    private func runBulkSaveReady(_ candidates: [PlaceReviewCandidate]) {
        guard activeBulkOperation == nil, deletingReviewIDs.isEmpty, let actions = resolvedBulkActions, !candidates.isEmpty else { return }
        activeBulkOperation = .saveReady
        bulkStatusNotice = nil
        bulkOperationTask = Task { @MainActor in
            defer {
                activeBulkOperation = nil
                bulkOperationTask = nil
            }
            let summary = await LiveReviewBulkActionPolicy.executeSaveReady(
                candidates,
                sessionIsCurrent: actions.sessionIsCurrent,
                saveCandidate: actions.saveCandidate
            )
            if summary.hitFreeLimit {
                SaveHaptics.warning()
                let savedPhrase = summary.succeeded == 1 ? "Saved 1 place." : "Saved \(summary.succeeded) places."
                bulkStatusNotice = copy(
                    summary.succeeded > 0
                        ? "\(savedPhrase) Free \(SAVEProAccessPolicy.freeSavedPlaceLimit)-place limit reached; remaining clues stay in To review."
                        : "Free \(SAVEProAccessPolicy.freeSavedPlaceLimit)-place limit reached. Remaining clues stay in To review.",
                    summary.succeeded > 0
                        ? "已加入 \(summary.succeeded) 個地點。已達免費 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個上限，其餘線索保留在待確認。"
                        : "已達免費 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個上限，線索保留在待確認。",
                    summary.succeeded > 0
                        ? "已添加 \(summary.succeeded) 个地点。已达免费 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个上限，其余线索保留在待确认。"
                        : "已达免费 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个上限，线索保留在待确认。",
                    summary.succeeded > 0
                        ? "\(summary.succeeded)件を保存しました。無料枠の\(SAVEProAccessPolicy.freeSavedPlaceLimit)件に達したため、残りの手がかりは確認待ちに残ります。"
                        : "無料枠の\(SAVEProAccessPolicy.freeSavedPlaceLimit)件に達しました。手がかりは確認待ちに残ります。",
                    summary.succeeded > 0
                        ? "\(summary.succeeded)곳을 저장했어요. 무료 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 한도에 도달해 나머지 단서는 확인 대기에 남아요."
                        : "무료 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 한도에 도달했어요. 단서는 확인 대기에 남아요."
                )
            } else if summary.failed > 0 {
                SaveHaptics.warning()
                bulkStatusNotice = copy(
                    "Saved \(summary.succeeded) of \(summary.attempted). \(summary.failed) stayed in To review.",
                    "已加入 \(summary.succeeded)／\(summary.attempted) 個地點，另有 \(summary.failed) 筆保留在待確認。",
                    "已添加 \(summary.succeeded)/\(summary.attempted) 个地点，另有 \(summary.failed) 条保留在待确认。",
                    "\(summary.attempted)件中\(summary.succeeded)件を保存しました。\(summary.failed)件は確認待ちに残っています。",
                    "\(summary.attempted)곳 중 \(summary.succeeded)곳을 저장했고, \(summary.failed)건은 확인 대기에 남았어요."
                )
            } else if summary.succeeded > 0 {
                SaveHaptics.stamp()
                bulkStatusNotice = copy(
                    summary.succeeded == 1 ? "Added 1 place to Saved." : "Added \(summary.succeeded) places to Saved.",
                    "已將 \(summary.succeeded) 個地點加入收藏。",
                    "已将 \(summary.succeeded) 个地点加入收藏。",
                    "\(summary.succeeded)件を保存済みに追加しました。",
                    "\(summary.succeeded)곳을 저장 목록에 추가했어요."
                )
            }
        }
    }

    private func deleteSingleReviewCandidate(_ candidate: PlaceReviewCandidate) {
        guard activeBulkOperation == nil,
              !deletingReviewIDs.contains(candidate.id),
              let actions = resolvedBulkActions,
              actions.sessionIsCurrent() else { return }
        SaveHaptics.warning()
        bulkStatusNotice = nil
        deletingReviewIDs.insert(candidate.id)
        Task { @MainActor in
            defer { deletingReviewIDs.remove(candidate.id) }
            guard actions.sessionIsCurrent() else { return }
            do {
                try await actions.rejectCandidate(candidate)
            } catch is CancellationError {
                return
            } catch {
                bulkStatusNotice = copy(
                    "Couldn't remove this clue. Please try again.",
                    "暫時無法移除這筆線索，請稍後再試。",
                    "暂时无法移除这条线索，请稍后再试。",
                    "この手がかりを削除できませんでした。もう一度お試しください。",
                    "이 단서를 삭제하지 못했어요. 다시 시도해 주세요."
                )
            }
        }
    }

    private func runBulkClearAll(_ candidates: [PlaceReviewCandidate]) {
        guard activeBulkOperation == nil, deletingReviewIDs.isEmpty, let actions = resolvedBulkActions, !candidates.isEmpty else { return }
        activeBulkOperation = .clearAll
        bulkStatusNotice = nil
        bulkOperationTask = Task { @MainActor in
            defer {
                activeBulkOperation = nil
                bulkOperationTask = nil
            }
            let summary = await LiveReviewBulkActionPolicy.executeClearAll(
                candidates,
                sessionIsCurrent: actions.sessionIsCurrent,
                rejectCandidate: actions.rejectCandidate
            )
            if summary.failed > 0 {
                bulkStatusNotice = copy(
                    "Removed \(summary.succeeded) of \(summary.attempted). \(summary.failed) couldn't be removed.",
                    "已移除 \(summary.succeeded)／\(summary.attempted) 筆線索，另有 \(summary.failed) 筆未能移除。",
                    "已移除 \(summary.succeeded)/\(summary.attempted) 条线索，另有 \(summary.failed) 条未能移除。",
                    "\(summary.attempted)件中\(summary.succeeded)件を削除しました。\(summary.failed)件は削除できませんでした。",
                    "\(summary.attempted)건 중 \(summary.succeeded)건을 삭제했고, \(summary.failed)건은 삭제하지 못했어요."
                )
            }
        }
    }

    private func reviewEmptyCopy(_ state: LiveLibraryReviewProjection.EmptyState?) -> String {
        switch state {
        case .nonePending: copy("No clues waiting for review.", "目前沒有待確認的線索。", "目前没有待确认的线索。", "確認待ちの手がかりはありません。", "확인 대기 중인 단서가 없어요.")
        case .batchReviewed: copy("No clues from this capture are waiting for review.", "這次線索目前沒有待確認項目。", "这次线索目前没有待确认项目。", "今回の取り込みに確認待ちの手がかりはありません。", "이번 수집에서 확인 대기 중인 단서가 없어요.")
        case .noSearchMatches: copy("No matching clues. Try another name or address.", "沒有符合的線索，試試其他名稱或地址。", "没有符合的线索，试试其他名称或地址。", "一致する手がかりがありません。別の名前や住所をお試しください。", "일치하는 단서가 없어요. 다른 이름이나 주소를 시도해 보세요.")
        case nil: ""
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if places.isEmpty {
            LiveStarterEmptyStateCard(
                title: copy("Save your first place", "存下你的第一個地方", "存下你的第一个地方", "最初の場所を保存", "첫 장소 저장하기"),
                subtitle: starterPreview.map { bundle in
                    let city = bundle.cityLabel
                    let names = bundle.places.prefix(3).map(\.name).joined(separator: " · ")
                    return copy("Picks for \(city)", "\(city)精選", "\(city)精选", "\(city)のおすすめ", "\(city) 추천") + " · " + names
                } ?? copy(
                    "Start with a link, a photo or a few local picks.",
                    "從貼文連結、照片或城市精選開始。", "从帖子链接、照片或城市精选开始。",
                    "リンク、写真、街のおすすめから選びましょう。", "링크, 사진 또는 도시 추천으로 시작하세요."
                ),
                onCapture: onCapture,
                onImportStarterPack: onImportStarterPack,
                isImportingStarterPack: isImportingStarterPack,
                onCapturePhoto: onCapturePhoto
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.library.emptyStarter")
            .task(id: isActive && scenePhase == .active ? language.language : nil) {
                guard isActive, scenePhase == .active, onImportStarterPack != nil else { return }
                let appLanguage = language.language
                if starterPreviewLanguage != appLanguage {
                    starterPreview = nil
                    starterPreviewLanguage = nil
                }
                let locator = StarterBundleCityLocator()
                guard locator.isAuthorized else {
                    starterPreview = nil
                    starterPreviewLanguage = nil
                    return
                }
                guard case .success(let city) = await locator.resolveCurrentCity(language: appLanguage),
                      !Task.isCancelled else { return }
                await CanonicalSocialConsensusStore.shared.waitForBundledSnapshot()
                guard !Task.isCancelled else { return }
                guard locator.isAuthorized else {
                    starterPreview = nil
                    starterPreviewLanguage = nil
                    return
                }
                starterPreview = SavvyStarterBundleService.shared.preview(
                    for: city, cities: StarterBundleCityPreset.defaults, language: appLanguage
                )
                starterPreviewLanguage = appLanguage
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.title2).foregroundStyle(EditsPalette.muted)
                    .accessibilityHidden(true)
                Text(copy("No matching saved places", "沒有符合的收藏", "没有符合的收藏", "一致する保存済みの場所がありません", "일치하는 저장된 장소가 없어요"))
                    .font(.headline.weight(.bold)).foregroundStyle(EditsPalette.ink)
                Text(copy("Try another keyword or clear the filters above.", "試試其他關鍵字，或清除上方的篩選條件。", "试试其他关键词，或清除上方的筛选条件。", "別のキーワードを試すか、上のフィルターをクリアしてください。", "다른 검색어를 입력하거나 위 필터를 지워 보세요."))
                    .font(.subheadline).foregroundStyle(EditsPalette.muted)
                if !searchText.isEmpty {
                    Button(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"), action: clearSearch)
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44).foregroundStyle(EditsPalette.ink)
                }
                if hasActiveFilters, let onClearFilters {
                    Button(copy("Clear filters", "清除篩選", "清除筛选", "フィルターをクリア", "필터 지우기"), action: onClearFilters)
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44).foregroundStyle(EditsPalette.ink)
                        .accessibilityIdentifier("live.library.clearFilters")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(LiveLibraryCard())
        }
    }


    @ViewBuilder
    private var activeSavedFilterSummaryBar: some View {
        var parts: [String] = []
        if city != .all {
            parts.append(city.displayName(language: language.language))
        }
        if let status {
            parts.append(status == .visited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"))
        }
        if let category {
            parts.append(category.displayName(language: language.language))
        }
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                Text(parts.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                if let onClearFilters {
                    onClearFilters()
                } else {
                    onClearCity?()
                    onSelectStatus?(nil)
                    onSelectCategory?(nil)
                }
            } label: {
                Text(copy("Clear", "清除", "清除", "クリア", "지우기"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(EditsPalette.ink, in: Capsule())
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.library.activeFilters.clear")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.library.activeFilters")
    }

    @ViewBuilder
    private var savedCategoryTileRow: some View {
        let isAllSelected = category == nil && status == nil
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                editsFilterTile(title: copy("All", "全部", "全部", "すべて", "전체"),
                                symbol: isAllSelected ? "bookmark.fill" : "bookmark",
                                isSelected: isAllSelected,
                                id: "live.filter.status.all") {
                    onSelectCategory?(nil); onSelectStatus?(nil)
                }
                editsFilterTile(title: copy("Want", "想去", "想去", "行きたい", "가고 싶음"),
                                symbol: status == .wantToGo && category == nil ? "heart.fill" : "heart",
                                isSelected: status == .wantToGo && category == nil,
                                id: "live.filter.status.wantToGo") {
                    onSelectCategory?(nil); onSelectStatus?(.wantToGo)
                }
                editsFilterTile(title: copy("Visited", "去過", "去过", "訪問済み", "방문함"),
                                symbol: status == .visited && category == nil ? "checkmark.circle.fill" : "checkmark.circle",
                                isSelected: status == .visited && category == nil,
                                id: "live.filter.status.visited") {
                    onSelectCategory?(nil); onSelectStatus?(.visited)
                }
                ForEach([PlaceCategory.food, .cafe, .bar, .attraction, .shopping], id: \.self) { option in
                    editsFilterTile(title: option.displayName(language: language.language),
                                    symbol: option.iconName,
                                    isSelected: category == option,
                                    id: "live.filter.category.\(option.rawValue)") {
                        onSelectStatus?(nil); onSelectCategory?(option)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.filter.category")
    }

    private func editsFilterTile(title: String, symbol: String, isSelected: Bool, id: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 76, height: 52)
                    .background(EditsPalette.tile, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(EditsPalette.ink, lineWidth: 1.5)
                        }
                    }
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.muted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

/// Ephemeral capture identity survives exact-search presentation, but not dismissal or a new capture.
struct LiveCaptureSession: Equatable {
    let id = UUID()
    let candidateIDs: [UUID]

    func allowsCompletion(current: Self?, startedRouteID: String?, currentRouteID: String?) -> Bool {
        id == current?.id && startedRouteID != nil && startedRouteID == currentRouteID
    }

    @MainActor
    func next(after confirmedID: UUID?, candidates: [PlaceReviewCandidate]) -> PlaceReviewCandidate? {
        LiveCaptureResultSelection.candidates(ids: candidateIDs, from: candidates).first { $0.id != confirmedID }
    }
}

/// Only current capture IDs become cards. This projection never confirms or persists a place.
@MainActor
enum LiveCaptureResultSelection {
    static func candidates(ids: [UUID], from candidates: [PlaceReviewCandidate]) -> [PlaceReviewCandidate] {
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }.compactMap { byID[$0] }
            .filter(LiveLibraryReviewProjection.isPending)
    }
}

/// Read-only projection, shared with focused tests. Saved status filters never enter this path.
@MainActor
struct LiveLibraryReviewProjection {
    enum EmptyState: Equatable { case nonePending, batchReviewed, noSearchMatches }
    let eligible: [PlaceReviewCandidate]
    let matches: [PlaceReviewCandidate]
    let emptyState: EmptyState?

    init(candidates: [PlaceReviewCandidate], batchIDs: [UUID]?, query: String) {
        eligible = candidates.filter(Self.isPending).sorted(by: PlaceReviewCandidate.newestFirst)
        let ids = batchIDs.map { Set($0) }
        let scoped = eligible.filter { ids?.contains($0.id) ?? true }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = scoped.filter {
            text.isEmpty || $0.name.localizedStandardContains(text) || $0.address.localizedStandardContains(text)
        }
        if scoped.isEmpty { emptyState = batchIDs == nil ? .nonePending : .batchReviewed }
        else { emptyState = matches.isEmpty ? .noSearchMatches : nil }
    }

    static func isPending(_ candidate: PlaceReviewCandidate) -> Bool {
        ["review", "needs_more_evidence", "source_only"].contains(candidate.status)
            && candidate.replacementCandidateIDs.isEmpty
    }
}

struct LiveReviewBulkActions: Sendable {
    let saveCandidate: @MainActor @Sendable (PlaceReviewCandidate) async throws -> Place
    let rejectCandidate: @MainActor @Sendable (PlaceReviewCandidate) async throws -> Void
    let sessionIsCurrent: @MainActor @Sendable () -> Bool
}

private struct LiveReviewBulkActionsKey: EnvironmentKey {
    static let defaultValue: LiveReviewBulkActions? = nil
}

extension EnvironmentValues {
    var liveReviewBulkActions: LiveReviewBulkActions? {
        get { self[LiveReviewBulkActionsKey.self] }
        set { self[LiveReviewBulkActionsKey.self] = newValue }
    }
}

private enum LiveReviewBulkOperationKind: Equatable {
    case saveReady
    case clearAll
}

private enum LiveReviewBulkConfirmation {
    case saveReady([PlaceReviewCandidate])
    case clearAll([PlaceReviewCandidate])
}

struct LiveReviewBulkExecutionSummary: Equatable, Sendable {
    var attempted: Int
    var succeeded: Int
    var failed: Int
    var hitFreeLimit: Bool
    var stoppedForSessionChange: Bool
}

/// Pure eligibility and sequential batch execution policy for bulk Review actions.
/// Preserves the DESIGN.md boundary: never admits source-only, analysis-pending,
/// unplaced/capped, needs-more-evidence, replaced, blank-name, or unlocated clues
/// into bulk confirmation.
@MainActor
enum LiveReviewBulkActionPolicy {
    static func isReadyToSave(_ candidate: PlaceReviewCandidate) -> Bool {
        guard LiveLibraryReviewProjection.isPending(candidate),
              candidate.status == "review",
              !candidate.isAnalysisPending,
              !candidate.isUnplacedInbox,
              candidate.hasSavableLocation,
              !candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
    }

    static func readyToSave(in candidates: [PlaceReviewCandidate]) -> [PlaceReviewCandidate] {
        var seen = Set<UUID>()
        return candidates.filter { candidate in
            guard seen.insert(candidate.id).inserted else { return false }
            return isReadyToSave(candidate)
        }
    }

    static func clearable(in candidates: [PlaceReviewCandidate]) -> [PlaceReviewCandidate] {
        var seen = Set<UUID>()
        return candidates.filter { candidate in
            guard seen.insert(candidate.id).inserted else { return false }
            return LiveLibraryReviewProjection.isPending(candidate)
        }
    }

    static func executeSaveReady(
        _ candidates: [PlaceReviewCandidate],
        sessionIsCurrent: @MainActor () -> Bool,
        saveCandidate: @MainActor (PlaceReviewCandidate) async throws -> Place
    ) async -> LiveReviewBulkExecutionSummary {
        let targets = readyToSave(in: candidates)
        var summary = LiveReviewBulkExecutionSummary(
            attempted: targets.count,
            succeeded: 0,
            failed: 0,
            hitFreeLimit: false,
            stoppedForSessionChange: false
        )
        for candidate in targets {
            if Task.isCancelled || !sessionIsCurrent() {
                summary.stoppedForSessionChange = true
                break
            }
            do {
                _ = try await saveCandidate(candidate)
                summary.succeeded += 1
            } catch SavePlaceLimitError.parkedInUnplacedInbox {
                summary.hitFreeLimit = true
                break
            } catch is CancellationError {
                summary.stoppedForSessionChange = true
                break
            } catch {
                summary.failed += 1
            }
        }
        return summary
    }

    static func executeClearAll(
        _ candidates: [PlaceReviewCandidate],
        sessionIsCurrent: @MainActor () -> Bool,
        rejectCandidate: @MainActor (PlaceReviewCandidate) async throws -> Void
    ) async -> LiveReviewBulkExecutionSummary {
        let targets = clearable(in: candidates)
        var summary = LiveReviewBulkExecutionSummary(
            attempted: targets.count,
            succeeded: 0,
            failed: 0,
            hitFreeLimit: false,
            stoppedForSessionChange: false
        )
        for candidate in targets {
            if Task.isCancelled || !sessionIsCurrent() {
                summary.stoppedForSessionChange = true
                break
            }
            do {
                try await rejectCandidate(candidate)
                summary.succeeded += 1
            } catch is CancellationError {
                summary.stoppedForSessionChange = true
                break
            } catch {
                summary.failed += 1
            }
        }
        return summary
    }
}

@MainActor
enum LiveLibraryReviewState: Equatable {
    case analysisPending, sourceClue, possiblePlace, unplaced

    init(_ candidate: PlaceReviewCandidate) {
        if candidate.isUnplacedInbox { self = .unplaced }
        else if candidate.isAnalysisPending { self = .analysisPending }
        else if candidate.status == "source_only" || !candidate.hasSavableLocation { self = .sourceClue }
        else { self = .possiblePlace }
    }

    var symbol: String {
        switch self {
        case .analysisPending: "clock"
        case .sourceClue: "link"
        case .possiblePlace: "mappin.and.ellipse"
        case .unplaced: "tray"
        }
    }

    @MainActor func title(_ language: AppLanguageSettings) -> String {
        switch self {
        case .analysisPending: language.localized(
            english: "Analysis pending",
            traditionalChinese: "分析待完成",
            simplifiedChinese: "分析待完成",
            japanese: "解析待ち",
            korean: "분석 대기 중"
        )
        case .sourceClue: language.localized(
            english: "Source clue · exact place needed",
            traditionalChinese: "來源線索 · 尚待找出地點",
            simplifiedChinese: "来源线索 · 尚待找出地点",
            japanese: "元の手がかり・場所の特定が必要",
            korean: "출처 단서 · 정확한 장소 확인 필요"
        )
        case .possiblePlace: language.localized(
            english: "Possible place · review before saving",
            traditionalChinese: "可能的地點 · 確認後才會收藏",
            simplifiedChinese: "可能的地点 · 确认后才会收藏",
            japanese: "候補の場所・確認してから保存",
            korean: "후보 장소 · 확인 후 저장"
        )
        case .unplaced: language.localized(
            english: "Unplaced · not on your map yet",
            traditionalChinese: "暫未放入 · 尚未加入你的地圖",
            simplifiedChinese: "暂未放入 · 尚未加入你的地图",
            japanese: "未配置・まだマップに追加されていません",
            korean: "미배치 · 아직 지도에 없음"
        )
        }
    }
}

@MainActor
private struct LiveLibraryReviewRow: View {
    let candidate: PlaceReviewCandidate
    var embedsCardChrome: Bool = true
    @Environment(\.appLanguageSettings) private var language
    private var state: LiveLibraryReviewState { LiveLibraryReviewState(candidate) }

    var body: some View {
        let row = HStack(alignment: .top, spacing: 14) {
            Image(systemName: state.symbol).font(.title3)
                .foregroundStyle(EditsPalette.ink).frame(width: 44, height: 44)
                .background(EditsPalette.activePill, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(candidate.name.isEmpty ? language.localized(
                    english: "Untitled clue",
                    traditionalChinese: "未命名線索",
                    simplifiedChinese: "未命名线索",
                    japanese: "無題の手がかり",
                    korean: "제목 없는 단서"
                ) : candidate.name)
                    .font(.headline.weight(.semibold)).foregroundStyle(EditsPalette.ink)
                Text(state.title(language)).font(.caption.weight(.medium))
                    .foregroundStyle(EditsPalette.muted)
                if !candidate.address.isEmpty {
                    Text(candidate.address).font(.subheadline).foregroundStyle(EditsPalette.muted)
                }
                if let handle = SaveSourceHandle.resolved(candidate.sourceHandle) {
                    Text(handle).font(.caption).foregroundStyle(EditsPalette.muted)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            Image(systemName: "chevron.right").font(.system(.caption, weight: .semibold))
                .foregroundStyle(EditsPalette.muted).padding(.top, 4).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(.vertical, 16)
        .padding(.leading, 16)
        .padding(.trailing, embedsCardChrome ? 16 : 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)

        if embedsCardChrome {
            row.modifier(LiveLibraryCard())
        } else {
            row
        }
    }
}

/// Privacy-safe shareable profile summary derived strictly from real confirmed saved places.
/// Never exports private notes, exact coordinates, source URLs, account subjects, or auth tokens.
enum LiveProfileShareSummary {
    static func sanitizedName(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(collapsed.prefix(60))
    }

    static func text(places: [Place], language: AppLanguage) -> String {
        let sorted = places.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString
        }
        guard !sorted.isEmpty else {
            return language.localized(
                english: "Exploring places on Savvy — come share your favorite spots with me!",
                traditionalChinese: "我正在 Savvy 整理我的城市地圖與收藏地點，歡迎跟我分享你的口袋名單！",
                simplifiedChinese: "我正在 Savvy 整理我的城市地图与收藏地点，欢迎跟我分享你的宝藏名单！",
                japanese: "Savvy でお気に入りスポットをまとめています。おすすめがあればぜひ教えてください！",
                korean: "Savvy에서 나만의 도시 지도와 저장 장소를 정리하고 있어요. 추천 장소가 있다면 공유해 주세요!"
            )
        }
        let cities = LiveTripCitySummary.build(from: sorted).map { $0.city.displayName(language: language) }
        let visited = sorted.filter { $0.status == .visited }.count
        let highlights = sorted.prefix(5).map { sanitizedName($0.name) }.filter { !$0.isEmpty }
        var lines = [language.localized(
            english: "My Savvy Map · \(sorted.count) saved places (\(visited) visited)",
            traditionalChinese: "我的 Savvy 地圖 · \(sorted.count) 個已收藏地點（去過 \(visited) 間）",
            simplifiedChinese: "我的 Savvy 地图 · \(sorted.count) 个已收藏地点（去过 \(visited) 处）",
            japanese: "マイ Savvy マップ・保存済み\(sorted.count)件（訪問済み\(visited)件）",
            korean: "나의 Savvy 지도 · 저장한 장소 \(sorted.count)곳 (방문함 \(visited)곳)"
        )]
        if !cities.isEmpty {
            let citiesPrefix = language.localized(
                english: "Cities: ",
                traditionalChinese: "城市：",
                simplifiedChinese: "城市：",
                japanese: "都市：",
                korean: "도시: "
            )
            lines.append(citiesPrefix + cities.joined(separator: " · "))
        }
        if !highlights.isEmpty {
            lines.append(language.localized(
                english: "Highlights: \(highlights.joined(separator: ", "))",
                traditionalChinese: "精選地點：\(highlights.joined(separator: "、"))",
                simplifiedChinese: "精选地点：\(highlights.joined(separator: "、"))",
                japanese: "注目スポット：\(highlights.joined(separator: "、"))",
                korean: "추천 장소: \(highlights.joined(separator: ", "))"
            ))
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
struct LiveCategoryMenuOptions: View {
    let selected: PlaceCategory?
    let onSelect: (PlaceCategory?) -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        let allTitle = language.localized(
            english: "All categories",
            traditionalChinese: "全部分類",
            simplifiedChinese: "全部分类",
            japanese: "すべてのカテゴリ",
            korean: "모든 카테고리"
        )
        Button { onSelect(nil) } label: {
            if selected == nil { Label(allTitle, systemImage: "checkmark") } else { Text(allTitle) }
        }
        ForEach(PlaceCategory.allCases, id: \.self) { option in
            let name = option.displayName(language: language.language)
            Button { onSelect(option) } label: {
                Label(name, systemImage: selected == option ? "checkmark" : option.iconName)
            }
        }
    }
}

@MainActor
struct LiveStatusMenuOptions: View {
    let selected: PlaceStatus?
    let onSelect: (PlaceStatus?) -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        let options: [(PlaceStatus?, String, String, String, String, String, String)] = [
            (nil, "All", "全部", "全部", "すべて", "전체", ""),
            (.wantToGo, "Want to go", "想去", "想去", "行きたい", "가고 싶음", "bookmark"),
            (.visited, "Visited", "去過", "去过", "訪問済み", "방문함", "checkmark.circle"),
        ]
        ForEach(options, id: \.1) { value, en, zhHant, zhHans, ja, ko, symbol in
            let title = language.localized(
                english: en,
                traditionalChinese: zhHant,
                simplifiedChinese: zhHans,
                japanese: ja,
                korean: ko
            )
            Button { onSelect(value) } label: {
                if selected == value { Label(title, systemImage: "checkmark") }
                else if !symbol.isEmpty { Label(title, systemImage: symbol) }
                else { Text(title) }
            }
        }
    }
}

@MainActor
private struct LiveActionRowCard: View {
    let title: String
    let subtitle: String?
    let badge: String?
    let icon: String
    let iconTint: Color
    let iconFill: Color
    let action: () -> Void

    init(title: String, subtitle: String? = nil, badge: String? = nil,
         icon: String, iconTint: Color = EditsPalette.ink, iconFill: Color = EditsPalette.activePill,
         action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.badge = badge
        self.icon = icon; self.iconTint = iconTint; self.iconFill = iconFill; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 40, height: 40)
                    .background(iconFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(EditsPalette.ink).lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(EditsPalette.muted).lineLimit(1)
                    }
                    if let badge, !badge.isEmpty {
                        Text(badge).font(.caption2.weight(.medium)).foregroundStyle(EditsPalette.ink)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(EditsPalette.muted).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(14).modifier(LiveLibraryCard()).contentShape(Rectangle())
        }
        .savvyPressFeedback()
    }
}

@MainActor
struct LivePlanningPassportView: View {
    let places: [Place]
    let pendingReviewCount: Int
    let activeTripTitle: String?
    let activeTripShareURL: URL?
    let onOpenReviewInbox: (() -> Void)?
    let onManageTrips: (() -> Void)?
    let onOpenLibrary: () -> Void
    let onOpenAccount: () -> Void
    let onOpenPro: (() -> Void)?
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(places: [Place], pendingReviewCount: Int = 0,
         activeTripTitle: String? = nil, activeTripShareURL: URL? = nil,
         onOpenReviewInbox: (() -> Void)? = nil, onManageTrips: (() -> Void)? = nil,
         onOpenLibrary: @escaping () -> Void, onOpenAccount: @escaping () -> Void,
         onOpenPro: (() -> Void)? = nil) {
        self.places = places; self.pendingReviewCount = pendingReviewCount
        self.activeTripTitle = activeTripTitle; self.activeTripShareURL = activeTripShareURL
        self.onOpenReviewInbox = onOpenReviewInbox; self.onManageTrips = onManageTrips
        self.onOpenLibrary = onOpenLibrary; self.onOpenAccount = onOpenAccount
        self.onOpenPro = onOpenPro
    }

    var body: some View {
        let visitedCount = places.filter { $0.status == .visited }.count
        let shareSummary = LiveProfileShareSummary.text(places: places, language: language.language)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(EditsPalette.activePill)
                            Image(systemName: "person.fill").font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(EditsPalette.ink)
                        }
                        .frame(width: 52, height: 52)
                        .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 1))
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(copy("Your place archive", "你的地點檔案", "你的地点档案", "あなたの場所アーカイブ", "나의 장소 아카이브")).font(.title3.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                            Text(copy("Saved places, including the ones still on your list.", "已收藏的地方，包含還沒出發的那些。", "已收藏的地方，包括还没出发的那些。", "保存済みの場所（これから行きたい場所も含む）。", "아직 방문하지 않은 곳을 포함해 저장한 모든 장소입니다."))
                                .font(.subheadline).foregroundStyle(EditsPalette.muted)
                        }
                    }
                    let countLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    countLayout {
                        archiveCount(places.count, title: copy("Saved places", "已收藏", "已收藏", "保存済み", "저장한 장소"))
                        archiveCount(visitedCount, title: copy("Marked visited", "標記去過", "标记去过", "訪問済み", "방문 표시"))
                    }
                    HStack(spacing: 10) {
                        ShareLink(item: shareSummary, subject: Text(copy("My Savvy Map", "我的 Savvy 地圖", "我的 Savvy 地图", "マイ Savvy マップ", "나의 Savvy 지도"))) {
                            shareButtonLabel(copy("Share profile", "分享個人檔案", "分享个人主页", "プロフィールをシェア", "프로필 공유"), icon: "square.and.arrow.up", prominent: true)
                        }.savvyPressFeedback(prominent: true).accessibilityIdentifier("live.passport.shareProfile")
                    }
                    Text(copy(
                        "Visited counts reflect your saved status. Private notes are never included when sharing.",
                        "去過數量依收藏標記計算；分享時不會包含你的私人筆記。",
                        "去过数量按收藏标记计算；分享时不会包含你的私人笔记。",
                        "訪問数は保存ステータスから集計されます。プライベートメモはシェアに含まれません。",
                        "방문 수는 저장 상태를 기준으로 집계되며, 공유 시 개인 메모는 포함되지 않아요."
                    ))
                        .font(.caption).foregroundStyle(EditsPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(LiveLibraryCard())

                if pendingReviewCount > 0, let onOpenReviewInbox {
                    LiveActionRowCard(title: copy("To review (\(pendingReviewCount))", "待確認 (\(pendingReviewCount))", "待确认 (\(pendingReviewCount))", "確認待ち (\(pendingReviewCount))", "확인 대기 (\(pendingReviewCount))"),
                                      subtitle: copy("Check imported clues before adding them to Saved", "確認匯入的線索後，才會加入收藏", "确认导入的线索后，才会加入收藏", "取り込んだ手がかりを確認してから保存済みに追加", "가져온 단서를 확인한 뒤 저장 목록에 추가해요"),
                                      icon: "tray.full", iconTint: EditsPalette.ink, iconFill: EditsPalette.activePill,
                                      action: onOpenReviewInbox)
                        .accessibilityIdentifier("live.passport.review")
                }
                LiveActionRowCard(title: copy("Open saved places", "查看收藏", "查看收藏", "保存済みの場所を開く", "저장한 장소 보기"),
                                  subtitle: copy("Browse every place in your collection", "查看你存下的每個地方", "浏览你存下的每一个地方", "保存した場所をすべて見る", "저장해 둔 모든 장소 둘러보기"),
                                  icon: "bookmark.fill", action: onOpenLibrary)
                    .accessibilityIdentifier("live.passport.library")
                if let onOpenPro {
                    LiveActionRowCard(title: "Savvy Pro",
                                      subtitle: copy(
                                          "Free: \(SAVEProAccessPolicy.freeSavedPlaceLimit) places · Unlimited with Pro",
                                          "免費：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點・升級無限收藏",
                                          "免费：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点 · 升级无限收藏",
                                          "無料：\(SAVEProAccessPolicy.freeSavedPlaceLimit) 件・Pro で無制限",
                                          "무료: \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 · Pro에서 무제한"
                                      ),
                                      icon: "sparkles", iconTint: EditsPalette.ink, iconFill: EditsPalette.activePill,
                                      action: onOpenPro)
                        .accessibilityIdentifier("live.passport.pro")
                }
                LiveActionRowCard(title: copy("Account settings", "帳號設定", "账号设置", "アカウント設定", "계정 설정"),
                                  subtitle: copy("Profile, sign out and account controls", "個人資料、登出與帳號管理", "个人资料、退出登录与账号管理", "プロフィール・サインアウト・アカウント管理", "프로필, 로그아웃 및 계정 관리"),
                                  icon: "person.crop.circle", action: onOpenAccount)
                    .accessibilityIdentifier("live.passport.account")
            }.padding(.vertical, 8)
        }
        .scrollIndicators(.hidden).foregroundStyle(EditsPalette.ink)
        .accessibilityIdentifier("live.passport")
    }

    private func shareButtonLabel(_ title: String, icon: String, prominent: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(prominent ? Color.white : EditsPalette.ink)
            .background(prominent ? EditsPalette.ink : EditsPalette.activePill, in: Capsule())
    }

    private func archiveCount(_ count: Int, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(count, format: .number).font(.title.weight(.bold)).monospacedDigit()
                .foregroundStyle(EditsPalette.ink)
            Text(title).font(.subheadline).foregroundStyle(EditsPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

struct LiveLibraryCollection {
    struct Region: Identifiable {
        let id: String
        let name: String
    }
    struct Entry: Identifiable {
        let id: UUID
        let place: Place
        let region: Region?
        let location: String

        @MainActor
        private static var localityCache: [String: (region: Region?, location: String)] = [:]

        @MainActor
        init(place: Place) {
            id = place.id
            self.place = place
            let address = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cached = Self.localityCache[address] {
                region = cached.region
                location = cached.location
                return
            }
            let resolvedRegion: Region?
            let resolvedLocation: String
            let taiwanAddress = address.replacingOccurrences(of: "臺", with: "台")
            if let municipality = Self.taiwanMunicipality(in: taiwanAddress) {
                let label = String(taiwanAddress[municipality])
                resolvedRegion = Region(id: SaveAddressLocality.resolve(label)?.cityID ?? label, name: label)
                resolvedLocation = Self.locationLabel(label, remainder: taiwanAddress[municipality.upperBound...])
            } else if let area = SaveAddressLocality.resolve(address),
               area.metroKey != nil || area.region != nil || area.country != nil
                || area.label.last.map({ "市縣县都".contains($0) }) == true {
                resolvedRegion = Region(id: area.cityID, name: area.label)
                let remainder: Substring
                if let city = address.range(of: area.label) {
                    remainder = address[city.upperBound...]
                } else {
                    remainder = address[address.endIndex...]
                }
                resolvedLocation = Self.locationLabel(
                    area.label,
                    remainder: remainder,
                    fullAddress: address
                )
            } else {
                resolvedRegion = nil
                resolvedLocation = address
            }
            if Self.localityCache.count >= 4_096 { Self.localityCache.removeAll(keepingCapacity: true) }
            Self.localityCache[address] = (resolvedRegion, resolvedLocation)
            region = resolvedRegion
            location = resolvedLocation
        }

        private static let taiwanPrefixRegex = try! NSRegularExpression(pattern: #"^(?:\d{3,6}\s*)?(?:台灣|台湾)?\s*"#)
        private static let taiwanMunicipalityRegex = try! NSRegularExpression(
            pattern: #"^(?:台北市|新北市|基隆市|桃園市|新竹[市縣]|苗栗縣|台中市|彰化縣|南投縣|雲林縣|嘉義[市縣]|台南市|高雄市|屏東縣|宜蘭縣|花蓮縣|台東縣|澎湖縣|金門縣|連江縣)"#
        )
        private static let cjkDistrictRegex = try! NSRegularExpression(pattern: #"^\s*[\p{Han}]{1,5}?[區区鄉乡鎮镇市]"#)
        private static let standaloneCJKDistrictRegex = try! NSRegularExpression(pattern: #"^[\p{Han}]{1,5}?[區区鄉乡鎮镇]$"#)

        private static func taiwanMunicipality(in address: String) -> Range<String.Index>? {
            let fullRange = NSRange(address.startIndex..<address.endIndex, in: address)
            let prefixEnd: String.Index
            if let prefixMatch = taiwanPrefixRegex.firstMatch(in: address, range: fullRange),
               let swiftRange = Range(prefixMatch.range, in: address) {
                prefixEnd = swiftRange.upperBound
            } else {
                prefixEnd = address.startIndex
            }
            let remainderRange = NSRange(prefixEnd..<address.endIndex, in: address)
            guard let match = taiwanMunicipalityRegex.firstMatch(in: address, range: remainderRange) else { return nil }
            return Range(match.range, in: address)
        }

        private static func locationLabel(
            _ city: String,
            remainder: Substring,
            fullAddress: String? = nil
        ) -> String {
            let str = String(remainder)
            let range = NSRange(str.startIndex..<str.endIndex, in: str)
            if let match = cjkDistrictRegex.firstMatch(in: str, range: range),
               let swiftRange = Range(match.range, in: str) {
                let rawDistrict = str[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
                let district = normalizedDistrict(rawDistrict, in: fullAddress ?? str)
                return city + " · " + district
            }
            // Reverse-ordered comma-separated addresses (e.g. Apple Maps Taiwan:
            // "4號 安和路一段102巷, 敦安里, 大安區, TPE, 106064, 台灣") place the
            // district before the city/admin segment.
            if let fullAddress,
               SavePlaceScriptNormalizer.containsHanIdeograph(city),
               let district = commaSeparatedCJKDistrict(in: fullAddress, excluding: city) {
                return city + " · " + district
            }
            return city
        }

        private static func commaSeparatedCJKDistrict(in address: String, excluding city: String) -> String? {
            let segments = address
                .split(whereSeparator: { $0 == "," || $0 == "，" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard segments.count >= 2 else { return nil }
            for segment in segments.reversed() {
                let range = NSRange(segment.startIndex..<segment.endIndex, in: segment)
                guard standaloneCJKDistrictRegex.firstMatch(in: segment, range: range) != nil else { continue }
                let normalized = normalizedDistrict(segment, in: address)
                if normalized != city {
                    return normalized
                }
            }
            return nil
        }

        private static func normalizedDistrict(_ raw: String, in fullAddress: String) -> String {
            guard !SavePlaceScriptNormalizer.looksJapanese(fullAddress) else { return raw }
            return SaveAddressLocality.normalizedDisplayLabel(raw)
        }
    }

    let regions: [Region]
    let categories: [PlaceCategory]
    let matches: [Entry]

    @MainActor
    init(places: [Place], query: String, regionID: String?, category: PlaceCategory?,
         city: LiveCityFilter = .all, status: PlaceStatus? = nil) {
        let entries = places.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }.map(Entry.init)
        var seen = Set<String>()
        regions = entries.compactMap(\.region).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let presentCategories = Set(places.map(\.category))
        categories = PlaceCategory.allCases.filter(presentCategories.contains)
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = entries.filter { entry in
            (regionID == nil || entry.region?.id == regionID)
                && city.matches(place: entry.place)
                && (category == nil || entry.place.category == category)
                && (status == nil || entry.place.status == status)
                && (text.isEmpty || entry.place.name.localizedStandardContains(text)
                    || entry.place.address.localizedStandardContains(text)
                    || entry.location.localizedStandardContains(text))
        }
    }
}

private struct LiveLibraryCard: ViewModifier {
    func body(content: Content) -> some View {
        content.background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
    }
}

/// Deterministic city grouping derived purely from the account's real confirmed saved places.
struct LiveTripCitySummary: Identifiable, Equatable {
    let city: LiveCityFilter
    let totalCount: Int
    let visitedCount: Int
    var wantToGoCount: Int { max(0, totalCount - visitedCount) }
    var id: String { city.rawValue }

    static func build(from places: [Place]) -> [Self] {
        var totals: [LiveCityFilter: (total: Int, visited: Int)] = [:]
        for place in places {
            guard let city = LiveCityFilter.detect(address: place.address,
                                                   coordinate: place.hasValidCoordinate ? place.coordinate : nil) else { continue }
            var current = totals[city] ?? (0, 0)
            current.total += 1
            if place.status == .visited { current.visited += 1 }
            totals[city] = current
        }
        return totals.map { Self(city: $0.key, totalCount: $0.value.total, visitedCount: $0.value.visited) }
            .sorted { $0.totalCount != $1.totalCount ? $0.totalCount > $1.totalCount : $0.city.rawValue < $1.city.rawValue }
    }
}

/// Privacy-safe App Clip trip link builder for city collections.
/// Never exports private notes, and shrinks stop count until the encoded URL fits
/// cleanly inside `ShareRoutePayloadLimits`.
enum LiveCityTripShareBuilder {
    static func makeSharedTrip(for city: LiveCityFilter, places: [Place], language: AppLanguage) -> SharedTripData? {
        guard city != .all else { return nil }
        let cityName = city.displayName(language: language)
        let matching = places
            .filter { city.matches(place: $0) && $0.hasValidCoordinate }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }
        guard !matching.isEmpty else { return nil }
        for limit in [20, 12, 8, 5, 3, 1] {
            let stops = matching.prefix(limit).enumerated().map { idx, place in
                SharedTripData.SharedStop(
                    id: place.id.uuidString,
                    name: place.name,
                    address: place.address,
                    lat: place.latitude,
                    lng: place.longitude,
                    time: nil,
                    note: nil,
                    day: 1,
                    order: idx
                )
            }
            let trip = SharedTripData(name: cityName, city: cityName, stops: stops)
            if trip.toURL() != nil { return trip }
        }
        return nil
    }

    static func shareURL(for city: LiveCityFilter, places: [Place], language: AppLanguage) -> URL? {
        makeSharedTrip(for: city, places: places, language: language)?.toURL()
    }
}

/// Crisp Edits monochrome 0-place onboarding empty state with link-paste and starter-pack CTAs.
@MainActor
struct LiveStarterEmptyStateCard: View {
    @Environment(\.firstSaveSource) private var firstSaveSource
    let title: String
    let subtitle: String
    let onCapture: () -> Void
    let onImportStarterPack: (() -> Void)?
    let isImportingStarterPack: Bool
    var onCapturePhoto: (() -> Void)? = nil
    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(EditsPalette.activePill)
                Image(systemName: "map.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
            }
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(EditsPalette.ink)
                    .multilineTextAlignment(.center)
                if onCapturePhoto != nil, let firstSaveSource {
                    Label(firstSaveSource.instruction(language: language.language), systemImage: firstSaveSource.symbol)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.empty.sourceGuide")
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }

            VStack(spacing: 10) {
                if onCapturePhoto != nil && firstSaveSource != .screenshots { pasteLinkButton }

                if let onCapturePhoto {
                    Button(action: onCapturePhoto) {
                        Label(copy("Add from photos", "從照片加入", "从照片添加", "写真から追加", "사진에서 추가"),
                              systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(firstSaveSource == .screenshots ? Color.white : EditsPalette.ink)
                            .background(firstSaveSource == .screenshots ? EditsPalette.ink : EditsPalette.activePill, in: Capsule())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.empty.photo")
                    if firstSaveSource == .screenshots { pasteLinkButton }
                }

                if let onImportStarterPack {
                    Button {
                        SaveHaptics.tap()
                        onImportStarterPack()
                    } label: {
                        HStack(spacing: 8) {
                            if isImportingStarterPack {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "location.fill")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            Text(isImportingStarterPack
                                 ? copy("Adding starter spots…", "正在加入精選地點…", "正在添加精选地点…", "おすすめスポットを追加中…", "추천 장소 추가 중…")
                                 : onCapturePhoto != nil
                                 ? copy("Explore my city", "探索我的城市", "探索我的城市", "自分の街を探索", "내 도시 탐색")
                                 : copy("Get a starter bundle near you", "領取所在城市精選新手包", "领取所在城市精选新手包", "現在地のスターターパックを受け取る", "내 도시 스타터 팩 받기"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .padding(.horizontal, 14)
                        .foregroundStyle(onCapturePhoto == nil ? Color.white : EditsPalette.ink)
                        .background(onCapturePhoto == nil ? EditsPalette.ink : EditsPalette.activePill, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .disabled(isImportingStarterPack)
                    .accessibilityIdentifier("live.empty.importStarterPack")
                }

                if onCapturePhoto == nil { pasteLinkButton }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .modifier(LiveLibraryCard())
    }

    private var pasteLinkButton: some View {
        Button {
            SaveHaptics.tap()
            onCapture()
        } label: {
            Label(
                onCapturePhoto == nil ? copy("Paste IG / Threads / Google Maps link", "貼上 IG / Threads / Google Maps 連結", "粘贴 IG / Threads / Google Maps 链接", "IG / Threads / Google Maps のリンクを貼り付け", "IG / Threads / Google Maps 링크 붙여넣기")
                    : copy("Paste a link", "貼上連結", "粘贴链接", "リンクを貼り付け", "링크 붙여넣기"),
                systemImage: "link.badge.plus"
            )
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 16)
            .foregroundStyle(onCapturePhoto == nil || firstSaveSource == .screenshots ? EditsPalette.ink : Color.white)
            .background(onCapturePhoto == nil || firstSaveSource == .screenshots ? EditsPalette.canvas : EditsPalette.ink, in: Capsule())
            .overlay(Capsule().stroke(EditsPalette.ink.opacity(0.22), lineWidth: 1))
        }
        .savvyPressFeedback()
        .accessibilityIdentifier("live.empty.pasteLink")
    }
}

/// Pure Edits Monochrome sheet that locates the user's current city (or lets them pick/search any city)
/// and lets them explicitly select which local starter places to save to their map.
@MainActor
struct LiveStarterBundleSheet: View {
    let isImporting: Bool
    let onImport: ([SaveMapCandidate]) -> Void
    let onClose: () -> Void

    @Environment(\.appLanguageSettings) private var language
    @ObservedObject private var consensusStore = CanonicalSocialConsensusStore.shared

    @State private var locator = StarterBundleCityLocator()
    @State private var coveredCities: [StarterBundleCityPreset] = StarterBundleCityPreset.defaults
    @State private var locationMode: StarterBundleLocationMode = .ready
    @State private var isCoveredCitiesExpanded = false
    @State private var selectedCityID: String?
    @State private var selectedFocus: StarterBundleFocus = .all
    @State private var activeCityTarget: (city: String, displayCityLabel: String?, latitude: Double?, longitude: Double?)?
    @State private var isResolvingCityTarget = false
    @FocusState private var isEditingCity: Bool
    @State private var cityQuery = ""
    @State private var bundle: StarterBundle?
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var loadGeneration = 0
    @State private var loadTask: Task<Void, Never>?

    private static let compactCityPreviewLimit = 6
    private static let expandedCityGridColumns: [GridItem] = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var trimmedCityQuery: String {
        cityQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredCoveredCities: [StarterBundleCityPreset] {
        StarterBundleCityPreset.filterCoveredCities(
            coveredCities,
            query: cityQuery,
            language: language.language
        )
    }

    private var shouldShowCoveredCityGrid: Bool {
        if !trimmedCityQuery.isEmpty { return true }
        if isCoveredCitiesExpanded { return true }
        return bundle == nil
    }

    private var visibleGridCities: [StarterBundleCityPreset] {
        if !trimmedCityQuery.isEmpty || isCoveredCitiesExpanded || locationMode.emphasizesCoveredCities {
            return filteredCoveredCities
        }
        return Array(filteredCoveredCities.prefix(Self.compactCityPreviewLimit))
    }

    private var selectedPlaces: [StarterBundlePlace] {
        guard let bundle else { return [] }
        return bundle.places.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(copy(
                        "Locate where you are — or pick a Savvy covered city — to add local spots to your map. Nothing is saved until you confirm.",
                        "定位你現在的城市，或從 Savvy 已收錄城市挑選在地好店加入地圖。確認之前不會加入任何地點。",
                        "定位你当前的城市，或从 Savvy 已收录城市挑选本地好店加入地图。确认前不会保存任何地点。",
                        "現在地を特定するか Savvy 対応都市から選んで、地元スポットをマップに追加できます。確認するまで保存されません。",
                        "현재 위치를 찾거나 Savvy 지원 도시에서 로컬 추천 장소를 골라 지도에 추가하세요. 확인 전에는 저장되지 않아요."
                    ))
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    if locationMode.emphasizesCoveredCities { locationGuidanceCard }
                    if locationMode != .permissionDenied { locateButton }
                    citySearchBar

                    focusPicker

                    if isEditingCity {
                        coveredCitiesSection
                    } else if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(EditsPalette.ink)
                            Text(copy("Finding local spots…", "正在整理在地精選…", "正在整理本地精选…", "地元スポットを探しています…", "로컬 추천 장소를 찾는 중…"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(EditsPalette.hairline, lineWidth: 0.75)
                        )
                    } else if let bundle {
                        resultsSection(bundle)
                    }
                    if !isEditingCity && !isLoading && (bundle == nil || bundle?.places.isEmpty == true || trimmedCityQuery.isEmpty) {
                        coveredCitiesSection
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)

            if !isEditingCity, !isLoading, let bundle, !bundle.places.isEmpty {
                confirmDock
            }
        }
        .background(EditsPalette.canvas.ignoresSafeArea())
        .foregroundStyle(EditsPalette.ink)
        .preferredColorScheme(.light)
        .task {
            await consensusStore.waitForBundledSnapshot()
            refreshCoveredCities()
            guard !Task.isCancelled, loadGeneration == 0, trimmedCityQuery.isEmpty else { return }
            locationMode = locator.locationMode()
            // This sheet only opens on a user tap. Empty Saved never prompts for permission.
            if locationMode == .ready {
                startLoadForCurrentLocation()
            } else {
                isCoveredCitiesExpanded = true
            }
        }
        .onChange(of: consensusStore.places.count) { _, _ in
            refreshCoveredCities()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
            isResolvingCityTarget = false
            isLoading = false
        }
    }

    private func refreshCoveredCities() {
        coveredCities = StarterBundleCityPreset.coveredCities(from: consensusStore.places)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(copy("Local starter bundle", "所在城市精選包", "所在城市精选包", "ローカルスターターパック", "로컬 스타터 팩"))
                .font(.title3.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 34, height: 34)
                    .background(EditsPalette.activePill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("Close", "關閉", "关闭", "閉じる", "닫기"))
            .accessibilityIdentifier("live.starterBundle.close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var locationGuidanceCard: some View {
        if let title = locationMode.guidanceTitle(language: language.language),
           let detail = locationMode.guidanceBody(coveredCityCount: coveredCities.count, language: language.language) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: locationMode == .permissionDenied ? "location.slash" : "location.magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 28, height: 28)
                    .background(EditsPalette.canvas, in: Circle())
                    .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live.starterBundle.locationGuidance")
        }
    }

    private var locateButton: some View {
        let isPrimary = !locationMode.emphasizesCoveredCities
        let title = locationMode.locateButtonTitle(language: language.language)
        return Button {
            SaveHaptics.tap()
            startLoadForCurrentLocation()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isPrimary ? "location.fill" : "location")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(isPrimary ? Color.white : EditsPalette.ink)
                }
            }
            .foregroundStyle(isPrimary ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: isPrimary ? 46 : 44)
            .background(isPrimary ? EditsPalette.ink : EditsPalette.card, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isPrimary ? Color.clear : EditsPalette.hairline, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .disabled(isLoading || isImporting)
        .savvyPressFeedback(prominent: isPrimary)
        .accessibilityIdentifier("live.starterBundle.locate")
    }

    private var citySearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(EditsPalette.muted)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $cityQuery,
                prompt: Text(copy(
                    "Search covered cities or type any city (e.g. LA, Taipei)…",
                    "搜尋已收錄城市或輸入任何城市（如 LA、台北）…",
                    "搜索已收录城市或输入任何城市（如 LA、台北）…",
                    "対応都市を検索、または都市名を入力（例：LA、台北）…",
                    "지원 도시 검색 또는 도시명 입력 (예: LA, 타이베이)…"
                ))
                    .foregroundStyle(EditsPalette.muted)
            )
            .font(.subheadline)
            .foregroundStyle(EditsPalette.ink)
            .submitLabel(.search)
            .onSubmit {
                startLoadForSearchedCity()
            }
            .focused($isEditingCity)
            .accessibilityIdentifier("live.starterBundle.cityField")

            if !trimmedCityQuery.isEmpty {
                Button {
                    SaveHaptics.select()
                    cityQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(EditsPalette.muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Clear city search", "清除城市搜尋", "清除城市搜索", "都市検索をクリア", "도시 검색 지우기"))
                .accessibilityIdentifier("live.starterBundle.clearQuery")

                Button(copy("Go", "搜尋", "搜索", "検索", "검색")) {
                    SaveHaptics.tap()
                    startLoadForSearchedCity()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(isLoading || isImporting)
                .accessibilityIdentifier("live.starterBundle.search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, trimmedCityQuery.isEmpty ? 14 : 6)
        .frame(minHeight: 46)
        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
    }

    private var coveredCitiesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(copy("Savvy covered cities", "Savvy 已收錄城市", "Savvy 已收录城市", "Savvy 対応都市", "Savvy 지원 도시"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                Text("\(filteredCoveredCities.count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(EditsPalette.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(EditsPalette.activePill, in: Capsule())

                Spacer(minLength: 4)

                if trimmedCityQuery.isEmpty && coveredCities.count > Self.compactCityPreviewLimit {
                    Button {
                        SaveHaptics.select()
                        isCoveredCitiesExpanded.toggle()
                    } label: {
                        Text(
                            isCoveredCitiesExpanded
                                ? copy("Show fewer", "收起清單", "收起列表", "折りたたむ", "접기")
                                : copy("All \(coveredCities.count)", "全部 \(coveredCities.count) 座", "全部 \(coveredCities.count) 座", "全\(coveredCities.count)都市", "전체 \(coveredCities.count)개")
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.starterBundle.toggleAllCities")
                }
            }

            if filteredCoveredCities.isEmpty && !trimmedCityQuery.isEmpty {
                uncoveredCityFallbackCard
            } else if shouldShowCoveredCityGrid {
                LazyVGrid(columns: Self.expandedCityGridColumns, spacing: 8) {
                    ForEach(visibleGridCities) { preset in
                        coveredCityTile(preset)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filteredCoveredCities.prefix(12)) { preset in
                            coveredCityChip(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.starterBundle.coveredCities")
    }

    private func coveredCityTile(_ preset: StarterBundleCityPreset) -> some View {
        let isActive = selectedCityID == preset.id
        return Button {
            selectCoveredCity(preset)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(preset.label(language: language.language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isActive ? Color.white : EditsPalette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.white)
                            .accessibilityHidden(true)
                    }
                }
                Text(preset.placeCountLabel(language: language.language))
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(isActive ? Color.white.opacity(0.8) : EditsPalette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                isActive ? EditsPalette.ink : EditsPalette.card,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isActive ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isActive ? 1.25 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback(prominent: isActive)
        .disabled(isLoading || isImporting)
        .accessibilityLabel("\(preset.label(language: language.language)), \(preset.placeCountLabel(language: language.language))")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("live.starterBundle.preset.\(preset.id)")
    }

    private func coveredCityChip(_ preset: StarterBundleCityPreset) -> some View {
        let isActive = selectedCityID == preset.id
        return Button {
            selectCoveredCity(preset)
        } label: {
            HStack(spacing: 6) {
                Text(preset.label(language: language.language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isActive ? Color.white : EditsPalette.ink)
                if preset.placeCount > 0 {
                    Text("\(preset.placeCount)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isActive ? Color.white.opacity(0.8) : EditsPalette.muted)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(isActive ? EditsPalette.ink : EditsPalette.card, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isActive ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isActive ? 1.25 : 0.75)
            )
            .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: isActive)
        .disabled(isLoading || isImporting)
        .accessibilityLabel("\(preset.label(language: language.language)), \(preset.placeCountLabel(language: language.language))")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("live.starterBundle.preset.\(preset.id)")
    }

    private var uncoveredCityFallbackCard: some View {
        Button {
            SaveHaptics.tap()
            startLoadForSearchedCity()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy(
                        "Search local spots in “\(trimmedCityQuery)”",
                        "搜尋「\(trimmedCityQuery)」的在地好店",
                        "搜索“\(trimmedCityQuery)”的本地好店",
                        "「\(trimmedCityQuery)」の地元スポットを検索",
                        "‘\(trimmedCityQuery)’ 로컬 추천 장소 검색"
                    ))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .lineLimit(2)
                    Text(copy(
                        "Not in Savvy's covered cities yet — we’ll build a local starter bundle from Maps.",
                        "尚未收錄於 Savvy 城市清單，將為你從地圖整理在地精選。",
                        "尚未收录于 Savvy 城市列表，将为你从地图整理本地精选。",
                        "Savvy 対応都市に未登録のため、マップからローカルスターターパックを作成します。",
                        "아직 Savvy 지원 도시에 없어요. 지도에서 로컬 스타터 팩을 만들어 드릴게요."
                    ))
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback()
        .disabled(isLoading || isImporting)
        .accessibilityIdentifier("live.starterBundle.uncoveredSearch")
    }

    private func selectFocus(_ focus: StarterBundleFocus) {
        let transition = StarterBundleFocusTransition.decide(
            currentFocus: selectedFocus,
            newFocus: focus,
            isResolvingCityTarget: isResolvingCityTarget,
            hasActiveCityTarget: activeCityTarget != nil
        )
        switch transition {
        case .ignore:
            return
        case .updateFocusOnly:
            SaveHaptics.select()
            selectedFocus = focus
        case .updateFocusAndReloadActiveCity:
            SaveHaptics.select()
            selectedFocus = focus
            if let target = activeCityTarget {
                startLoadBundle(
                    city: target.city,
                    displayCityLabel: target.displayCityLabel,
                    latitude: target.latitude,
                    longitude: target.longitude,
                    focus: focus
                )
            }
        }
    }

    private var focusPicker: some View {
        HStack(spacing: 6) {
            ForEach(StarterBundleFocus.allCases) { focus in
                let isSelected = selectedFocus == focus
                Button {
                    selectFocus(focus)
                } label: {
                    Text(focus.title(language: language.language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            isSelected ? EditsPalette.ink : Color.clear,
                            in: Capsule()
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isImporting)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("live.starterBundle.focus.\(focus.rawValue)")
            }
        }
        .padding(.horizontal, 4)
        .background(EditsPalette.card, in: Capsule())
        .overlay(
            Capsule()
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.starterBundle.focusPicker")
    }

    private func selectCoveredCity(_ preset: StarterBundleCityPreset) {
        SaveHaptics.select()
        isEditingCity = false
        selectedCityID = preset.id
        cityQuery = ""
        isCoveredCitiesExpanded = false
        startLoadBundle(
            city: preset.queryCity,
            displayCityLabel: preset.label(language: language.language),
            latitude: preset.latitude,
            longitude: preset.longitude,
            focus: selectedFocus
        )
    }

    @ViewBuilder
    private func resultsSection(_ bundle: StarterBundle) -> some View {
        if bundle.places.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    selectedFocus == .all
                        ? copy(
                            "No local bundle found for \(bundle.cityLabel) right now. Try another city or paste a link to save your own.",
                            "暫時找不到「\(bundle.cityLabel)」的精選包，換個城市試試或直接貼連結收藏。",
                            "暂时找不到“\(bundle.cityLabel)”的精选包，换个城市试试或直接粘贴链接收藏。",
                            "現在「\(bundle.cityLabel)」のスターターパックが見つかりません。別の都市を試すか、リンクを貼って保存してください。",
                            "현재 ‘\(bundle.cityLabel)’ 스타터 팩을 찾을 수 없어요. 다른 도시를 찾거나 링크를 붙여넣어 직접 저장해 보세요."
                        )
                        : copy(
                            "No dedicated \(selectedFocus.title(language: language.language)) bundle for \(bundle.cityLabel) right now. Switch to All picks or try another city.",
                            "「\(bundle.cityLabel)」目前沒有獨立的\(selectedFocus.title(language: language.language))，可以切回「全部精選」或換個城市看看。",
                            "“\(bundle.cityLabel)”目前没有独立的\(selectedFocus.title(language: language.language))，可以切回“全部精选”或换个城市看看。",
                            "「\(bundle.cityLabel)」の\(selectedFocus.title(language: language.language))パックは現在ありません。「すべて」に切り替えるか別の都市をお試しください。",
                            "‘\(bundle.cityLabel)’의 \(selectedFocus.title(language: language.language)) 팩이 아직 없어요. ‘전체’로 전환하거나 다른 도시를 선택해 보세요."
                        )
                )
                .font(.subheadline)
                .foregroundStyle(EditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)

                if selectedFocus != .all {
                    Button {
                        selectFocus(.all)
                    } label: {
                        Text(copy("Show all picks", "切換回全部精選", "切换回全部精选", "すべて表示", "전체 추천 보기"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(EditsPalette.ink, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live.starterBundle.resetFocus")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
            )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bundle.cityLabel)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        HStack(spacing: 4) {
                            Image(systemName: bundle.source.isZeroAdConsensus ? "checkmark.shield.fill" : "mappin.and.ellipse")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                            Text(bundle.source.badgeTitle(language: language.language))
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(EditsPalette.muted)
                    }
                    Spacer(minLength: 8)
                    let allSelected = selectedIDs.count == bundle.places.count
                    Button(allSelected ? copy("Clear", "取消全選", "取消全选", "選択解除", "선택 해제") : copy("Select all", "全選", "全选", "すべて選択", "모두 선택")) {
                        SaveHaptics.select()
                        if allSelected {
                            selectedIDs.removeAll()
                        } else {
                            selectedIDs = Set(bundle.places.map(\.id))
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(minHeight: 44)
                }

                ForEach(bundle.places) { place in
                    placeRow(place)
                }
            }
        }
    }

    private func placeRow(_ place: StarterBundlePlace) -> some View {
        let isSelected = selectedIDs.contains(place.id)
        return Button {
            SaveHaptics.select()
            if isSelected {
                selectedIDs.remove(place.id)
            } else {
                selectedIDs.insert(place.id)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(place.placeCategory.displayName(language: language.language))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                        if let rating = place.rating {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(EditsPalette.muted)
                        }
                    }
                    Text(place.address)
                        .font(.caption)
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(2)
                    if let summary = place.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(EditsPalette.ink.opacity(0.8))
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.muted.opacity(0.45))
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isSelected ? EditsPalette.ink : EditsPalette.hairline,
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(place.name), \(place.address)")
    }

    private var confirmDock: some View {
        let count = selectedPlaces.count
        let label = count == 1
            ? copy("Add 1 place to Saved", "加入這 1 個地點到收藏", "添加这 1 个地点到收藏", "1件を保存済みに追加", "장소 1곳 저장 목록에 추가")
            : copy("Add \(count) places to Saved", "加入這 \(count) 個地點到收藏", "添加这 \(count) 个地点到收藏", "\(count)件を保存済みに追加", "장소 \(count)곳 저장 목록에 추가")
        return VStack(spacing: 0) {
            Rectangle()
                .fill(EditsPalette.hairline)
                .frame(height: 0.5)
            Button {
                guard !selectedPlaces.isEmpty, !isImporting else { return }
                SaveHaptics.stamp()
                onImport(selectedPlaces.map { $0.toMapCandidate() })
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.white)
                    }
                    Text(isImporting ? copy("Adding…", "加入中…", "添加中…", "追加中…", "추가 중…") : label)
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(EditsPalette.ink, in: Capsule())
                .opacity(selectedPlaces.isEmpty ? 0.4 : 1)
                .contentShape(Capsule())
            }
            .disabled(selectedPlaces.isEmpty || isImporting)
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.starterBundle.confirm")
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(EditsPalette.canvas)
    }

    private func beginLoadGeneration(resolvingCityTarget: Bool = false) -> Int {
        loadTask?.cancel()
        loadGeneration &+= 1
        isLoading = true
        isResolvingCityTarget = resolvingCityTarget
        return loadGeneration
    }

    private func startLoadForCurrentLocation() {
        isEditingCity = false
        let generation = beginLoadGeneration(resolvingCityTarget: true)
        loadTask = Task {
            let resolved = await locator.resolveCurrentCity(language: language.language)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            isResolvingCityTarget = false
            switch resolved {
            case .success(let city):
                locationMode = .ready
                let preset = StarterBundleCityPreset.localPreset(for: city, in: coveredCities)
                selectedCityID = preset?.id
                let label = preset?.label(language: language.language) ?? (city.cityLabel.isEmpty
                    ? copy("Nearby", "附近", "附近", "近く", "주변") : city.cityLabel)
                let query = preset?.queryCity ?? city.cityLabel
                if !isEditingCity { cityQuery = label }
                isCoveredCitiesExpanded = false
                if let preview = SavvyStarterBundleService.shared.preview(
                    for: city, cities: coveredCities, language: language.language, focus: selectedFocus
                ) {
                    activeCityTarget = (query, label, city.latitude, city.longitude)
                    display(preview)
                    return
                }
                await finishLoadBundle(
                    generation: generation,
                    city: query,
                    displayCityLabel: label,
                    latitude: city.latitude,
                    longitude: city.longitude
                )
            case .failure(let error):
                isLoading = false
                locationMode = locator.locationMode(lastError: error)
                isCoveredCitiesExpanded = true
                if StarterBundleFocusTransition.shouldReconcileDisplayedBundleAfterResolutionFailure(
                    selectedFocus: selectedFocus,
                    displayedBundleFocus: bundle?.focus,
                    hasActiveCityTarget: activeCityTarget != nil
                ), let target = activeCityTarget {
                    startLoadBundle(
                        city: target.city,
                        displayCityLabel: target.displayCityLabel,
                        latitude: target.latitude,
                        longitude: target.longitude,
                        focus: selectedFocus
                    )
                }
            }
        }
    }

    private func startLoadForSearchedCity() {
        isEditingCity = false
        let trimmed = trimmedCityQuery
        guard !trimmed.isEmpty else { return }

        if let matched = StarterBundleCityPreset.exactCoveredCityMatch(for: trimmed, in: coveredCities) {
            selectCoveredCity(matched)
            return
        }

        selectedCityID = nil
        isCoveredCitiesExpanded = false
        let generation = beginLoadGeneration(resolvingCityTarget: true)
        loadTask = Task {
            let resolved = await locator.resolveCityQuery(trimmed, language: language.language)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            isResolvingCityTarget = false
            switch resolved {
            case .success(let city):
                await finishLoadBundle(
                    generation: generation,
                    city: city.cityLabel,
                    displayCityLabel: nil,
                    latitude: city.latitude,
                    longitude: city.longitude
                )
            case .failure:
                await finishLoadBundle(
                    generation: generation,
                    city: trimmed,
                    displayCityLabel: nil,
                    latitude: nil,
                    longitude: nil
                )
            }
        }
    }

    private func startLoadBundle(
        city: String,
        displayCityLabel: String? = nil,
        latitude: Double?,
        longitude: Double?,
        focus: StarterBundleFocus? = nil
    ) {
        let resolvedFocus = focus ?? selectedFocus
        activeCityTarget = (city, displayCityLabel, latitude, longitude)
        let generation = beginLoadGeneration(resolvingCityTarget: false)
        loadTask = Task {
            await finishLoadBundle(
                generation: generation,
                city: city,
                displayCityLabel: displayCityLabel,
                latitude: latitude,
                longitude: longitude,
                focus: resolvedFocus
            )
        }
    }

    private func finishLoadBundle(
        generation: Int,
        city: String,
        displayCityLabel: String?,
        latitude: Double?,
        longitude: Double?,
        focus: StarterBundleFocus? = nil
    ) async {
        let resolvedFocus = focus ?? selectedFocus
        activeCityTarget = (city, displayCityLabel, latitude, longitude)
        let result = await SavvyStarterBundleService.shared.fetchStarterBundle(
            city: city,
            latitude: latitude,
            longitude: longitude,
            limit: 6,
            language: language.language,
            displayCityLabel: displayCityLabel,
            focus: resolvedFocus
        )
        guard !Task.isCancelled, loadGeneration == generation else { return }
        display(result)
    }

    private func display(_ result: StarterBundle) {
        bundle = result
        selectedIDs = Set(result.places.map(\.id))
        isLoading = false
    }
}

/// Pure focus-switch transition rules for `LiveStarterBundleSheet`:
/// prevents tapping `Food`/`Travel` while GPS locate or city geocoding is in flight from
/// cancelling the pending city resolution and reloading the stale previous city.
nonisolated enum StarterBundleFocusTransition: Equatable, Sendable {
    case ignore
    case updateFocusOnly
    case updateFocusAndReloadActiveCity

    static func decide(
        currentFocus: StarterBundleFocus,
        newFocus: StarterBundleFocus,
        isResolvingCityTarget: Bool,
        hasActiveCityTarget: Bool
    ) -> Self {
        guard currentFocus != newFocus else { return .ignore }
        if isResolvingCityTarget || !hasActiveCityTarget {
            return .updateFocusOnly
        }
        return .updateFocusAndReloadActiveCity
    }

    static func shouldReconcileDisplayedBundleAfterResolutionFailure(
        selectedFocus: StarterBundleFocus,
        displayedBundleFocus: StarterBundleFocus?,
        hasActiveCityTarget: Bool
    ) -> Bool {
        guard hasActiveCityTarget, let displayedBundleFocus else { return false }
        return displayedBundleFocus != selectedFocus
    }
}

/// Pure, deterministic O(n log n) offline Day-by-Day geographic itinerary planner (1..3 days).
struct LiveCityDayPlan: Equatable {
    struct Stop: Identifiable, Equatable {
        let id: UUID
        let place: Place
        let orderInDay: Int
        let districtLabel: String
        let legDistanceKmFromPrevious: Double?
    }

    struct Day: Identifiable, Equatable {
        let id: Int
        let stops: [Stop]
        let totalDistanceKm: Double
        let primaryDistrict: String?
    }

    let city: LiveCityFilter
    let requestedDays: Int
    let days: [Day]

    var totalStops: Int {
        days.reduce(0) { $0 + $1.stops.count }
    }

    var totalDistanceKm: Double {
        days.reduce(0.0) { $0 + $1.totalDistanceKm }
    }

    func sharedTrip(language: AppLanguage) -> SharedTripData? {
        guard city != .all, totalStops > 0 else { return nil }
        let cityName = city.displayName(language: language)
        let title = language.localized(
            english: "\(cityName) \(days.count)-Day Route",
            traditionalChinese: "\(cityName) \(days.count) 日順路行程",
            simplifiedChinese: "\(cityName) \(days.count) 天顺路行程",
            japanese: "\(cityName) \(days.count)日間ルートプラン",
            korean: "\(cityName) \(days.count)일 동선 일정"
        )
        let allStops: [(day: Int, stop: Stop)] = days.flatMap { day in
            day.stops.map { (day.id, $0) }
        }
        for limit in [20, 12, 8, 5, 3, 1] {
            let sharedStops = allStops.prefix(limit).enumerated().map { idx, item in
                SharedTripData.SharedStop(
                    id: item.stop.place.id.uuidString,
                    name: item.stop.place.name,
                    address: item.stop.place.address,
                    lat: item.stop.place.latitude,
                    lng: item.stop.place.longitude,
                    time: nil,
                    note: nil,
                    day: item.day,
                    order: idx
                )
            }
            let trip = SharedTripData(name: title, city: cityName, stops: sharedStops)
            if trip.toURL() != nil { return trip }
        }
        return nil
    }
}

enum LiveCityDayPlanner {
    private static let nearestNeighborMaxClusterSize = 120

    @MainActor
    static func build(for city: LiveCityFilter, places: [Place], dayCount: Int) -> LiveCityDayPlan {
        let clampedRequested = min(3, max(1, dayCount))
        let matching = places
            .filter { (city == .all || city.matches(place: $0)) && $0.hasValidCoordinate }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        guard !matching.isEmpty else {
            return LiveCityDayPlan(city: city, requestedDays: clampedRequested, days: [])
        }

        let effectiveDays = min(clampedRequested, matching.count)

        struct ProjectedPlace {
            let place: Place
            let wgsLat: Double
            let wgsLon: Double
            let district: String
        }

        let projected: [ProjectedPlace] = matching.map { place in
            let wgs = place.wgs84Coordinate
            let entry = LiveLibraryCollection.Entry(place: place)
            let label = entry.location.isEmpty ? place.address : entry.location
            return ProjectedPlace(place: place, wgsLat: wgs.latitude, wgsLon: wgs.longitude, district: label)
        }

        // Principal geographic axis split (O(n log n)): partitions stops into spatially coherent day bands.
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLon = Double.greatestFiniteMagnitude
        var maxLon = -Double.greatestFiniteMagnitude
        var latSum = 0.0
        for item in projected {
            minLat = min(minLat, item.wgsLat)
            maxLat = max(maxLat, item.wgsLat)
            minLon = min(minLon, item.wgsLon)
            maxLon = max(maxLon, item.wgsLon)
            latSum += item.wgsLat
        }
        let meanLat = latSum / Double(projected.count)
        let cosLat = max(0.1, cos(meanLat * .pi / 180.0))
        let useLongitudeAxis = (maxLon - minLon) * cosLat >= (maxLat - minLat)

        let geographicallySorted = projected.sorted { lhs, rhs in
            let lPrimary = useLongitudeAxis ? lhs.wgsLon : lhs.wgsLat
            let rPrimary = useLongitudeAxis ? rhs.wgsLon : rhs.wgsLat
            if lPrimary != rPrimary { return lPrimary < rPrimary }
            let lSecondary = useLongitudeAxis ? lhs.wgsLat : lhs.wgsLon
            let rSecondary = useLongitudeAxis ? rhs.wgsLat : rhs.wgsLon
            if lSecondary != rSecondary { return lSecondary < rSecondary }
            return lhs.place.id.uuidString < rhs.place.id.uuidString
        }

        // Even contiguous partition into `effectiveDays` buckets (0 dropped places, 0 empty days).
        var buckets: [[ProjectedPlace]] = []
        buckets.reserveCapacity(effectiveDays)
        let baseSize = geographicallySorted.count / effectiveDays
        let remainder = geographicallySorted.count % effectiveDays
        var cursor = 0
        for dayIndex in 0..<effectiveDays {
            let size = baseSize + (dayIndex < remainder ? 1 : 0)
            buckets.append(Array(geographicallySorted[cursor..<(cursor + size)]))
            cursor += size
        }

        func distanceKm(_ a: ProjectedPlace, _ b: ProjectedPlace) -> Double {
            let dLat = (a.wgsLat - b.wgsLat) * 110.574
            let midCos = cos(((a.wgsLat + b.wgsLat) * 0.5) * .pi / 180.0)
            let dLon = (a.wgsLon - b.wgsLon) * 111.320 * midCos
            let d = hypot(dLat, dLon)
            return d.isFinite ? d : 0
        }

        var days: [LiveCityDayPlan.Day] = []
        days.reserveCapacity(effectiveDays)
        for (dayOffset, bucket) in buckets.enumerated() {
            let ordered: [ProjectedPlace]
            if bucket.count <= 2 || bucket.count > nearestNeighborMaxClusterSize {
                ordered = bucket
            } else {
                // Nearest-neighbor greedy ordering starting from the first extreme stop in this band.
                var remaining = bucket
                var route: [ProjectedPlace] = [remaining.removeFirst()]
                route.reserveCapacity(bucket.count)
                while !remaining.isEmpty {
                    let current = route[route.count - 1]
                    var bestIdx = 0
                    var bestDist = distanceKm(current, remaining[0])
                    for idx in 1..<remaining.count {
                        let candidateDist = distanceKm(current, remaining[idx])
                        if candidateDist < bestDist
                            || (candidateDist == bestDist && remaining[idx].place.id.uuidString < remaining[bestIdx].place.id.uuidString) {
                            bestDist = candidateDist
                            bestIdx = idx
                        }
                    }
                    route.append(remaining.remove(at: bestIdx))
                }
                ordered = route
            }

            var stops: [LiveCityDayPlan.Stop] = []
            stops.reserveCapacity(ordered.count)
            var totalKm = 0.0
            var districtCounts: [String: Int] = [:]
            for (idx, item) in ordered.enumerated() {
                let legKm: Double?
                if idx > 0 {
                    let leg = distanceKm(ordered[idx - 1], item)
                    legKm = leg
                    totalKm += leg
                } else {
                    legKm = nil
                }
                if !item.district.isEmpty {
                    districtCounts[item.district, default: 0] += 1
                }
                stops.append(LiveCityDayPlan.Stop(
                    id: item.place.id,
                    place: item.place,
                    orderInDay: idx + 1,
                    districtLabel: item.district,
                    legDistanceKmFromPrevious: legKm
                ))
            }
            let primaryDistrict = districtCounts
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .first?.key
            days.append(LiveCityDayPlan.Day(
                id: dayOffset + 1,
                stops: stops,
                totalDistanceKm: totalKm,
                primaryDistrict: primaryDistrict
            ))
        }

        return LiveCityDayPlan(city: city, requestedDays: clampedRequested, days: days)
    }
}

/// Travel pacing focus for Trips' Gemini AI Quick Planner (`LiveCityDayPlannerAI`).
enum LiveTripAIPacing: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case foodie
    case cafeWalk
    case highlights

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .foodie:
            return language.localized(
                english: "Foodie",
                traditionalChinese: "吃貨為主",
                simplifiedChinese: "吃货为主",
                japanese: "グルメ重視",
                korean: "맛집 위주"
            )
        case .cafeWalk:
            return language.localized(
                english: "Cafe walk",
                traditionalChinese: "咖啡散步",
                simplifiedChinese: "咖啡散步",
                japanese: "カフェ散歩",
                korean: "카페 산책"
            )
        case .highlights:
            return language.localized(
                english: "Must-see",
                traditionalChinese: "精選必去",
                simplifiedChinese: "精选必去",
                japanese: "定番スポット",
                korean: "필수 명소"
            )
        }
    }

    func symbolName() -> String {
        switch self {
        case .foodie: "fork.knife"
        case .cafeWalk: "cup.and.saucer.fill"
        case .highlights: "sparkles"
        }
    }

    func promptDirective(language: AppLanguage) -> String {
        switch self {
        case .foodie:
            return language.localized(
                english: "Prioritize standout meals, local eats, and late-night food.",
                traditionalChinese: "以吃貨美食、招牌餐廳與宵夜為主軸。",
                simplifiedChinese: "以吃货美食、招牌餐厅与夜宵为主轴。",
                japanese: "名物グルメや人気レストラン、夜食を優先してください。",
                korean: "대표 맛집, 로컬 음식, 야식을 우선으로 구성해 주세요."
            )
        case .cafeWalk:
            return language.localized(
                english: "Prioritize relaxed neighborhood walks and specialty cafes.",
                traditionalChinese: "以悠閒街區散步與質感咖啡店為主軸。",
                simplifiedChinese: "以悠闲街区散步与质感咖啡馆为主轴。",
                japanese: "ゆったりした街歩きとこだわりのカフェを優先してください。",
                korean: "여유로운 동네 산책과 스페셜티 카페를 우선으로 구성해 주세요."
            )
        case .highlights:
            return language.localized(
                english: "Prioritize the top must-visit highlights efficiently.",
                traditionalChinese: "以高評價必去精選亮點與高效率動線為主軸。",
                simplifiedChinese: "以高评价必去精选亮点与高效率动线为主轴。",
                japanese: "人気の定番スポットを効率よく巡るルートを優先してください。",
                korean: "꼭 가봐야 할 핵심 명소를 효율적인 동선으로 우선 구성해 주세요."
            )
        }
    }
}

/// Launch descriptor for opening the deterministic offline day-by-day route planner (`LiveCityDayPlannerSheet`).
struct LiveTripDayPlanLaunch: Identifiable, Equatable {
    let id = UUID()
    let city: LiveCityFilter
    let dayCount: Int
    let pacing: LiveTripAIPacing?
}

enum LiveCityDayPlannerAIError: Error, Equatable, Sendable {
    case noSavedPlaces
    case emptyResponse
}

/// Pure, testable Gemini itinerary planner for `LiveCityDayPlannerSheet`.
/// Scopes requests strictly to the selected city's saved places (`wantToGo` first, capped at 40),
/// strips legacy metadata and raw URLs from notes, bounds output, and caches results per `(dayCount, pacing)`.
enum LiveCityDayPlannerAI {
    static let maxPlaces = 40
    static let maxAnswerLength = 2_400
    static let maxMatchedPlaces = 24
    static let maxHistoryTurns = 8
    static let maxHistoryTurnChars = 800
    static let maxOpeningHoursChars = 160

    struct CacheKey: Hashable, Sendable {
        let dayCount: Int
        let pacing: LiveTripAIPacing?
    }

    struct PlanResult: Equatable, Sendable {
        let dayCount: Int
        let pacing: LiveTripAIPacing?
        let answer: String
        let matchedPlaces: [Place]
        let groundingPlaces: [LiveAssistantGroundingPlace]
        let source: LiveGroundedAssistantReply.Source

        init(
            dayCount: Int,
            pacing: LiveTripAIPacing? = nil,
            answer: String,
            matchedPlaces: [Place],
            groundingPlaces: [LiveAssistantGroundingPlace],
            source: LiveGroundedAssistantReply.Source
        ) {
            self.dayCount = dayCount
            self.pacing = pacing
            self.answer = answer
            self.matchedPlaces = matchedPlaces
            self.groundingPlaces = groundingPlaces
            self.source = source
        }
    }

    struct Cache: Equatable, Sendable {
        private(set) var resultsByKey: [CacheKey: PlanResult] = [:]

        init(resultsByDayCount: [Int: PlanResult] = [:]) {
            var keyed: [CacheKey: PlanResult] = [:]
            for (day, result) in resultsByDayCount {
                keyed[CacheKey(dayCount: day, pacing: result.pacing)] = result
            }
            self.resultsByKey = keyed
        }

        func result(for dayCount: Int, pacing: LiveTripAIPacing? = nil) -> PlanResult? {
            resultsByKey[CacheKey(dayCount: dayCount, pacing: pacing)]
        }

        mutating func store(_ result: PlanResult) {
            resultsByKey[CacheKey(dayCount: result.dayCount, pacing: result.pacing)] = result
        }

        mutating func clear(dayCount: Int, pacing: LiveTripAIPacing? = nil) {
            resultsByKey.removeValue(forKey: CacheKey(dayCount: dayCount, pacing: pacing))
        }

        mutating func clearAll() {
            resultsByKey.removeAll()
        }
    }

    static func prioritizedCityPlaces(
        for city: LiveCityFilter,
        from places: [Place],
        limit: Int = maxPlaces
    ) -> [Place] {
        let filtered: [Place] = city == .all
            ? places
            : places.filter { city.matches(place: $0) }
        let sorted = filtered.sorted { lhs, rhs in
            let lWant = lhs.status == .wantToGo
            let rWant = rhs.status == .wantToGo
            if lWant != rWant { return lWant }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return Array(sorted.prefix(max(0, min(limit, maxPlaces))))
    }

    /// Extracts only clean personal notes via `LivePlaceNotePersistence.split` and strips
    /// any inline `http(s)://` URLs so private source links never leak into Gemini prompts.
    static func sanitizeNoteForPrompt(_ rawNote: String?) -> String? {
        let personal = LivePlaceNotePersistence.split(rawNote: rawNote).personalNote
        guard !personal.isEmpty else { return nil }
        let stripped = personal.replacingOccurrences(
            of: #"(?i)https?://\S+"#,
            with: "",
            options: .regularExpression
        )
        let collapsed = stripped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(200))
    }

    /// Extracts bounded opening-hours context from `place.openingHours` or a legacy `Hours:` / `營業時間:` line in `place.note`.
    static func extractOpeningHours(for place: Place) -> String? {
        if let direct = place.openingHours?.trimmingCharacters(in: .whitespacesAndNewlines),
           !direct.isEmpty {
            let cleaned = direct
                .replacingOccurrences(of: #"(?i)https?://\S+"#, with: "", options: .regularExpression)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !cleaned.isEmpty {
                return String(cleaned.prefix(maxOpeningHoursChars))
            }
        }
        guard let rawNote = place.note, !rawNote.isEmpty else { return nil }
        let prefixes = [
            "hours:", "opening hours:",
            "營業時間:", "營業時間：",
            "营业时间:", "营业时间：",
            "営業時間:", "営業時間：",
            "영업시간:", "영업시간：",
        ]
        for line in rawNote.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowered = trimmed.lowercased()
            if let matchedPrefix = prefixes.first(where: { lowered.hasPrefix($0) }) {
                let value = String(trimmed.dropFirst(matchedPrefix.count))
                    .replacingOccurrences(of: #"(?i)https?://\S+"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return String(value.prefix(maxOpeningHoursChars))
                }
            }
        }
        return nil
    }

    /// Sanitizes and bounds multi-turn chat history (`user` / `assistant`, max 8 recent turns).
    static func sanitizeHistory(_ rawHistory: [SaveAssistantHistoryTurn]?) -> [SaveAssistantHistoryTurn]? {
        guard let rawHistory, !rawHistory.isEmpty else { return nil }
        let valid: [SaveAssistantHistoryTurn] = rawHistory.compactMap { turn in
            let role = turn.role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard role == "user" || role == "assistant" else { return nil }
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return SaveAssistantHistoryTurn(role: role, text: String(text.prefix(maxHistoryTurnChars)))
        }
        guard !valid.isEmpty else { return nil }
        return Array(valid.suffix(maxHistoryTurns))
    }

    static func buildPrompt(
        city: LiveCityFilter,
        dayCount: Int,
        language: AppLanguage,
        pacing: LiveTripAIPacing? = nil
    ) -> String {
        let clampedDays = max(1, min(3, dayCount))
        let cityName = city.displayName(language: language)
        let pacingTail = pacing.map { " \($0.promptDirective(language: language))" } ?? ""
        let raw: String
        switch language {
        case .english:
            let dayUnit = clampedDays == 1 ? "1-day" : "\(clampedDays)-day"
            raw = "Plan a realistic \(dayUnit) \(cityName) itinerary around my saved places—never invent saved venues. Cluster each day in 1 walkable neighborhood (3–4 stops/day, no zig-zagging) respecting real opening hours & meal types (no fried rice/ramen for breakfast, no daytime cafes late-night). Never an all-eating marathon: max 2 main meals/day (+ at most 1 cafe/bar), always interleave non-food spots, shops, or walkable neighborhood strolls (clearly distinguish saved spots vs nearby walk ideas). End by asking what vibe or edits I want next.\(pacingTail)"
        case .traditionalChinese:
            raw = "請以我已收藏的\(cityName)地點排 \(clampedDays) 天順路行程，不要虛構未收藏店家。每天集中在同一生活圈 3–4 站（不跨區折返），嚴守真實營業時間與時段（不把炒飯/拉麵排早餐、不把白天咖啡排宵夜）；絕不安排整天一直吃——每天最多 2 頓正餐（午晚餐＋最多 1 間咖啡/甜點/小酌），餐間務必穿插非餐飲景點、逛街或散步街區（若收藏偏餐飲，請補充同區順路散步或逛街建議並清楚區分已收藏與周邊散步），最後簡短問我想怎麼微調。\(pacingTail)"
        case .simplifiedChinese:
            raw = "请以我已收藏的\(cityName)地点规划 \(clampedDays) 天顺路行程，不要虚构未收藏店家。每天集中在同一生活圈 3–4 站（不跨区折返），严格遵守真实营业时间与时段（不把炒饭/拉面排早餐、不把白天咖啡馆排夜宵）；绝不安排整天一直吃——每天最多 2 顿正餐（午晚餐＋最多 1 家咖啡/甜品/小酌），餐间务必穿插非餐饮景点、逛街或散步街区（若收藏偏餐饮，请补充同区顺路散步或逛街建议并清楚区分已收藏与周边散步），最后简短问我想怎么微调。\(pacingTail)"
        case .japanese:
            raw = "保存済みの\(cityName)スポットを中心に、現実的な\(clampedDays)日間のルートを作成してください。保存していない店を架空で追加しないでください。各日は徒歩で回れる1エリアに3〜4か所まとめ（往復なし）、実際の営業時間と時間帯を守ってください（朝食にラーメン、深夜に昼間カフェは不可）。食事ばかりにせず1日最大2食（＋カフェ/バー最大1軒）とし、間に散策やショップ・見どころを挟んでください（保存済みと周辺の散策提案を明確に区別）。最後に調整したい点を短く聞いてください。\(pacingTail)"
        case .korean:
            raw = "저장한 \(cityName) 장소를 중심으로 현실적인 \(clampedDays)일 일정을 짜 주세요. 저장하지 않은 곳을 지어내지 말고, 하루에 도보 이동 가능한 1개 권역 3~4곳으로 묶어(동선 낭비 없이) 실제 영업시간과 시간대를 지켜 주세요(아침에 라멘, 심야에 낮 카페 금지). 식사만 연속 배치하지 말고 하루 최대 2끼(+ 카페/바 최대 1곳)로 제한하며 중간에 산책·쇼핑·명소를 섞어 주세요(저장 장소와 주변 산책 추천은 명확히 구분). 마지막에 원하는 분위기나 수정 사항을 짧게 물어봐 주세요.\(pacingTail)"
        }
        return String(raw.prefix(LiveGroundedAssistantClient.maxQueryLength))
    }

    static func placeInputs(for city: LiveCityFilter, scoped: [Place]) -> [SaveAssistantPlaceInput] {
        scoped.compactMap { place in
            let cleanName = String(place.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            guard !cleanName.isEmpty else { return nil }
            let trimmedAddress = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanAddress = trimmedAddress.isEmpty ? nil : String(trimmedAddress.prefix(240))
            let coord = place.hasValidCoordinate ? place.coordinate : nil
            let detectedCity = city == .all
                ? LiveCityFilter.detect(address: place.address, coordinate: coord)?.displayName(language: .english)
                : city.displayName(language: .english)
            return SaveAssistantPlaceInput(
                id: place.id.uuidString,
                name: cleanName,
                address: cleanAddress,
                city: detectedCity,
                category: place.category.rawValue,
                status: place.status == .visited ? "visited" : "want_to_go",
                note: sanitizeNoteForPrompt(place.note),
                latitude: coord?.latitude,
                longitude: coord?.longitude,
                openingHours: extractOpeningHours(for: place)
            )
        }
    }

    static func buildRequest(
        city: LiveCityFilter,
        places: [Place],
        dayCount: Int,
        language: AppLanguage,
        pacing: LiveTripAIPacing? = nil,
        history: [SaveAssistantHistoryTurn]? = nil
    ) -> SaveAssistantQueryRequest? {
        let clampedDays = max(1, min(3, dayCount))
        let scoped = prioritizedCityPlaces(for: city, from: places, limit: maxPlaces)
        guard !scoped.isEmpty else { return nil }

        let locale = language.rawValue
        let cityParam: String? = city == .all ? nil : city.displayName(language: .english)
        let prompt = String(buildPrompt(city: city, dayCount: clampedDays, language: language, pacing: pacing).prefix(LiveGroundedAssistantClient.maxQueryLength))
        let inputs = placeInputs(for: city, scoped: scoped)
        guard !inputs.isEmpty else { return nil }

        return SaveAssistantQueryRequest(
            query: prompt,
            locale: locale,
            city: cityParam,
            places: inputs,
            supportsGroundingSources: true,
            history: sanitizeHistory(history)
        )
    }

    /// Builds a grounded multi-turn follow-up request so the unified Savvy AI chat can refine an itinerary.
    static func buildFollowUpRequest(
        followUp: String,
        history: [SaveAssistantHistoryTurn],
        city: LiveCityFilter,
        places: [Place],
        language: AppLanguage
    ) -> SaveAssistantQueryRequest? {
        let trimmed = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let scoped = prioritizedCityPlaces(for: city, from: places, limit: maxPlaces)
        guard !scoped.isEmpty else { return nil }

        let locale = language.rawValue
        let cityParam: String? = city == .all ? nil : city.displayName(language: .english)
        let boundedQuery = String(trimmed.prefix(LiveGroundedAssistantClient.maxQueryLength))
        let inputs = placeInputs(for: city, scoped: scoped)
        guard !inputs.isEmpty else { return nil }

        return SaveAssistantQueryRequest(
            query: boundedQuery,
            locale: locale,
            city: cityParam,
            places: inputs,
            supportsGroundingSources: true,
            history: sanitizeHistory(history)
        )
    }

    static func sanitize(
        response: SaveAssistantQueryResponse,
        dayCount: Int,
        scopedPlaces: [Place],
        pacing: LiveTripAIPacing? = nil
    ) -> PlanResult? {
        let clampedDays = max(1, min(3, dayCount))
        let trimmedAnswer = String(response.answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxAnswerLength))
        guard !trimmedAnswer.isEmpty else { return nil }

        let placesByID = Dictionary(
            scopedPlaces.map { ($0.id.uuidString.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seen = Set<UUID>()
        var matched: [Place] = []
        matched.reserveCapacity(min(response.matchedPlaceIds.count, maxMatchedPlaces))
        for rawID in response.matchedPlaceIds {
            let key = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let place = placesByID[key], seen.insert(place.id).inserted else { continue }
            matched.append(place)
            if matched.count >= maxMatchedPlaces { break }
        }

        let grounding = LiveGroundedAssistantClient.sanitizeGroundingPlaces(response.groundingPlaces)
        let source: LiveGroundedAssistantReply.Source = response.mode == "gemini" ? .gemini : .backendFallback

        return PlanResult(
            dayCount: clampedDays,
            pacing: pacing,
            answer: trimmedAnswer,
            matchedPlaces: matched,
            groundingPlaces: grounding,
            source: source
        )
    }

    static func generate(
        city: LiveCityFilter,
        places: [Place],
        dayCount: Int,
        language: AppLanguage,
        pacing: LiveTripAIPacing? = nil,
        history: [SaveAssistantHistoryTurn]? = nil,
        remote: (SaveAssistantQueryRequest) async throws -> SaveAssistantQueryResponse
    ) async throws -> PlanResult {
        let clampedDays = max(1, min(3, dayCount))
        let scoped = prioritizedCityPlaces(for: city, from: places, limit: maxPlaces)
        guard let request = buildRequest(city: city, places: scoped, dayCount: clampedDays, language: language, pacing: pacing, history: history) else {
            throw LiveCityDayPlannerAIError.noSavedPlaces
        }
        let response = try await remote(request)
        try Task.checkCancellation()
        guard let result = sanitize(response: response, dayCount: clampedDays, scopedPlaces: scoped, pacing: pacing) else {
            throw LiveCityDayPlannerAIError.emptyResponse
        }
        return result
    }
}

/// Offline Edits monochrome Day-by-Day route planner sheet for a city collection,
/// handing off conversational itinerary optimization cleanly to the unified Savvy AI chat.
@MainActor
struct LiveCityDayPlannerSheet: View {
    let city: LiveCityFilter
    let places: [Place]
    let onOpenPlace: (Place) -> Void
    let onClose: () -> Void
    var onCaptureURL: ((String) -> Void)? = nil

    let pacing: LiveTripAIPacing?

    @State private var selectedDays: Int
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        city: LiveCityFilter,
        places: [Place],
        onOpenPlace: @escaping (Place) -> Void,
        onClose: @escaping () -> Void,
        onCaptureURL: ((String) -> Void)? = nil,
        initialSelectedDays: Int = 2,
        initialPacing: LiveTripAIPacing? = nil
    ) {
        self.city = city
        self.places = places
        self.onOpenPlace = onOpenPlace
        self.onClose = onClose
        self.onCaptureURL = onCaptureURL
        self.pacing = initialPacing
        _selectedDays = State(initialValue: max(1, min(3, initialSelectedDays)))
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private func summaryHeadline(cityName: String, plan: LiveCityDayPlan) -> String {
        if plan.totalStops > selectedDays * 5 {
            return copy(
                "\(cityName) · \(plan.totalStops) saved places by area",
                "\(cityName)共 \(plan.totalStops) 間收藏・依地理動線排列",
                "\(cityName)共 \(plan.totalStops) 处收藏 · 按地理动线排列",
                "\(cityName)・保存済み\(plan.totalStops)件をエリア別に整理",
                "\(cityName) · 저장한 \(plan.totalStops)곳 동선별 정리"
            )
        }
        return copy(
            "\(cityName) · \(plan.totalStops) saved places · \(String(format: "%.1f", plan.totalDistanceKm)) km",
            "\(cityName)共 \(plan.totalStops) 間收藏・順路 \(String(format: "%.1f", plan.totalDistanceKm)) km",
            "\(cityName)共 \(plan.totalStops) 处收藏 · 顺路 \(String(format: "%.1f", plan.totalDistanceKm)) km",
            "\(cityName)・保存済み\(plan.totalStops)件・\(String(format: "%.1f", plan.totalDistanceKm)) km",
            "\(cityName) · 저장한 \(plan.totalStops)곳 · \(String(format: "%.1f", plan.totalDistanceKm)) km"
        )
    }

    var body: some View {
        let plan = LiveCityDayPlanner.build(for: city, places: places, dayCount: selectedDays)
        let cityName = city.displayName(language: language.language)
        let shareURL = plan.sharedTrip(language: language.language)?.toURL()

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1 / 2 / 3 day selector
                    HStack(spacing: 8) {
                        ForEach([1, 2, 3], id: \.self) { count in
                            let isSelected = selectedDays == count
                            Button {
                                guard selectedDays != count else { return }
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                    selectedDays = count
                                }
                            } label: {
                                Text(copy("\(count) \(count == 1 ? "Day" : "Days")", "\(count) 天", "\(count) 天", "\(count)日間", "\(count)일"))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                                    .background(isSelected ? EditsPalette.ink : EditsPalette.card, in: Capsule())
                            }
                            .savvyPressFeedback(prominent: isSelected)
                            .accessibilityIdentifier("live.planner.days.\(count)")
                        }
                    }

                    // Summary + App Clip ShareLink bar
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summaryHeadline(cityName: cityName, plan: plan))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(EditsPalette.ink)
                                .accessibilityIdentifier("live.planner.summary")
                            Text(copy(
                                "Sorted by neighborhood · tap any place for details",
                                "依生活圈與地理動線排序・點擊任意地點查看詳情",
                                "按街区与地理动线排序 · 点击任意地点查看详情",
                                "エリアと動線順に整理・タップで詳細を表示",
                                "동네와 동선순으로 정렬 · 장소를 탭해 상세 보기"
                            ))
                                .font(.caption)
                                .foregroundStyle(EditsPalette.muted)
                        }
                        Spacer(minLength: 4)
                        if let shareURL {
                            ShareLink(item: shareURL, subject: Text(cityName)) {
                                Label(copy("Share", "分享", "分享", "シェア", "공유"), systemImage: "square.and.arrow.up")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 40)
                                    .foregroundStyle(Color.white)
                                    .background(EditsPalette.ink, in: Capsule())
                            }
                            .savvyPressFeedback(prominent: true)
                            .accessibilityIdentifier("live.planner.share")
                        }
                    }
                    .padding(14)
                    .modifier(LiveLibraryCard())

                    // Day 1..N cards
                    ForEach(plan.days) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("Day \(day.id)")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(Color.white)
                                    .background(EditsPalette.ink, in: Capsule())
                                if let district = day.primaryDistrict, !district.isEmpty {
                                    Text(district)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(copy(
                                    "\(day.stops.count) places · \(String(format: "%.1f", day.totalDistanceKm)) km",
                                    "\(day.stops.count) 間・\(String(format: "%.1f", day.totalDistanceKm)) km",
                                    "\(day.stops.count) 处 · \(String(format: "%.1f", day.totalDistanceKm)) km",
                                    "\(day.stops.count)件・\(String(format: "%.1f", day.totalDistanceKm)) km",
                                    "\(day.stops.count)곳 · \(String(format: "%.1f", day.totalDistanceKm)) km"
                                ))
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(EditsPalette.muted)
                            }

                            VStack(spacing: 0) {
                                ForEach(Array(day.stops.enumerated()), id: \.element.id) { idx, stop in
                                    if let leg = stop.legDistanceKmFromPrevious {
                                        HStack(spacing: 8) {
                                            Rectangle()
                                                .fill(EditsPalette.hairline)
                                                .frame(width: 2, height: 18)
                                                .padding(.leading, 13)
                                            Text(String(format: "%.1f km", leg))
                                                .font(.caption2.weight(.medium))
                                                .monospacedDigit()
                                                .foregroundStyle(EditsPalette.muted)
                                            Spacer()
                                        }
                                        .padding(.vertical, 2)
                                    }

                                    Button {
                                        onClose()
                                        onOpenPlace(stop.place)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Text("\(stop.orderInDay)")
                                                .font(.caption.weight(.bold))
                                                .monospacedDigit()
                                                .frame(width: 28, height: 28)
                                                .foregroundStyle(EditsPalette.ink)
                                                .background(EditsPalette.activePill, in: Circle())

                                            LiveSavedPlaceCover(place: stop.place)
                                                .frame(width: 44, height: 44)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(stop.place.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(EditsPalette.ink)
                                                    .lineLimit(1)
                                                Text(stop.districtLabel.isEmpty ? stop.place.address : stop.districtLabel)
                                                    .font(.caption)
                                                    .foregroundStyle(EditsPalette.muted)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 4)
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(EditsPalette.muted)
                                                .accessibilityHidden(true)
                                        }
                                        .frame(minHeight: 52, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .savvyPressFeedback()
                                    .accessibilityIdentifier("live.planner.stop.\(day.id).\(idx + 1)")
                                }
                            }
                            .padding(14)
                            .modifier(LiveLibraryCard())
                        }
                        .accessibilityIdentifier("live.planner.day.\(day.id)")
                    }
                }
                .padding(16)
            }
            .background(EditsPalette.canvas)
            .navigationTitle(copy("\(cityName) Route Plan", "\(cityName) 順路行程", "\(cityName) 顺路行程", "\(cityName) ルートプラン", "\(cityName) 동선 일정"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成", "完成", "完了", "완료"), action: onClose)
                        .accessibilityIdentifier("live.planner.close")
                }
            }
        }
        .tint(EditsPalette.ink)
        .foregroundStyle(EditsPalette.ink)
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.planner.sheet")
    }
}

/// Tab 1 (`旅程` / Lists): organizes real confirmed saves by city with thumbnails, collapsible review strip,
/// offline day-by-day route planner, and App Clip trip sharing.
@MainActor
struct LiveTripsHomeView: View {
    let places: [Place]
    let isLoadingPlaces: Bool
    @ObservedObject var outing: LiveOutingModel
    let pendingReviewCount: Int
    let onOpenListOnMap: (UUID) -> Void
    let onOpenCityOnMap: (LiveCityFilter) -> Void
    let onOpenCityInSaved: (LiveCityFilter) -> Void
    let onManageTrips: () -> Void
    let onOpenReviewInbox: () -> Void
    let onCapture: () -> Void
    var onOpenPlace: ((Place) -> Void)? = nil
    var onImportStarterPack: (() -> Void)? = nil
    var isImportingStarterPack: Bool = false
    var isSearchVisible: Binding<Bool> = .constant(false)
    var searchQuery: Binding<String> = .constant("")

    @State private var isReviewBannerExpanded = false
    @State private var planningCity: LiveCityFilter?
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Deterministic filter matching city name (EN/ZH), saved place name, address, or clean personal note
    /// (never raw `Source URL:` capture metadata).
    static func filteredCitySummaries(
        from places: [Place],
        query: String,
        language: AppLanguage
    ) -> [LiveTripCitySummary] {
        let allSummaries = LiveTripCitySummary.build(from: places)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allSummaries }
        let normalized = trimmed.replacingOccurrences(of: "臺", with: "台")
        return allSummaries.filter { summary in
            let matchesCityName = AppLanguage.allCases.contains { lang in
                summary.city.displayName(language: lang)
                    .replacingOccurrences(of: "臺", with: "台")
                    .localizedStandardContains(normalized)
            }
            if matchesCityName {
                return true
            }
            return places.contains { place in
                guard summary.city.matches(place: place) else { return false }
                let cleanName = place.name.replacingOccurrences(of: "臺", with: "台")
                let cleanAddress = place.address.replacingOccurrences(of: "臺", with: "台")
                if cleanName.localizedStandardContains(normalized) || cleanAddress.localizedStandardContains(normalized) {
                    return true
                }
                let cleanNote = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                    .replacingOccurrences(of: "臺", with: "台")
                if !cleanNote.isEmpty, cleanNote.localizedStandardContains(normalized) {
                    return true
                }
                return false
            }
        }
    }

    var body: some View {
        let trimmedQuery = searchQuery.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let allSummaries = LiveTripCitySummary.build(from: places)
        let citySummaries = Self.filteredCitySummaries(
            from: places,
            query: trimmedQuery,
            language: language.language
        )
        let isEmpty = allSummaries.isEmpty && !isLoadingPlaces
        let isSearchEmpty = !trimmedQuery.isEmpty && citySummaries.isEmpty && !isLoadingPlaces
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isSearchVisible.wrappedValue {
                    tripsInlineSearchBar
                }
                if pendingReviewCount > 0 && trimmedQuery.isEmpty {
                    collapsibleReviewBanner
                }
                if isEmpty {
                    emptyState
                } else if isSearchEmpty {
                    tripsEmptySearchState(query: trimmedQuery)
                } else {
                    cityCollectionsSection(citySummaries)
                }
            }
            .padding(.top, 8).padding(.bottom, 92)
        }
        .scrollIndicators(.hidden).foregroundStyle(EditsPalette.ink)
        .onChange(of: isSearchVisible.wrappedValue) { _, visible in
            isSearchFieldFocused = visible
            if !visible {
                searchQuery.wrappedValue = ""
            }
        }
        .sheet(item: $planningCity) { city in
            LiveCityDayPlannerSheet(
                city: city,
                places: places,
                onOpenPlace: { place in
                    onOpenPlace?(place)
                },
                onClose: { planningCity = nil }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.trips")
    }

    private var tripsInlineSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EditsPalette.muted)
            TextField(
                copy("Search cities or places…", "搜尋城市或地點…", "搜索城市或地点…", "都市や場所を検索…", "도시 또는 장소 검색…"),
                text: searchQuery
            )
            .font(.subheadline)
            .foregroundStyle(EditsPalette.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($isSearchFieldFocused)
            .accessibilityIdentifier("live.trips.search.field")

            if !searchQuery.wrappedValue.isEmpty {
                Button {
                    searchQuery.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(EditsPalette.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"))
                .accessibilityIdentifier("live.trips.search.clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(EditsPalette.hairline, lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.trips.search.bar")
    }

    private func tripsEmptySearchState(query: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("No trips matching “\(query)”", "找不到符合「\(query)」的旅程", "找不到符合“\(query)”的行程", "「\(query)」に一致するプランがありません", "‘\(query)’과(와) 일치하는 일정이 없어요"))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
            Text(copy(
                "Try searching by city name, neighborhood, or saved place.",
                "試試改用城市名稱、區域或收藏的店名搜尋。",
                "试试改用城市名称、街区或收藏的店名搜索。",
                "都市名・エリア・保存したスポット名で検索してみてください。",
                "도시 이름, 동네, 저장한 장소 이름으로 다시 검색해 보세요."
            ))
                .font(.caption)
                .foregroundStyle(EditsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                searchQuery.wrappedValue = ""
            } label: {
                Text(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(EditsPalette.ink, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.trips.search.emptyClear")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(LiveLibraryCard())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.trips.search.empty")
    }

    private var collapsibleReviewBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        isReviewBannerExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.full.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: 30, height: 30)
                            .background(EditsPalette.activePill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text(copy("To review (\(pendingReviewCount))", "待確認線索 (\(pendingReviewCount))", "待确认线索 (\(pendingReviewCount))", "確認待ちの手がかり (\(pendingReviewCount))", "확인 대기 단서 (\(pendingReviewCount))"))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                            .foregroundStyle(EditsPalette.ink)
                        Image(systemName: isReviewBannerExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("live.trips.reviewBanner.toggle")

                Spacer(minLength: 4)

                Button(action: onOpenReviewInbox) {
                    Text(copy("Review", "去確認", "去确认", "確認する", "확인하기"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .foregroundStyle(Color.white)
                        .background(EditsPalette.ink, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.trips.reviewBanner.action")
            }

            if isReviewBannerExpanded {
                Text(copy(
                    "Check imported clues before adding them to Saved and your city itineraries.",
                    "確認匯入的貼文線索後，才會正式加入收藏與城市行程。",
                    "确认导入的帖子线索后，才会正式加入收藏与城市行程。",
                    "取り込んだ手がかりを確認してから、保存済みと都市プランに追加します。",
                    "가져온 단서를 확인한 뒤 저장 목록과 도시 일정에 추가해요."
                ))
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .modifier(LiveLibraryCard())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.trips.reviewBanner")
    }

    private var emptyState: some View {
        LiveStarterEmptyStateCard(
            title: copy("Your saves, ready to route.", "你的收藏，一鍵排成順路行程。", "你的收藏，一键排成顺路行程。", "保存した場所から、すぐルートに。", "저장한 장소로 바로 동선 짜기."),
            subtitle: copy(
                "Saved places group automatically by city for instant 1–3 day route planning and sharing.",
                "確認收藏地點後會自動依城市整理，並能一鍵排定 1–3 日順路行程與分享連結。",
                "确认收藏地点后会自动按城市整理，支持一键规划 1–3 天顺路行程与分享链接。",
                "保存した場所は都市ごとに自動でまとまり、1〜3日間のルート作成やシェアがすぐできます。",
                "저장한 장소가 도시별로 자동 정리되어 1~3일 동선 일정 생성과 공유를 바로 할 수 있어요."
            ),
            onCapture: onCapture,
            onImportStarterPack: onImportStarterPack,
            isImportingStarterPack: isImportingStarterPack
        )
        .padding(.top, 12)
        .accessibilityIdentifier("live.trips.emptyStarter")
    }

    private func firstCoverPlace(for city: LiveCityFilter) -> Place? {
        places
            .filter { city.matches(place: $0) }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            .first
    }

    private func cityCollectionsSection(_ summaries: [LiveTripCitySummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(copy("By city", "城市收藏", "按城市", "都市別", "도시별"))
                    .font(.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let onImportStarterPack {
                    Button {
                        SaveHaptics.tap()
                        onImportStarterPack()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                            Text(copy("Starter packs", "城市精選包", "城市精选包", "スターターパック", "스타터 팩"))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(EditsPalette.activePill, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isImportingStarterPack)
                    .accessibilityIdentifier("live.trips.starterBundle")
                }
            }
            ForEach(summaries) { summary in
                let cityName = summary.city.displayName(language: language.language)
                let tripURL = LiveCityTripShareBuilder.shareURL(for: summary.city, places: places, language: language.language)
                let coverPlace = firstCoverPlace(for: summary.city)
                collectionRow(
                    title: cityName,
                    subtitle: copy(
                        "\(summary.totalCount) saved · \(summary.wantToGoCount) to go",
                        "\(summary.totalCount) 間 · 想去 \(summary.wantToGoCount)",
                        "\(summary.totalCount) 处 · 想去 \(summary.wantToGoCount)",
                        "\(summary.totalCount)件保存・行きたい\(summary.wantToGoCount)件",
                        "\(summary.totalCount)곳 저장 · 가고 싶음 \(summary.wantToGoCount)"
                    ),
                    coverPlace: coverPlace,
                    onPrimary: { onOpenCityInSaved(summary.city) }
                ) {
                    HStack(spacing: 6) {
                        Button { planningCity = summary.city } label: {
                            Text(copy("Plan", "排行程", "排行程", "プラン作成", "일정 짜기"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(Color.white)
                                .background(EditsPalette.ink, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback(prominent: true)
                        .accessibilityLabel(copy("Plan \(cityName) route", "排定 \(cityName) 順路行程", "规划 \(cityName) 顺路行程", "\(cityName) のルートを作成", "\(cityName) 동선 일정 짜기"))
                        .accessibilityIdentifier("live.trips.city.plan.\(summary.city.rawValue)")

                        if let tripURL {
                            ShareLink(item: tripURL, subject: Text(cityName)) {
                                trailingCircleIcon("square.and.arrow.up", tint: EditsPalette.ink)
                            }
                            .savvyPressFeedback()
                            .accessibilityLabel(copy("Share \(cityName) trip", "分享 \(cityName) 行程連結", "分享 \(cityName) 行程链接", "\(cityName) のプランをシェア", "\(cityName) 일정 공유"))
                            .accessibilityIdentifier("live.trips.city.share.\(summary.city.rawValue)")
                        }
                    }
                }
                .accessibilityIdentifier("live.trips.city.\(summary.city.rawValue)")
            }
        }
    }

    private func collectionRow<Trailing: View>(
        title: String, subtitle: String, coverPlace: Place?,
        onPrimary: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: onPrimary) {
                HStack(spacing: 12) {
                    Group {
                        if let coverPlace {
                            LiveSavedPlaceCover(place: coverPlace)
                        } else {
                            ZStack {
                                EditsPalette.activePill
                                Image(systemName: "building.2.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(EditsPalette.ink)
                            }
                        }
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(EditsPalette.hairline, lineWidth: 0.75)
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).savvyPressFeedback()
            trailing()
        }.padding(.vertical, 10).padding(.leading, 12).padding(.trailing, 8).modifier(LiveLibraryCard())
    }

    private func trailingCircleIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 36, height: 36).background(EditsPalette.activePill, in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

/// Deterministic, strictly grounded Savvy AI query helper (O(n), zero-regex).
/// Answers ONLY from the user's real confirmed `places` array and never fabricates venues.
struct LiveGroundedPlaceAssistant {
    struct Result: Equatable {
        let query: String
        let detectedCity: LiveCityFilter?
        let detectedCategory: PlaceCategory?
        let detectedStatus: PlaceStatus?
        let keywords: [String]
        let matches: [Place]
        let isLinkHandoff: Bool
        let totalSavedCount: Int

        func summary(language: AppLanguage) -> String {
            if isLinkHandoff {
                return language.localized(
                    english: "Detected a link. Open Add Clue to extract and review places before saving.",
                    traditionalChinese: "偵測到貼文或地圖連結，請透過「新增線索」解析並確認後再加入收藏。",
                    simplifiedChinese: "检测到帖子或地图链接，请通过“添加线索”解析并确认后再加入收藏。",
                    japanese: "リンクを検出しました。「手がかりを追加」から場所を抽出し、確認してから保存してください。",
                    korean: "링크가 감지되었어요. ‘단서 추가’에서 장소를 추출하고 확인한 뒤 저장해 주세요."
                )
            }
            if totalSavedCount == 0 {
                return language.localized(
                    english: "Ask about nearby restaurants or include a neighborhood or landmark.",
                    traditionalChinese: "可以直接問附近有什麼餐廳，或輸入街區、地標。",
                    simplifiedChinese: "可以直接问附近有什么餐厅，或输入街区、地标。",
                    japanese: "近くのレストランや、エリア・ランドマークを指定して質問できます。",
                    korean: "근처 식당을 물어보거나 동네나 명소를 입력해 보세요."
                )
            }
            if matches.isEmpty {
                return language.localized(
                    english: "No matches across your \(totalSavedCount) saved places. Try another city, category, or name.",
                    traditionalChinese: "在你的 \(totalSavedCount) 個已收藏地點中找不到符合項目，試試換個城市、分類或關鍵字。",
                    simplifiedChinese: "在你的 \(totalSavedCount) 个已收藏地点中找不到匹配项目，试试换个城市、分类或关键词。",
                    japanese: "保存済みの\(totalSavedCount)件に一致する場所がありません。別の都市・カテゴリ・名前でお試しください。",
                    korean: "저장한 장소 \(totalSavedCount)곳 중 일치하는 항목이 없어요. 다른 도시, 카테고리 또는 이름을 시도해 보세요."
                )
            }
            return language.localized(
                english: "Found \(matches.count) of your \(totalSavedCount) saved places.",
                traditionalChinese: "從你的 \(totalSavedCount) 個已收藏地點中找到 \(matches.count) 間符合項目。",
                simplifiedChinese: "从你的 \(totalSavedCount) 个已收藏地点中找到 \(matches.count) 处匹配项目。",
                japanese: "保存済みの\(totalSavedCount)件中\(matches.count)件が見つかりました。",
                korean: "저장한 장소 \(totalSavedCount)곳 중 \(matches.count)곳을 찾았어요."
            )
        }
    }

    private struct TokenEntry {
        let text: String
        let isASCII: Bool
        init(_ text: String) {
            self.text = text
            self.isASCII = text.unicodeScalars.allSatisfy(\.isASCII)
        }
    }

    private static func sortedEntries(_ raw: [String]) -> [TokenEntry] {
        raw.sorted { $0.count > $1.count }.map(TokenEntry.init)
    }

    private static let linkIndicators = [
        "http://", "https://", "instagram.com", "threads.net", "threads.com",
        "xiaohongshu.com", "xhslink.com", "maps.app.goo.gl", "maps.apple.com", "tiktok.com"
    ]

    private static let cityTokens: [(LiveCityFilter, [TokenEntry])] = [
        (.taipei, sortedEntries(["台北市", "新北市", "基隆市", "台北", "新北", "基隆", "taipei", "keelung"])),
        (.shanghai, sortedEntries(["上海市", "上海", "shanghai"])),
        (.beijing, sortedEntries(["北京市", "北京", "beijing", "peking"]))
    ]

    private static let categoryTokens: [(PlaceCategory, [TokenEntry])] = [
        (.cafe, sortedEntries(["咖啡廳", "咖啡店", "咖啡館", "下午茶", "甜點店", "烘焙坊", "麵包店", "咖啡", "甜點", "烘焙", "麵包",
                               "coffee shops", "coffee shop", "bakeries", "desserts", "coffees", "cafes", "bakery", "dessert", "coffee", "cafe"])),
        (.food, sortedEntries(["早午餐", "美食", "餐廳", "晚餐", "午餐", "早餐", "拉麵", "火鍋", "小吃", "吃",
                               "restaurants", "restaurant", "dinners", "lunches", "brunch", "dinner", "lunch", "ramen", "foods", "food"])),
        (.bar, sortedEntries(["調酒吧", "酒吧", "微醺", "調酒", "夜生活", "cocktails", "cocktail", "bars", "pubs", "bar", "pub", "wine"])),
        (.attraction, sortedEntries(["美術館", "博物館", "景點", "散步", "展覽", "公園",
                                     "attractions", "attraction", "museums", "museum", "sights", "sight", "parks", "park"])),
        (.shopping, sortedEntries(["選物店", "逛街", "選物", "書店", "購物", "市集",
                                   "bookstores", "bookstore", "shopping", "markets", "market", "shops", "shop"])),
        (.stay, sortedEntries(["住宿", "飯店", "旅館", "民宿", "酒店", "hotels", "hotel", "stays", "stay"]))
    ]

    private static let wantTokens = sortedEntries([
        "還沒去過", "沒有去過", "未去過", "想去", "還沒去", "未去", "口袋名單",
        "want to go", "unvisited", "wishlist", "want"
    ])
    private static let visitedTokens = sortedEntries([
        "已經去過", "已造訪", "去過", "已去", "回訪", "visited", "been"
    ])
    private static let cjkFillers = ["幫我找", "幫我看", "有哪些", "有什麼", "地點", "地方", "推薦", "的"]
    private static let stopWords: Set<String> = [
        "的", "有", "嗎", "推薦", "找", "查", "幫我", "看看", "哪些", "地方", "地點", "店",
        "in", "at", "for", "my", "the", "a", "an", "find", "show", "me",
        "places", "place", "spots", "spot", "favorites", "favorite", "saved", "to", "go"
    ]

    private static func isASCIIWord(_ scalar: UnicodeScalar) -> Bool {
        (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 122)
    }

    /// Consumes all matching occurrences in `tokens` (longest-first, ASCII word-boundary safe)
    /// so repeated synonyms (e.g. "台北 台北 咖啡 coffee") never leave stray fragments.
    private static func consumeAllMatches(from text: inout String, tokens: [TokenEntry]) -> Bool {
        var matched = false
        for entry in tokens {
            guard !entry.text.isEmpty else { continue }
            var output = ""
            var cursor = text.startIndex
            var entryMatched = false
            while cursor < text.endIndex,
                  let range = text.range(of: entry.text, options: .literal, range: cursor..<text.endIndex) {
                if entry.isASCII {
                    let beforeOK = range.lowerBound == text.startIndex
                        || !isASCIIWord(text.unicodeScalars[text.unicodeScalars.index(before: range.lowerBound)])
                    let afterOK = range.upperBound == text.endIndex
                        || !isASCIIWord(text.unicodeScalars[range.upperBound])
                    if !(beforeOK && afterOK) {
                        output.append(contentsOf: text[cursor..<range.upperBound])
                        cursor = range.upperBound
                        continue
                    }
                }
                output.append(contentsOf: text[cursor..<range.lowerBound])
                output.append(" ")
                cursor = range.upperBound
                entryMatched = true
            }
            if entryMatched {
                output.append(contentsOf: text[cursor..<text.endIndex])
                text = output
                matched = true
            }
        }
        return matched
    }

    static func evaluate(query: String, in places: [Place]) -> Result {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.replacingOccurrences(of: "臺", with: "台").lowercased()
        if linkIndicators.contains(where: { lower.contains($0) }) {
            return Result(query: trimmed, detectedCity: nil, detectedCategory: nil, detectedStatus: nil,
                          keywords: [], matches: [], isLinkHandoff: true, totalSavedCount: places.count)
        }

        var working = lower
        var detectedCity: LiveCityFilter?
        for (city, tokens) in cityTokens where consumeAllMatches(from: &working, tokens: tokens) {
            detectedCity = city; break
        }
        var detectedCategory: PlaceCategory?
        for (category, tokens) in categoryTokens where consumeAllMatches(from: &working, tokens: tokens) {
            detectedCategory = category; break
        }
        let detectedStatus: PlaceStatus? = consumeAllMatches(from: &working, tokens: wantTokens) ? .wantToGo
            : (consumeAllMatches(from: &working, tokens: visitedTokens) ? .visited : nil)

        for filler in cjkFillers { working = working.replacingOccurrences(of: filler, with: " ") }
        let keywords = working
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !stopWords.contains($0) }

        let matched = places
            .filter { place in
                if let city = detectedCity, !city.matches(place: place) { return false }
                if let category = detectedCategory, place.category != category { return false }
                if let status = detectedStatus, place.status != status { return false }
                return keywords.allSatisfy { token in
                    place.name.localizedStandardContains(token)
                        || place.address.localizedStandardContains(token)
                        || (place.note?.localizedStandardContains(token) ?? false)
                }
            }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }

        return Result(query: trimmed, detectedCity: detectedCity, detectedCategory: detectedCategory,
                      detectedStatus: detectedStatus, keywords: keywords, matches: matched,
                      isLinkHandoff: false, totalSavedCount: places.count)
    }
}

/// Grounded driver/taxi card strictly bound to a real saved `Place`.
struct LiveGroundedTaxiCard: Equatable {
    let place: Place
    let localName: String
    let localAddress: String
}

/// Sanitized, strictly grounded reply rendered by `LiveGroundedAssistantSheet`.
struct LiveGroundedAssistantReply: Equatable {
    enum Source: Equatable {
        case gemini
        case backendFallback
        case localFallback
    }

    let query: String
    let answer: String
    let matches: [Place]
    let detectedURL: String?
    let taxiCard: LiveGroundedTaxiCard?
    let groundingPlaces: [LiveAssistantGroundingPlace]
    let source: Source

    init(
        query: String,
        answer: String,
        matches: [Place],
        detectedURL: String?,
        taxiCard: LiveGroundedTaxiCard?,
        groundingPlaces: [LiveAssistantGroundingPlace] = [],
        source: Source
    ) {
        self.query = query
        self.answer = answer
        self.matches = matches
        self.detectedURL = detectedURL
        self.taxiCard = taxiCard
        self.groundingPlaces = groundingPlaces
        self.source = source
    }
}

/// One submission only. Never persist a location in the transcript or consent settings.
struct LiveAssistantSubmission: Equatable {
    let id = UUID()
    let query: String
    var resetConversation = false
    var cityContext: LiveCityFilter? = nil

    private static let asciiNearbyPhrases = [
        "near me", "nearby", "around me", "close to me", "near us", "around here", "near my location",
    ]
    private static let cjkNearbyPhrases = ["附近", "周邊", "周边", "近く", "근처", "주변"]

    var asksNearby: Bool {
        let text = query.lowercased()
        guard !text.contains("://") else { return false }
        if Self.cjkNearbyPhrases.contains(where: { text.contains($0) }) { return true }
        return Self.asciiNearbyPhrases.contains { phrase in
            var searchStart = text.startIndex
            while let range = text.range(of: phrase, range: searchStart..<text.endIndex) {
                let leftOK = range.lowerBound == text.startIndex
                    || !text[text.index(before: range.lowerBound)].isASCIIWordChar
                let rightOK = range.upperBound == text.endIndex
                    || !text[range.upperBound].isASCIIWordChar
                if leftOK && rightOK { return true }
                searchStart = range.upperBound
            }
            return false
        }
    }

    static func approximate(_ location: CLLocation?, now: Date = Date()) -> SaveAssistantQueryRequest.Nearby? {
        guard let location, !SaveLocationFreshness.shouldRefresh(cached: location, at: now),
              location.timestamp <= now, (0...3000).contains(location.horizontalAccuracy),
              CLLocationCoordinate2DIsValid(location.coordinate) else { return nil }
        let rawLat = (location.coordinate.latitude * 100).rounded() / 100
        let rawLng = (location.coordinate.longitude * 100).rounded() / 100
        let lat = rawLat == 0 ? 0 : rawLat
        let lng = rawLng == 0 ? 0 : rawLng
        guard lat != 0 || lng != 0 else { return nil }
        return .init(latitude: lat, longitude: lng)
    }

    /// Bounds an uncancellable CoreLocation fix request so slow GPS never stalls AI search.
    @MainActor
    static func resolveLocationWithTimeout(
        timeout: Duration = .seconds(6),
        fetch: @escaping @MainActor () async -> CLLocation?
    ) async throws -> CLLocation? {
        try Task.checkCancellation()
        @MainActor final class RaceState {
            var continuation: CheckedContinuation<CLLocation?, Error>?
            var timer: Task<Void, Never>?
            var fetchTask: Task<Void, Never>?
            func finish(_ result: Result<CLLocation?, Error>) {
                timer?.cancel()
                timer = nil
                fetchTask?.cancel()
                fetchTask = nil
                guard let cont = continuation else { return }
                continuation = nil
                cont.resume(with: result)
            }
        }
        let state = RaceState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                state.continuation = cont
                state.timer = Task { @MainActor in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    state.finish(.success(nil))
                }
                state.fetchTask = Task { @MainActor in
                    let loc = await fetch()
                    state.finish(.success(loc))
                }
            }
        } onCancel: {
            Task { @MainActor in
                state.finish(.failure(CancellationError()))
            }
        }
    }

    static func shouldCancelPending(
        forNextPrompt rawPrompt: String,
        activeQueryText: String?,
        pendingSubmission: LiveAssistantSubmission?
    ) -> Bool {
        let nextTrimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return nextTrimmed != activeQueryText && nextTrimmed != pendingSubmission?.query
    }

    @MainActor
    func shouldPromptForNearby(emptyLibrary: Bool) -> Bool {
        emptyLibrary && asksNearby && !LocationService.shared.isAuthorizationDenied
    }

    @MainActor
    static func prepare(_ request: SaveAssistantQueryRequest, shareLocation: Bool) async throws -> SaveAssistantQueryRequest {
        try Task.checkCancellation()
        guard shareLocation, request.places.isEmpty, SaveAIConsentStore.shared.hasConsented else { return request }
        let service = LocationService.shared
        guard !service.isAuthorizationDenied else { return request }
        let location = try await resolveLocationWithTimeout { await service.requestCurrentLocation() }
        try Task.checkCancellation()
        guard service.authorizationStatus == .authorizedWhenInUse || service.authorizationStatus == .authorizedAlways else { return request }
        var copy = request
        copy.nearby = approximate(location)
        return copy
    }
}

private extension Character {
    var isASCIIWordChar: Bool {
        isASCII && (isLetter || isNumber || self == "_")
    }
}

/// One-shot opt-in alert for sharing an approximate location when an empty library asks "near me".
/// Runs strictly after AI consent is already granted (never stacks a nested consent sheet).
struct LiveAssistantNearbyPrompt: ViewModifier {
    @Binding var pending: LiveAssistantSubmission?
    let send: (LiveAssistantSubmission, Bool) -> Void
    @Environment(\.appLanguageSettings) private var language

    private var isPresented: Binding<Bool> {
        Binding(
            get: { pending != nil },
            set: { presented in
                if !presented { pending = nil }
            }
        )
    }

    func body(content: Content) -> some View {
        let lang = language.language
        content
            .alert(lang.localized(
                english: "Share your approximate location with Google Gemini for this search?",
                traditionalChinese: "這次搜尋要與 Google Gemini 分享你的概略位置嗎？",
                simplifiedChinese: "本次搜索要与 Google Gemini 分享你的大致位置吗？",
                japanese: "今回の検索で Google Gemini におおよその位置を共有しますか？",
                korean: "이번 검색에 Google Gemini와 대략적인 위치를 공유할까요?"
            ), isPresented: isPresented) {
                Button(lang.localized(english: "Share once", traditionalChinese: "分享一次", simplifiedChinese: "分享一次", japanese: "今回だけ共有", korean: "한 번만 공유")) {
                    guard let submission = pending else { return }
                    pending = nil
                    guard SaveAIConsentStore.shared.hasConsented else { return }
                    send(submission, true)
                }
                Button(lang.localized(english: "Search without location", traditionalChinese: "不分享，繼續搜尋", simplifiedChinese: "不分享，继续搜索", japanese: "共有せず検索", korean: "공유 없이 검색")) {
                    guard let submission = pending else { return }
                    pending = nil
                    guard SaveAIConsentStore.shared.hasConsented else { return }
                    send(submission, false)
                }
                Button(lang.localized(english: "Cancel", traditionalChinese: "取消", simplifiedChinese: "取消", japanese: "キャンセル", korean: "취소"), role: .cancel) {
                    pending = nil
                }
            }
    }
}

/// Pure request builder, defense-in-depth sanitizer, and resilient resolver for `POST /v0/assistant/query`.
enum LiveGroundedAssistantClient {
    static let maxQueryLength = 800
    static let maxAnswerLength = 1_200
    static let maxPlaces = 200
    static let maxReturnedMatches = 12
    static let maxGroundingPlaces = 6

    static func buildRequest(
        query: String,
        places: [Place],
        language: AppLanguage,
        activeCity: LiveCityFilter,
        history: [SaveAssistantHistoryTurn]? = nil
    ) -> SaveAssistantQueryRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let boundedQuery = String(trimmed.prefix(maxQueryLength))
        let locale = language.rawValue
        let cityName: String? = activeCity == .all ? nil : activeCity.displayName(language: .english)

        let prioritized = places.sorted { lhs, rhs in
            if activeCity != .all {
                let lMatch = activeCity.matches(place: lhs)
                let rMatch = activeCity.matches(place: rhs)
                if lMatch != rMatch { return lMatch }
            }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let inputs: [SaveAssistantPlaceInput] = prioritized.lazy.compactMap { place -> SaveAssistantPlaceInput? in
            let cleanName = String(place.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            guard !cleanName.isEmpty else { return nil }
            let trimmedAddress = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanAddress = trimmedAddress.isEmpty ? nil : String(trimmedAddress.prefix(240))
            let coord = place.hasValidCoordinate ? place.coordinate : nil
            let detectedCity = LiveCityFilter.detect(address: place.address, coordinate: coord)?.displayName(language: .english)
            let cleanNote = LiveCityDayPlannerAI.sanitizeNoteForPrompt(place.note)
            return SaveAssistantPlaceInput(
                id: place.id.uuidString,
                name: cleanName,
                address: cleanAddress,
                city: detectedCity,
                category: place.category.rawValue,
                status: place.status == .visited ? "visited" : "want_to_go",
                note: cleanNote,
                latitude: coord?.latitude,
                longitude: coord?.longitude,
                openingHours: LiveCityDayPlannerAI.extractOpeningHours(for: place)
            )
        }.prefix(maxPlaces).map { $0 }

        return SaveAssistantQueryRequest(
            query: boundedQuery,
            locale: locale,
            city: cityName,
            places: inputs,
            supportsGroundingSources: true,
            history: LiveCityDayPlannerAI.sanitizeHistory(history)
        )
    }

    static func validatedURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_048,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              let host = components.host, !host.isEmpty,
              let url = components.url else { return nil }
        return url.absoluteString
    }

    /// Strict public `https://` URL validator for external Google Maps grounding links.
    static func validatedPublicHTTPSURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_048,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let rawHost = components.host?.lowercased(), !rawHost.isEmpty,
              !rawHost.contains(":"), !rawHost.contains("[") else { return nil }

        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return nil }

        #if canImport(Darwin)
        var ipv4 = in_addr()
        if host.withCString({ inet_aton($0, &ipv4) }) != 0 { return nil }
        #endif

        let blockedTLDs: Set<String> = [
            "localhost", "local", "internal", "lan", "home", "test", "invalid", "arpa", "localdomain"
        ]
        if let tld = labels.last.map(String.init), blockedTLDs.contains(tld) { return nil }
        if host == "localhost" { return nil }

        return components.url
    }

    static func sanitizeGroundingPlaces(
        _ raw: [LiveAssistantGroundingPlace]?
    ) -> [LiveAssistantGroundingPlace] {
        guard let raw, !raw.isEmpty else { return [] }
        var result: [LiveAssistantGroundingPlace] = []
        result.reserveCapacity(min(raw.count, maxGroundingPlaces))
        var seenURIs = Set<String>()
        var seenPlaceIDs = Set<String>()

        for entry in raw {
            let cleanTitle = String(entry.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            guard !cleanTitle.isEmpty,
                  let validURL = validatedPublicHTTPSURL(entry.uri) else { continue }
            let cleanURI = validURL.absoluteString
            let uriKey = cleanURI.lowercased()
            let trimmedPlaceID = entry.placeId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanPlaceID: String? = (trimmedPlaceID?.isEmpty == false)
                ? String(trimmedPlaceID!.prefix(200))
                : nil

            if seenURIs.contains(uriKey) { continue }
            if let pidKey = cleanPlaceID?.lowercased(), seenPlaceIDs.contains(pidKey) { continue }

            seenURIs.insert(uriKey)
            if let pidKey = cleanPlaceID?.lowercased() {
                seenPlaceIDs.insert(pidKey)
            }
            result.append(LiveAssistantGroundingPlace(title: cleanTitle, uri: cleanURI, placeId: cleanPlaceID))
            if result.count >= maxGroundingPlaces { break }
        }
        return result
    }

    /// Defense-in-depth unwrap: if Gemini/backend ever returns a raw JSON envelope string
    /// (e.g. `{"answer": "...", "matchedPlaceIds": [...], "taxiCard": null}`, with or without
    /// markdown fences, literal newlines, or truncation), extract only the clean prose `"answer"`.
    static func unwrapJSONEnvelopeAnswerIfNeeded(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let looksLikeEnvelope = trimmed.contains("\"answer\"")
            && (trimmed.contains("\"matchedPlaceIds\"")
                || trimmed.contains("\"taxiCard\"")
                || trimmed.contains("\"detectedUrl\"")
                || trimmed.hasPrefix("{")
                || trimmed.contains("```"))
        let leaksEnvelopeKeys = trimmed.contains("\"matchedPlaceIds\"") || trimmed.contains("\"taxiCard\"")
        guard looksLikeEnvelope || leaksEnvelopeKeys else { return trimmed }

        var candidate = trimmed
        if let match = Self.markdownFenceRegex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: candidate) {
            candidate = String(candidate[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            candidate = candidate
                .replacingOccurrences(of: #"```(?:json)?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let firstBrace = candidate.firstIndex(of: "{") {
            let sliced = candidate.lastIndex(of: "}").map { String(candidate[firstBrace...$0]) } ?? String(candidate[firstBrace...])
            if let decoded = decodeJSONAnswerField(from: sliced) {
                return decoded
            }
            let repaired = repairControlCharsInsideJSONStrings(sliced)
            if let decoded = decodeJSONAnswerField(from: repaired) {
                return decoded
            }
            if let extracted = extractAnswerFieldFallback(from: sliced) {
                return extracted
            }
        }

        if let extracted = extractAnswerFieldFallback(from: candidate) {
            return extracted
        }

        // Hard invariant: never leak raw JSON envelope keys into user-facing chat bubbles.
        return leaksEnvelopeKeys ? "" : trimmed
    }

    private static func decodeJSONAnswerField(from jsonString: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answer = object["answer"] as? String else { return nil }
        let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func repairControlCharsInsideJSONStrings(_ input: String) -> String {
        var result = String()
        result.reserveCapacity(input.count + 16)
        var inString = false
        var escaped = false
        for ch in input {
            if inString {
                if escaped {
                    result.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    result.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    result.append(ch)
                    inString = false
                } else if ch == "\n" {
                    result.append("\\n")
                } else if ch == "\r" {
                    result.append("\\r")
                } else if ch == "\t" {
                    result.append("\\t")
                } else {
                    result.append(ch)
                }
            } else {
                if ch == "\"" { inString = true }
                result.append(ch)
            }
        }
        return result
    }

    nonisolated private static let markdownFenceRegex = try! NSRegularExpression(
        pattern: #"```(?:json)?\s*([\s\S]*?)```"#,
        options: [.caseInsensitive]
    )
    nonisolated private static let answerKeyRegex = try! NSRegularExpression(pattern: #""answer"\s*:\s*""#)
    nonisolated private static let answerBoundaryRegex = try! NSRegularExpression(
        pattern: #""\s*(?:,\s*"(?:matchedPlaceIds|taxiCard|detectedUrl|groundingPlaces|mode|model)"|\})"#
    )

    private static func extractAnswerFieldFallback(from input: String) -> String? {
        guard let keyMatch = Self.answerKeyRegex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let valueStart = Range(keyMatch.range, in: input)?.upperBound else { return nil }

        let tail = String(input[valueStart...])
        let rawSegment: String
        if let boundaryMatch = Self.answerBoundaryRegex.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
           let boundaryRange = Range(boundaryMatch.range, in: tail) {
            rawSegment = String(tail[..<boundaryRange.lowerBound])
        } else {
            rawSegment = tail.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\r\t}"))
        }

        // Single-pass JSON escape decoder so `\\n` becomes literal `\n` (not `\` + newline).
        let unescaped = unescapeJSONStringSegment(rawSegment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unescaped.isEmpty,
              !unescaped.contains("\"matchedPlaceIds\""),
              !unescaped.contains("\"taxiCard\"") else { return nil }
        return unescaped
    }

    private static func unescapeJSONStringSegment(_ raw: String) -> String {
        var out = String()
        out.reserveCapacity(raw.count)
        var iter = raw.makeIterator()
        while let ch = iter.next() {
            guard ch == "\\" else {
                out.append(ch)
                continue
            }
            guard let next = iter.next() else {
                out.append("\\")
                break
            }
            switch next {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "\"": out.append("\"")
            case "\\": out.append("\\")
            case "/": out.append("/")
            default:
                out.append("\\")
                out.append(next)
            }
        }
        return out
    }

    /// Defense-in-depth grounding: drops any `matchedPlaceId` or `taxiCard.placeId`
    /// not present in the user's real `places` array, deduplicates, and bounds output.
    static func sanitize(
        response: SaveAssistantQueryResponse,
        against places: [Place],
        language: AppLanguage,
        fallback: LiveGroundedPlaceAssistant.Result
    ) -> LiveGroundedAssistantReply {
        let placesByID = Dictionary(
            places.map { ($0.id.uuidString.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var seen = Set<UUID>()
        var groundedMatches: [Place] = []
        groundedMatches.reserveCapacity(min(response.matchedPlaceIds.count, maxReturnedMatches))
        for rawID in response.matchedPlaceIds {
            let key = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let place = placesByID[key], seen.insert(place.id).inserted else { continue }
            groundedMatches.append(place)
            if groundedMatches.count >= maxReturnedMatches { break }
        }

        let groundedTaxiCard: LiveGroundedTaxiCard?
        if let card = response.taxiCard,
           let place = placesByID[card.placeId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] {
            let localName = String(card.localName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            let localAddress = String(card.localAddress.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
            groundedTaxiCard = (!localName.isEmpty && !localAddress.isEmpty)
                ? LiveGroundedTaxiCard(place: place, localName: localName, localAddress: localAddress)
                : nil
        } else {
            groundedTaxiCard = nil
        }

        let cleanURL = validatedURL(response.detectedUrl)
        let cleanGroundingPlaces = sanitizeGroundingPlaces(response.groundingPlaces)
        let unwrappedAnswer = unwrapJSONEnvelopeAnswerIfNeeded(response.answer)
        let trimmedAnswer = String(unwrappedAnswer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxAnswerLength))
        let cleanAnswer = trimmedAnswer.isEmpty ? fallback.summary(language: language) : trimmedAnswer
        let source: LiveGroundedAssistantReply.Source = response.mode == "gemini" ? .gemini : .backendFallback

        return LiveGroundedAssistantReply(
            query: fallback.query,
            answer: cleanAnswer,
            matches: groundedMatches,
            detectedURL: cleanURL,
            taxiCard: groundedTaxiCard,
            groundingPlaces: cleanGroundingPlaces,
            source: source
        )
    }

    static func fallbackReply(
        from local: LiveGroundedPlaceAssistant.Result,
        language: AppLanguage
    ) -> LiveGroundedAssistantReply {
        LiveGroundedAssistantReply(
            query: local.query,
            answer: local.summary(language: language),
            matches: Array(local.matches.prefix(maxReturnedMatches)),
            detectedURL: local.isLinkHandoff ? local.query : nil,
            taxiCard: nil,
            groundingPlaces: [],
            source: .localFallback
        )
    }

    static func resolve(
        query: String,
        places: [Place],
        language: AppLanguage,
        activeCity: LiveCityFilter,
        history: [SaveAssistantHistoryTurn]? = nil,
        shareLocation: Bool = false,
        remote: (SaveAssistantQueryRequest) async throws -> SaveAssistantQueryResponse
    ) async throws -> LiveGroundedAssistantReply {
        let local = LiveGroundedPlaceAssistant.evaluate(query: query, in: places)
        guard let request = buildRequest(query: query, places: places, language: language, activeCity: activeCity, history: history) else {
            return fallbackReply(from: local, language: language)
        }
        do {
            let prepared = try await LiveAssistantSubmission.prepare(request, shareLocation: shareLocation)
            let response = try await remote(prepared)
            try Task.checkCancellation()
            return sanitize(response: response, against: places, language: language, fallback: local)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return fallbackReply(from: local, language: language)
        }
    }
}

/// City-aware 1-tap quick prompts for Savvy AI assistant drawer.
enum LiveAssistantQuickPromptCatalog {
    struct PromptChip: Identifiable, Equatable {
        let id: String
        let en: String
        let zh: String
        let zhHans: String
        let ja: String
        let ko: String

        func title(for language: AppLanguage) -> String {
            language.localized(
                english: en,
                traditionalChinese: zh,
                simplifiedChinese: zhHans,
                japanese: ja,
                korean: ko
            )
        }
    }

    static let discovery = [
        PromptChip(id: "nearby-food", en: "Restaurants near me", zh: "附近有什麼好吃的？",
                   zhHans: "附近有什么好吃的？", ja: "近くのレストラン", ko: "근처 맛집"),
        PromptChip(id: "nearby-coffee", en: "Quiet cafes nearby", zh: "附近安靜的咖啡廳",
                   zhHans: "附近安静的咖啡馆", ja: "近くの静かなカフェ", ko: "근처 조용한 카페")
    ]

    static func prompts(for city: LiveCityFilter) -> [PromptChip] {
        switch city {
        case .taipei:
            return [
                PromptChip(
                    id: "tpe-ramen",
                    en: "Late-night ramen in Da'an",
                    zh: "大安區開到半夜的拉麵",
                    zhHans: "大安区开到半夜的拉面",
                    ja: "大安区で深夜営業のラーメン",
                    ko: "다안구 심야 라멘 맛집"
                ),
                PromptChip(
                    id: "tpe-cafe",
                    en: "Specialty coffee in Xinyi",
                    zh: "信義區質感咖啡",
                    zhHans: "信义区质感咖啡",
                    ja: "信義区のスペシャルティコーヒー",
                    ko: "신이구 스페셜티 커피"
                ),
                PromptChip(
                    id: "tpe-halfday",
                    en: "Plan a Taipei half-day food route",
                    zh: "幫我排台北半日美食",
                    zhHans: "帮我排台北半日美食",
                    ja: "台北の半日グルメプランを作って",
                    ko: "타이베이 반나절 맛집 코스 짜줘"
                ),
                PromptChip(
                    id: "tpe-taxi",
                    en: "Taipei want-to-go + taxi card",
                    zh: "台北想去清單＋打車卡",
                    zhHans: "台北想去清单＋打车卡",
                    ja: "台北の行きたいリスト＋タクシーカード",
                    ko: "타이베이 가고 싶은 곳 + 택시 카드"
                ),
            ]
        case .shanghai:
            return [
                PromptChip(
                    id: "sha-dinner",
                    en: "Dinner near Jing'an + taxi card",
                    zh: "靜安寺附近晚餐＋打車卡",
                    zhHans: "静安寺附近晚餐＋打车卡",
                    ja: "静安寺周辺のディナー＋タクシーカード",
                    ko: "징안사 근처 저녁 + 택시 카드"
                ),
                PromptChip(
                    id: "sha-frencon",
                    en: "French Concession walking cafes",
                    zh: "法租界散步咖啡館",
                    zhHans: "法租界散步咖啡馆",
                    ja: "旧フランス租界の散歩カフェ",
                    ko: "프랑스 조계지 산책 카페"
                ),
                PromptChip(
                    id: "sha-unvisited",
                    en: "Unvisited Shanghai food spots",
                    zh: "上海還沒去過的美食",
                    zhHans: "上海还没去过的美食",
                    ja: "上海でまだ行っていないグルメ",
                    ko: "상하이 아직 안 가본 맛집"
                ),
                PromptChip(
                    id: "sha-route",
                    en: "Plan a 1-day Shanghai route",
                    zh: "幫我排上海一日順路行程",
                    zhHans: "帮我排上海一日顺路行程",
                    ja: "上海の1日ルートを作って",
                    ko: "상하이 1일 동선 일정 짜줘"
                ),
            ]
        case .beijing:
            return [
                PromptChip(
                    id: "bjs-sanlitun",
                    en: "Sanlitun / Hutong spots + taxi card",
                    zh: "三里屯/胡同推薦＋打車卡",
                    zhHans: "三里屯/胡同推荐＋打车卡",
                    ja: "三里屯・胡同のおすすめ＋タクシーカード",
                    ko: "싼리툰/후통 추천 + 택시 카드"
                ),
                PromptChip(
                    id: "bjs-cafe",
                    en: "Must-visit Beijing cafes",
                    zh: "北京必訪咖啡館",
                    zhHans: "北京必访咖啡馆",
                    ja: "北京で行きたいカフェ",
                    ko: "베이징 필수 카페"
                ),
                PromptChip(
                    id: "bjs-want",
                    en: "Beijing want-to-go list",
                    zh: "北京想去清單",
                    zhHans: "北京想去清单",
                    ja: "北京の行きたいリスト",
                    ko: "베이징 가고 싶은 곳 리스트"
                ),
                PromptChip(
                    id: "bjs-walk",
                    en: "Plan a Beijing afternoon walk",
                    zh: "幫我排北京半日散步",
                    zhHans: "帮我排北京半日散步",
                    ja: "北京の午後散歩コースを作って",
                    ko: "베이징 오후 산책 코스 짜줘"
                ),
            ]
        case .all:
            return [
                PromptChip(
                    id: "all-tpe-ramen",
                    en: "Late-night ramen in Da'an",
                    zh: "大安區開到半夜的拉麵",
                    zhHans: "大安区开到半夜的拉面",
                    ja: "大安区で深夜営業のラーメン",
                    ko: "다안구 심야 라멘 맛집"
                ),
                PromptChip(
                    id: "all-sha-dinner",
                    en: "Dinner near Jing'an + taxi card",
                    zh: "靜安寺附近晚餐＋打車卡",
                    zhHans: "静安寺附近晚餐＋打车卡",
                    ja: "静安寺周辺のディナー＋タクシーカード",
                    ko: "징안사 근처 저녁 + 택시 카드"
                ),
                PromptChip(
                    id: "all-tpe-cafe",
                    en: "Specialty coffee in Xinyi",
                    zh: "信義區質感咖啡",
                    zhHans: "信义区质感咖啡",
                    ja: "信義区のスペシャルティコーヒー",
                    ko: "신이구 스페셜티 커피"
                ),
                PromptChip(
                    id: "all-bjs-hutong",
                    en: "Sanlitun / Hutong spots + taxi card",
                    zh: "三里屯/胡同推薦＋打車卡",
                    zhHans: "三里屯/胡同推荐＋打车卡",
                    ja: "三里屯・胡同のおすすめ＋タクシーカード",
                    ko: "싼리툰/후통 추천 + 택시 카드"
                ),
            ]
        }
    }
}

/// Edits monochrome thinking skeleton shimmer for Savvy AI (honors Reduce Motion).
@MainActor
struct LiveAssistantThinkingSkeleton: View {
    let statusText: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                Text(statusText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
            }
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(EditsPalette.activePill)
                .frame(height: 14)
                .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(EditsPalette.activePill)
                .frame(height: 14)
                .frame(maxWidth: 230)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(EditsPalette.activePill)
                .frame(height: 52)
                .frame(maxWidth: .infinity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(LiveLibraryCard())
        .opacity(reduceMotion ? 0.85 : (pulse ? 0.45 : 0.95))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("live.ai.loading")
    }
}

/// Detached far-right AI assistant sheet: calls live `POST /v0/assistant/query` (Gemini)
/// with instant local preview and seamless offline/timeout fallback, strictly grounded in real saved places.
@MainActor
struct LiveGroundedAssistantSheet: View {
    let places: [Place]
    var activeCity: LiveCityFilter = .all
    let onOpenPlace: (Place) -> Void
    let onCapture: (String?) -> Void
    let onClose: () -> Void
    var remoteQuery: @Sendable (SaveAssistantQueryRequest) async throws -> SaveAssistantQueryResponse = { request in
        try await SupabaseService.shared.queryAssistant(request)
    }

    @State private var prompt = ""
    @State private var activeQueryText: String?
    @State private var remoteReply: LiveGroundedAssistantReply?
    @State private var isQuerying = false
    @State private var queryRevision: UInt64 = 0
    @State private var inFlightTask: Task<Void, Never>?
    @State private var copiedTaxiAddress = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var aiConsentStore = SaveAIConsentStore.shared
    @State private var showAIConsentSheet = false
    @State private var pendingConsentedQuery: String?
    @State private var pendingNearbySubmission: LiveAssistantSubmission?
    @FocusState private var inputFocused: Bool
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.openURL) private var openURL

    var body: some View {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let evaluation = trimmed.isEmpty ? nil : LiveGroundedPlaceAssistant.evaluate(query: trimmed, in: places)
        let activeReply = (remoteReply?.query == trimmed) ? remoteReply : nil
        let quickPrompts = places.isEmpty ? LiveAssistantQuickPromptCatalog.discovery : LiveAssistantQuickPromptCatalog.prompts(for: activeCity)
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold)).foregroundStyle(EditsPalette.ink)
                                .frame(width: 34, height: 34).background(EditsPalette.activePill, in: Circle())
                            Text(places.isEmpty ? copy(
                                "Ask about nearby restaurants or name an area. Nothing is saved automatically.",
                                "直接問附近餐廳或指定地區，地點不會自動收藏。",
                                "直接问附近餐厅或指定地区，地点不会自动收藏。",
                                "近くのレストランやエリアを指定して質問できます。自動保存はしません。",
                                "근처 식당이나 지역을 물어보세요. 자동 저장되지 않아요."
                            ) : copy(
                                "Grounded in your \(places.count) saved places. Never invents venues or saves automatically.",
                                "僅依據你的 \(places.count) 個已收藏地點回答，不會虛構不存在的店家或自動寫入收藏。",
                                "仅依据你的 \(places.count) 个已收藏地点回答，不会虚构不存在的店家或自动写入收藏。",
                                "保存済みの\(places.count)件のみをもとに回答します。架空の店舗を作ったり自動保存したりしません。",
                                "저장한 \(places.count)곳을 기준으로만 답변하며, 없는 장소를 지어내거나 자동 저장하지 않아요."
                            ))
                                .font(.caption).foregroundStyle(EditsPalette.muted).fixedSize(horizontal: false, vertical: true)
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).modifier(LiveLibraryCard())

                        if trimmed.isEmpty {
                            HStack {
                                Text(copy("Quick questions", "快速提問", "快速提问", "クイック質問", "빠른 질문"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                                if activeCity != .all {
                                    Text("· " + activeCity.displayName(language: language.language))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                }
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                                ForEach(quickPrompts) { chip in
                                    let label = chip.title(for: language.language)
                                    Button { submitQuery(label) } label: {
                                        Text(label).font(.subheadline.weight(.medium))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                            .padding(.horizontal, 14).padding(.vertical, 10)
                                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                            .foregroundStyle(EditsPalette.ink)
                                            .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.5))
                                    }
                                    .savvyPressFeedback()
                                    .accessibilityIdentifier("live.ai.chip.\(chip.id)")
                                }
                            }
                            LiveActionRowCard(title: copy("Import a post or screenshot", "匯入貼文連結或截圖", "导入帖子链接或截图", "投稿リンクやスクショを取り込む", "게시물 링크나 스크린샷 가져오기"),
                                              subtitle: copy("Extract clues to review before adding to Saved", "解析成待確認線索，確認後才加入收藏", "解析为待确认线索，确认后才加入收藏", "手がかりを抽出し、確認してから保存済みに追加", "단서를 추출해 확인한 뒤 저장 목록에 추가해요"),
                                              icon: "link.badge.plus", action: { onCapture(nil) })
                                .accessibilityIdentifier("live.ai.capture")
                        } else if let evaluation {
                            if isQuerying {
                                LiveAssistantThinkingSkeleton(
                                    statusText: copy(
                                        "Savvy AI is searching your map & live places…",
                                        "Savvy AI 正在整理你的收藏與即時地圖推薦…",
                                        "Savvy AI 正在整理你的收藏与实时地图推荐…",
                                        "Savvy AI があなたのマップと最新スポットを検索中…",
                                        "Savvy AI가 내 지도와 실시간 장소를 찾고 있어요…"
                                    )
                                )
                            } else {
                                HStack(alignment: .top, spacing: 8) {
                                    Text(activeReply?.answer ?? evaluation.summary(language: language.language))
                                        .font(.subheadline.weight(.semibold))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityIdentifier("live.ai.summary")
                                    Spacer(minLength: 4)
                                    if let source = activeReply?.source {
                                        Text(sourceBadge(for: source))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(EditsPalette.muted)
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(EditsPalette.card, in: Capsule())
                                            .accessibilityIdentifier("live.ai.sourceBadge")
                                    }
                                }
                                if activeReply != nil,
                                   let reportURL = SaveAIConsentCopy.reportContentURL(languageCode: language.language.rawValue) {
                                    Button {
                                        openURL(reportURL)
                                    } label: {
                                        Label(
                                            SaveAIConsentCopy.reportContentTitle(language: language.language),
                                            systemImage: "flag"
                                        )
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(EditsPalette.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("live.ai.reportContent")
                                }
                            }

                            if let taxiCard = activeReply?.taxiCard {
                                driverTaxiCard(taxiCard)
                            }

                            let handoffURL = activeReply?.detectedURL ?? (evaluation.isLinkHandoff ? evaluation.query : nil)
                            if let handoffURL {
                                Button(action: { onCapture(handoffURL) }) {
                                    Label(copy("Open Add Clue to review link", "前往新增線索並確認連結", "前往添加线索并确认链接", "手がかり追加を開いてリンクを確認", "단서 추가로 이동해 링크 확인하기"), systemImage: "plus.circle.fill")
                                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                                        .foregroundStyle(.white).background(EditsPalette.ink, in: Capsule())
                                }.buttonStyle(.plain).savvyPressFeedback(prominent: true).accessibilityIdentifier("live.ai.handoffCapture")
                            }

                            let displayedMatches = activeReply?.matches ?? evaluation.matches
                            if !displayedMatches.isEmpty {
                                ForEach(displayedMatches) { place in
                                    LiveActionRowCard(title: place.name, subtitle: place.address,
                                                      badge: place.status == .visited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"),
                                                      icon: place.category.iconName) { onOpenPlace(place) }
                                        .accessibilityIdentifier("live.ai.result.\(place.id.uuidString)")
                                }
                            }

                            let groundingPlaces = activeReply?.groundingPlaces ?? []
                            if !groundingPlaces.isEmpty {
                                LiveAssistantGroundingPlacesCard(
                                    places: groundingPlaces,
                                    onCaptureURL: { uri in onCapture(uri) }
                                )
                            }
                        }
                    }.padding(20)
                }.scrollDismissesKeyboard(.interactively)

                HStack(spacing: 8) {
                    Image(systemName: "sparkles").font(.system(size: 15, weight: .medium)).foregroundStyle(EditsPalette.ink).accessibilityHidden(true)
                    TextField(places.isEmpty ? copy("Ask about nearby restaurants…", "問問附近的餐廳…", "问问附近的餐厅…", "近くのレストランを質問…", "근처 맛집 물어보기…") : copy("Ask about your saved places or paste a link…", "問你的收藏地點，或貼上連結…", "问你的收藏地点，或粘贴链接…", "保存済みの場所について質問、またはリンクを貼り付け…", "저장한 장소를 물어보거나 링크를 붙여넣으세요…"), text: $prompt)
                        .font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($inputFocused).submitLabel(.search)
                        .onSubmit { submitQuery() }
                        .accessibilityIdentifier("live.ai.input").savvyInputFeedback()
                    if !prompt.isEmpty {
                        Button {
                            cancelPendingQuery()
                            prompt = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(EditsPalette.muted).frame(width: 30, height: 30)
                        }.buttonStyle(.plain).accessibilityLabel(copy("Clear", "清除", "清除", "クリア", "지우기"))

                        Button { submitQuery() } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(EditsPalette.ink, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isQuerying)
                        .accessibilityLabel(copy("Ask Savvy AI", "詢問 Savvy AI", "询问 Savvy AI", "Savvy AI に質問", "Savvy AI에게 묻기"))
                        .accessibilityIdentifier("live.ai.submit")
                    }
                }
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(EditsPalette.searchField, in: Capsule())
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .background(EditsPalette.canvas)
            .navigationTitle(copy("Savvy AI", "Savvy AI 助理", "Savvy AI 助手", "Savvy AI", "Savvy AI")).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成", "完成", "完了", "완료"), action: onClose).accessibilityIdentifier("live.ai.close")
                }
            }
        }
        .tint(EditsPalette.ink).foregroundStyle(EditsPalette.ink)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .replacingWithAIConsent(when: showAIConsentSheet) {
            SaveAIConsentSheet(
                consentStore: aiConsentStore,
                onAgree: {
                    guard showAIConsentSheet else { return }
                    let pending = pendingConsentedQuery
                    pendingConsentedQuery = nil
                    showAIConsentSheet = false
                    if let pending {
                        submitQuery(pending)
                    }
                },
                onDecline: {
                    pendingConsentedQuery = nil
                    showAIConsentSheet = false
                }
            )
            .environment(\.appLanguageSettings, language)
        }
        .onChange(of: prompt) { _, newValue in
            if LiveAssistantSubmission.shouldCancelPending(
                forNextPrompt: newValue,
                activeQueryText: activeQueryText,
                pendingSubmission: pendingNearbySubmission
            ) {
                cancelPendingQuery()
            }
        }
        .onChange(of: aiConsentStore.hasConsented) { _, consented in
            if !consented {
                pendingNearbySubmission = nil
                cancelPendingQuery()
            }
        }
        .onDisappear {
            pendingConsentedQuery = nil
            showAIConsentSheet = false
            pendingNearbySubmission = nil
            cancelPendingQuery()
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
        .modifier(LiveAssistantNearbyPrompt(pending: $pendingNearbySubmission) { submission, share in
            runQuery(submission.query, shareLocation: share)
        })
        .accessibilityElement(children: .contain).accessibilityIdentifier("live.ai.sheet")
    }

    private func driverTaxiCard(_ card: LiveGroundedTaxiCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "car.fill")
                    .font(.caption.weight(.semibold))
                Text(copy("TAXI / DRIVER CARD", "司機地址卡", "打车地址卡", "タクシー・運転手用カード", "택시 / 기사님 주소 카드"))
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                Spacer()
            }
            .foregroundStyle(EditsPalette.muted)

            Text(card.localName)
                .font(.title3.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(card.localAddress)
                .font(.body.weight(.medium))
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    copyTaxiAddress(card.localAddress)
                } label: {
                    Label(
                        copiedTaxiAddress
                            ? copy("Copied address", "已複製地址", "已复制地址", "住所をコピーしました", "주소 복사됨")
                            : copy("Copy address", "複製地址", "复制地址", "住所をコピー", "주소 복사"),
                        systemImage: copiedTaxiAddress ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .foregroundStyle(.white)
                    .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.ai.taxiCard.copy")

                Button {
                    onOpenPlace(card.place)
                } label: {
                    Text(copy("Open", "查看", "查看", "開く", "열기"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 42)
                        .foregroundStyle(EditsPalette.ink)
                        .background(EditsPalette.card, in: Capsule())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("live.ai.taxiCard.open")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(EditsPalette.ink, lineWidth: 1.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.ai.taxiCard")
    }

    private func submitQuery(_ overrideText: String? = nil) {
        if let overrideText {
            prompt = overrideText
        }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inputFocused = false
        guard aiConsentStore.hasConsented else {
            pendingConsentedQuery = trimmed
            showAIConsentSheet = true
            return
        }
        let submission = LiveAssistantSubmission(query: trimmed)
        if submission.shouldPromptForNearby(emptyLibrary: places.isEmpty) {
            cancelPendingQuery()
            pendingNearbySubmission = submission
        } else {
            runQuery(trimmed, shareLocation: false)
        }
    }

    private func runQuery(_ trimmed: String, shareLocation: Bool) {
        guard aiConsentStore.hasConsented else { return }
        inFlightTask?.cancel()
        queryRevision &+= 1
        let ticket = queryRevision
        activeQueryText = trimmed
        isQuerying = true
        copiedTaxiAddress = false
        remoteReply = nil

        let snapshotPlaces = places
        let snapshotCity = activeCity
        let snapshotLanguage = language.language
        let remote = remoteQuery

        inFlightTask = Task { @MainActor in
            do {
                let resolved = try await LiveGroundedAssistantClient.resolve(
                    query: trimmed,
                    places: snapshotPlaces,
                    language: snapshotLanguage,
                    activeCity: snapshotCity,
                    shareLocation: shareLocation,
                    remote: remote
                )
                guard !Task.isCancelled, queryRevision == ticket else { return }
                remoteReply = resolved
                isQuerying = false
            } catch is CancellationError {
                if queryRevision == ticket { isQuerying = false }
            } catch {
                guard queryRevision == ticket else { return }
                let local = LiveGroundedPlaceAssistant.evaluate(query: trimmed, in: snapshotPlaces)
                remoteReply = LiveGroundedAssistantClient.fallbackReply(from: local, language: snapshotLanguage)
                isQuerying = false
            }
        }
    }

    private func cancelPendingQuery() {
        pendingNearbySubmission = nil
        inFlightTask?.cancel()
        inFlightTask = nil
        queryRevision &+= 1
        activeQueryText = nil
        isQuerying = false
        remoteReply = nil
        copiedTaxiAddress = false
    }

    private func copyTaxiAddress(_ address: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = address
        #endif
        copiedTaxiAddress = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            copiedTaxiAddress = false
        }
    }

    private func sourceBadge(for source: LiveGroundedAssistantReply.Source) -> String {
        switch source {
        case .gemini:
            return "Gemini"
        case .backendFallback, .localFallback:
            return copy("On-device", "本機", "本地", "オンデバイス", "기기 내")
        }
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

/// Edits-monochrome compact card list for live Google Maps grounding recommendations
/// returned alongside a Savvy AI answer. Every row has >= 44pt touch targets and hands
/// its validated HTTPS URL to Add Clue on `+` tap (never auto-saving).
@MainActor
struct LiveAssistantGroundingPlacesCard: View {
    let places: [LiveAssistantGroundingPlace]
    let onCaptureURL: (String) -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        let validRows: [(place: LiveAssistantGroundingPlace, url: URL)] = LiveGroundedAssistantClient
            .sanitizeGroundingPlaces(places)
            .compactMap { place in
                guard let url = LiveGroundedAssistantClient.validatedPublicHTTPSURL(place.uri) else { return nil }
                return (place, url)
            }
        if !validRows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "map")
                        .font(.caption.weight(.semibold))
                    Text(copy("Live from Google Maps", "Google 地圖即時推薦", "Google 地图实时推荐", "Google マップの最新情報", "Google Maps 실시간 추천"))
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 4)
                    Text("Google Maps")
                        .font(.caption2)
                        .foregroundStyle(EditsPalette.muted)
                }
                .foregroundStyle(EditsPalette.muted)

                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(validRows.enumerated()), id: \.element.place.id) { index, row in
                        HStack(spacing: 8) {
                            Link(destination: row.url) {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .frame(width: 28, height: 28)
                                        .background(EditsPalette.searchField, in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: row.place.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(EditsPalette.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text(verbatim: row.url.host ?? "maps.google.com")
                                            .font(.caption2)
                                            .foregroundStyle(EditsPalette.muted)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.muted)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("live.ai.groundingPlace.link.\(row.place.id)")

                            Button {
                                onCaptureURL(row.place.uri)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(EditsPalette.ink, in: Circle())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .savvyPressFeedback(prominent: true)
                            .accessibilityLabel(copy("Add \(row.place.title) to review", "將 \(row.place.title) 加入待確認線索", "将 \(row.place.title) 加入待确认线索", "\(row.place.title) を確認待ちに追加", "\(row.place.title)을(를) 확인 대기에 추가"))
                            .accessibilityIdentifier("live.ai.groundingPlace.capture.\(row.place.id)")
                        }
                        if index < validRows.count - 1 {
                            Divider()
                                .padding(.vertical, 2)
                        }
                    }
                }

                Text(copy("Source: Google Maps · Tap + to review before saving.", "來源：Google Maps · 點選 + 可先檢視線索再加入收藏。", "来源：Google Maps · 点击 + 可先查看线索再加入收藏。", "出典：Google Maps・＋をタップして確認してから保存できます。", "출처: Google Maps · +를 눌러 확인한 뒤 저장할 수 있어요."))
                    .font(.caption2)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LiveLibraryCard())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live.ai.groundingPlaces")
        }
    }

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }
}

// MARK: - Build 224 Saved & Trips Upward Liquid Glass Sheets

/// Pure helper extracting the first explicit `http(s)://` URL from clipboard text
/// (read strictly on explicit user tap, NEVER on menu expand).
enum LiveSavedCaptureClipboard {
    enum PasteAction: Equatable {
        case captureLink(String)
        case emptyClipboard
    }

    static func extractFirstHTTPURL(from rawText: String?) -> String? {
        guard let rawText else { return nil }
        return SaveSourceHandle.firstHTTPURL(in: rawText)
    }

    /// Reads clipboard only on explicit tap, checking `hasStrings` first to avoid
    /// unnecessary iOS paste prompts when clipboard is empty or non-text.
    static func resolvePasteAction(
        hasStrings: () -> Bool = { UIPasteboard.general.hasStrings },
        readString: () -> String? = { UIPasteboard.general.string }
    ) -> PasteAction {
        guard hasStrings(), let raw = readString() else { return .emptyClipboard }
        if let url = extractFirstHTTPURL(from: raw) {
            return .captureLink(url)
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .emptyClipboard }
        return .captureLink(trimmed)
    }

    /// Resolves strings delivered by SwiftUI native `PasteButton(payloadType: String.self)`
    /// (zero iOS 16+ "Allow Paste" alert).
    static func resolvePastedStrings(_ strings: [String]) -> PasteAction {
        for raw in strings {
            if let url = extractFirstHTTPURL(from: raw) {
                return .captureLink(url)
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return .captureLink(trimmed)
            }
        }
        return .emptyClipboard
    }

    /// Non-prompting clipboard URL pattern probe via `UIPasteboard.general.detectPatterns`.
    /// NEVER reads `.string` on menu expand or foreground.
    static func detectProbableWebURL(
        detect: (@escaping @Sendable (Result<Set<UIPasteboard.DetectionPattern>, Error>) -> Void) -> Void = { completion in
            UIPasteboard.general.detectPatterns(for: [.probableWebURL], completionHandler: completion)
        }
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            detect { result in
                switch result {
                case .success(let patterns):
                    continuation.resume(returning: patterns.contains(.probableWebURL))
                case .failure:
                    continuation.resume(returning: false)
                }
            }
        }
    }
}

/// Floating upward Liquid Glass sheet for Tab 2 (`收藏`):
/// - `.primary`: Quick Filter Card (City / Status / Category + Reset)
/// - `.secondary`: Quick Capture Menu (Paste Link / Screenshot / Manual Search / Conditional Pending Clues)
@MainActor
struct LiveSavedUpwardGlassSheet: View {
    let mode: LiveDockExpandMode
    let selectedCity: LiveCityFilter
    let selectedStatus: PlaceStatus?
    let selectedCategory: PlaceCategory?
    let pendingReviewCount: Int
    let onSelectCity: (LiveCityFilter) -> Void
    let onSelectStatus: (PlaceStatus?) -> Void
    let onSelectCategory: (PlaceCategory?) -> Void
    let onResetFilters: () -> Void
    let onPasteLinkFromClipboard: () -> Void
    let onCapturePhotoOrManual: () -> Void
    var onCapturePhoto: (() -> Void)? = nil
    let onOpenReviewInbox: () -> Void

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var hasAnyFilter: Bool {
        selectedCity != .all || selectedStatus != nil || selectedCategory != nil
    }

    var body: some View {
        switch mode {
        case .collapsed:
            EmptyView()
        case .primary:
            LiveUpwardGlassSheet(identifier: "live.saved.glass.filter") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Label(copy("Quick filter", "快速篩選", "快速筛选", "クイックフィルター", "빠른 필터"), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        Spacer(minLength: 4)
                        if hasAnyFilter {
                            Button(action: onResetFilters) {
                                Text(copy("Reset", "重設", "重置", "リセット", "초기화"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(EditsPalette.card, in: Capsule())
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.saved.glass.filter.reset")
                        }
                    }

                    filterSection(title: copy("City", "城市", "城市", "都市", "도시")) {
                        ForEach(LiveCityFilter.allCases) { option in
                            filterChip(
                                title: option == .all ? copy("All", "全部", "全部", "すべて", "전체") : option.displayName(language: language.language),
                                isSelected: selectedCity == option,
                                id: "live.saved.glass.city.\(option.rawValue)"
                            ) {
                                onSelectCity(option)
                            }
                        }
                    }

                    filterSection(title: copy("Status", "狀態", "状态", "ステータス", "상태")) {
                        filterChip(
                            title: copy("All", "全部", "全部", "すべて", "전체"),
                            isSelected: selectedStatus == nil,
                            id: "live.saved.glass.status.all"
                        ) { onSelectStatus(nil) }
                        filterChip(
                            title: copy("Want to go", "想去", "想去", "行きたい", "가고 싶음"),
                            isSelected: selectedStatus == .wantToGo,
                            id: "live.saved.glass.status.wantToGo"
                        ) { onSelectStatus(selectedStatus == .wantToGo ? nil : .wantToGo) }
                        filterChip(
                            title: copy("Visited", "去過", "去过", "訪問済み", "방문함"),
                            isSelected: selectedStatus == .visited,
                            id: "live.saved.glass.status.visited"
                        ) { onSelectStatus(selectedStatus == .visited ? nil : .visited) }
                    }

                    filterSection(title: copy("Category", "分類", "分类", "カテゴリ", "카테고리")) {
                        filterChip(
                            title: copy("All", "全部", "全部", "すべて", "전체"),
                            isSelected: selectedCategory == nil,
                            id: "live.saved.glass.category.all"
                        ) { onSelectCategory(nil) }
                        ForEach([PlaceCategory.food, .cafe, .bar, .attraction, .shopping], id: \.self) { cat in
                            filterChip(
                                title: cat.displayName(language: language.language),
                                isSelected: selectedCategory == cat,
                                id: "live.saved.glass.category.\(cat.rawValue)"
                            ) {
                                onSelectCategory(selectedCategory == cat ? nil : cat)
                            }
                        }
                    }
                }
            }

        case .secondary:
            LiveUpwardGlassSheet(identifier: "live.saved.glass.capture") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(copy("Quick capture", "快速收存", "快速收藏", "クイック追加", "빠른 추가"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.bottom, 2)

                    actionRow(
                        icon: "link",
                        title: copy("Paste link to save", "貼上連結存店", "粘贴链接存店", "リンクを貼って保存", "링크 붙여넣어 저장"),
                        subtitle: copy("IG · Threads · Google Maps", "IG · Threads · Google Maps", "IG · Threads · Google Maps", "IG・Threads・Google Maps", "IG · Threads · Google Maps"),
                        id: "live.saved.glass.capture.paste",
                        action: onPasteLinkFromClipboard
                    )
                    actionRow(
                        icon: "photo.on.rectangle.angled",
                        title: copy("Import screenshot / photo", "匯入截圖 / 照片找店", "导入截图 / 照片找店", "スクショ / 写真を取り込む", "스크린샷 / 사진 가져오기"),
                        subtitle: nil,
                        id: "live.saved.glass.capture.photo",
                        action: onCapturePhoto ?? onCapturePhotoOrManual
                    )
                    actionRow(
                        icon: "magnifyingglass",
                        title: copy("Search & add manually", "手動搜尋新增地點", "手动搜索添加地点", "手動で検索して追加", "직접 검색해 추가"),
                        subtitle: nil,
                        id: "live.saved.glass.capture.manual",
                        action: onCapturePhotoOrManual
                    )
                    if pendingReviewCount > 0 {
                        Divider().overlay(EditsPalette.hairline)
                        actionRow(
                            icon: "tray.full",
                            title: copy("Pending clues (\(pendingReviewCount))", "待確認線索 (\(pendingReviewCount))", "待确认线索 (\(pendingReviewCount))", "確認待ちの手がかり (\(pendingReviewCount))", "확인 대기 단서 (\(pendingReviewCount))"),
                            subtitle: nil,
                            badgeCount: pendingReviewCount,
                            id: "live.saved.glass.capture.review",
                            action: onOpenReviewInbox
                        )
                    }
                }
            }
        }
    }

    private func filterSection<Chips: View>(title: String, @ViewBuilder chips: () -> Chips) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(EditsPalette.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chips()
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                .overlay(
                    Capsule().stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1 : 0.75)
                )
        }
        .savvyPressFeedback(prominent: isSelected)
        .accessibilityIdentifier(id)
    }

    private func actionRow(
        icon: String,
        title: String,
        subtitle: String?,
        badgeCount: Int? = nil,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 34, height: 34)
                    .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(EditsPalette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if let badgeCount {
                    Text("\(badgeCount)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(EditsPalette.ink, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier(id)
    }
}

/// Floating upward Liquid Glass sheet for Tab 4 (`旅程`):
/// - `.primary`: Gemini AI Quick Planner Card (City + 1/2/3 Days + Pacing + Auto-Trigger CTA)
/// - `.secondary`: Trips Add & Manage Menu (Shared Trips / Paste Link / Manual Search / Pending Clues)
@MainActor
struct LiveTripsUpwardGlassSheet: View {
    let mode: LiveDockExpandMode
    let places: [Place]
    let pendingReviewCount: Int
    @Binding var selectedCity: LiveCityFilter?
    @Binding var selectedDays: Int
    @Binding var selectedPacing: LiveTripAIPacing
    let onStartAIPlan: (LiveCityFilter, Int, LiveTripAIPacing) -> Void
    let onManageTrips: () -> Void
    let onPasteLinkFromClipboard: () -> Void
    let onOpenReviewInbox: () -> Void
    let onCapture: () -> Void
    var onImportStarterPack: (() -> Void)? = nil

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let summaries = LiveTripCitySummary.build(from: places)
        let resolvedCity = selectedCity.flatMap { chosen in
            summaries.contains(where: { $0.city == chosen }) ? chosen : nil
        } ?? summaries.first?.city

        switch mode {
        case .collapsed:
            EmptyView()
        case .primary:
            LiveUpwardGlassSheet(identifier: "live.trips.glass.ai") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(copy("Gemini AI Quick Plan", "Gemini AI 快排", "Gemini AI 快排", "Gemini AI クイックプラン", "Gemini AI 빠른 일정"), systemImage: "sparkles")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        Spacer(minLength: 4)
                        Text(copy("From your saves", "依你的收藏排程", "按你的收藏排程", "保存済みから作成", "내 저장 장소로 생성"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EditsPalette.muted)
                    }

                    if summaries.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(copy(
                                "Save a few places first so Gemini can organize them into a smooth route.",
                                "先收藏幾個想去的地點，Gemini 就能為你排好順路行程。",
                                "先收藏几个想去的地点，Gemini 就能为你排好顺路行程。",
                                "いくつか場所を保存すると、Gemini が効率的なルートに整理します。",
                                "가고 싶은 장소를 몇 곳 저장하면 Gemini가 알찬 동선으로 정리해 드려요."
                            ))
                                .font(.caption)
                                .foregroundStyle(EditsPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                if let onImportStarterPack {
                                    Button(action: onImportStarterPack) {
                                        Text(copy("Import starter spots", "匯入精選地點", "导入精选地点", "おすすめスポットを取り込む", "추천 장소 가져오기"))
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color.white)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(EditsPalette.ink, in: Capsule())
                                    }
                                    .savvyPressFeedback(prominent: true)
                                }
                                Button(action: onCapture) {
                                    Text(copy("Save a place", "先收藏地點", "先收藏地点", "場所を保存する", "장소 먼저 저장하기"))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(Color.white, in: Capsule())
                                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 1))
                                }
                                .savvyPressFeedback()
                            }
                        }
                    } else {
                        // City chips
                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("City", "城市", "城市", "都市", "도시"))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(EditsPalette.muted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(summaries) { summary in
                                        let isSelected = resolvedCity == summary.city
                                        Button {
                                            SaveHaptics.tap()
                                            selectedCity = summary.city
                                        } label: {
                                            HStack(spacing: 5) {
                                                Text(summary.city.displayName(language: language.language))
                                                    .font(.caption.weight(.semibold))
                                                Text("\(summary.totalCount)")
                                                    .font(.caption2.weight(.bold))
                                                    .monospacedDigit()
                                                    .opacity(0.75)
                                            }
                                            .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 36)
                                            .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                            .overlay(Capsule().stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1 : 0.75))
                                        }
                                        .savvyPressFeedback(prominent: isSelected)
                                        .accessibilityIdentifier("live.trips.glass.ai.city.\(summary.city.rawValue)")
                                    }
                                }
                            }
                        }

                        // Day count chips: 1 / 2 / 3 days
                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("Days", "天數", "天数", "日数", "일수"))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(EditsPalette.muted)
                            HStack(spacing: 8) {
                                ForEach([1, 2, 3], id: \.self) { count in
                                    let isSelected = selectedDays == count
                                    Button {
                                        SaveHaptics.tap()
                                        selectedDays = count
                                    } label: {
                                        Text(copy("\(count) \(count == 1 ? "Day" : "Days")", "\(count) 天", "\(count) 天", "\(count)日間", "\(count)일"))
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                                            .frame(maxWidth: .infinity, minHeight: 36)
                                            .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                            .overlay(Capsule().stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1 : 0.75))
                                    }
                                    .savvyPressFeedback(prominent: isSelected)
                                    .accessibilityIdentifier("live.trips.glass.ai.days.\(count)")
                                }
                            }
                        }

                        // Pacing chips: foodie / cafeWalk / highlights
                        VStack(alignment: .leading, spacing: 6) {
                            Text(copy("Pacing", "行程節奏", "行程节奏", "プランのテーマ", "일정 스타일"))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(EditsPalette.muted)
                            HStack(spacing: 8) {
                                ForEach(LiveTripAIPacing.allCases) { option in
                                    let isSelected = selectedPacing == option
                                    Button {
                                        SaveHaptics.tap()
                                        selectedPacing = option
                                    } label: {
                                        Text(option.title(language: language.language))
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                            .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                                            .frame(maxWidth: .infinity, minHeight: 36)
                                            .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                            .overlay(Capsule().stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1 : 0.75))
                                    }
                                    .savvyPressFeedback(prominent: isSelected)
                                    .accessibilityIdentifier("live.trips.glass.ai.pacing.\(option.rawValue)")
                                }
                            }
                        }

                        if let city = resolvedCity {
                            Button {
                                SaveHaptics.tap()
                                onStartAIPlan(city, selectedDays, selectedPacing)
                            } label: {
                                Label(
                                    copy("Start planning with Gemini", "開始用 Gemini 排行程", "开始用 Gemini 排行程", "Gemini でプランを作成", "Gemini로 일정 만들기"),
                                    systemImage: "sparkles"
                                )
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(EditsPalette.ink, in: Capsule())
                            }
                            .savvyPressFeedback(prominent: true)
                            .accessibilityIdentifier("live.trips.glass.ai.start")
                        }
                    }
                }
            }

        case .secondary:
            LiveUpwardGlassSheet(identifier: "live.trips.glass.add") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(copy("Add & manage trips", "旅程新增與管理", "行程添加与管理", "プランの追加と管理", "일정 추가 및 관리"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.bottom, 2)

                    tripsToolRow(
                        icon: "person.2.fill",
                        title: copy("Create / manage shared trips", "建立 / 管理共編行程", "创建 / 管理共编行程", "共有プランを作成・管理", "공유 일정 만들기 / 관리"),
                        id: "live.trips.glass.add.team",
                        action: onManageTrips
                    )

                    tripsToolRow(
                        icon: "link.badge.plus",
                        title: copy("Paste link into list", "貼上連結存進清單", "粘贴链接存进清单", "リンクを貼ってリストに追加", "링크 붙여넣어 리스트에 저장"),
                        id: "live.trips.glass.add.paste",
                        action: onPasteLinkFromClipboard
                    )

                    tripsToolRow(
                        icon: "magnifyingglass",
                        title: copy("Search & add place", "手動搜尋新增地點", "手动搜索添加地点", "場所を検索して追加", "장소 검색해 추가"),
                        id: "live.trips.glass.add.manual",
                        action: onCapture
                    )

                    if pendingReviewCount > 0 {
                        tripsToolRow(
                            icon: "tray.full",
                            title: copy("Pending clues", "待確認線索", "待确认线索", "確認待ちの手がかり", "확인 대기 단서"),
                            badgeCount: pendingReviewCount,
                            id: "live.trips.glass.add.review",
                            action: onOpenReviewInbox
                        )
                    }
                }
            }
        }
    }

    private func tripsToolRow(
        icon: String,
        title: String,
        badgeCount: Int? = nil,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            tripsToolRowLabel(icon: icon, title: title, badgeCount: badgeCount)
        }
        .savvyPressFeedback()
        .accessibilityIdentifier(id)
    }

    private func tripsToolRowLabel(icon: String, title: String, badgeCount: Int?) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(EditsPalette.ink)
                .frame(width: 34, height: 34)
                .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EditsPalette.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let badgeCount {
                Text("\(badgeCount)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(EditsPalette.ink, in: Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(EditsPalette.muted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 46)
        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .contentShape(Rectangle())
    }
}

/// Keep the dock anchored while presenting crisp native Liquid Glass controls.
/// Only scrolls when its content cannot fit (landscape or larger Dynamic Type).
private struct LiveToolPanel<Content: View>: View {
    let identifier: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        LiveUpwardGlassSheet(identifier: identifier) {
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
                    .scrollIndicators(.hidden)
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2, content: content)
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
    }
}

struct LiveToolRow: View {
    let icon: String
    let title: String
    var value: String? = nil
    var selected = false
    var disclosure = true
    let id: String
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .layoutPriority(1)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if let value {
                        Text(value)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(EditsPalette.ink.opacity(0.68))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected || disclosure {
                    Image(systemName: selected ? "checkmark" : "chevron.right")
                        .font(.caption.weight(.bold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundStyle(selected ? EditsPalette.ink : EditsPalette.muted)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(EditsPalette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                selected ? EditsPalette.ink.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

private struct LiveToolChip: View {
    let title: String
    let selected: Bool
    let id: String
    var fillsWidth = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            SaveHaptics.select()
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .bold : .semibold))
                .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 34)
                .background(selected ? EditsPalette.ink : Color.white.opacity(0.68), in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(selected ? Color.clear : EditsPalette.hairline, lineWidth: 0.75)
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

private struct LiveToolFilterGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(EditsPalette.ink.opacity(0.62))
                .padding(.leading, 2)
            ScrollView(.horizontal) {
                HStack(spacing: 6, content: content)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, 2)
    }
}

/// Saved and Map share the same visit status and category, including their summary.
private struct LiveToolPlaceFilters: View {
    let prefix: String
    let status: PlaceStatus?
    let category: PlaceCategory?
    let onStatus: (PlaceStatus?) -> Void
    let onCategory: (PlaceCategory?) -> Void

    @Environment(\.appLanguageSettings) private var language

    static func statusTitle(_ status: PlaceStatus, in language: AppLanguage) -> String {
        switch status {
        case .wantToGo:
            language.localized(english: "Want to go", traditionalChinese: "想去", simplifiedChinese: "想去", japanese: "行きたい", korean: "가고 싶음")
        case .visited:
            language.localized(english: "Visited", traditionalChinese: "去過", simplifiedChinese: "去过", japanese: "訪問済み", korean: "방문함")
        }
    }

    var body: some View {
        let all = language.localized(english: "All", traditionalChinese: "全部", simplifiedChinese: "全部", japanese: "すべて", korean: "전체")
        LiveToolFilterGroup(title: language.localized(english: "Visit status", traditionalChinese: "造訪狀態", simplifiedChinese: "造访状态", japanese: "訪問ステータス", korean: "방문 상태")) {
            LiveToolChip(title: all, selected: status == nil, id: "\(prefix).status.all") { onStatus(nil) }
            ForEach([PlaceStatus.wantToGo, .visited], id: \.self) { option in
                LiveToolChip(
                    title: Self.statusTitle(option, in: language.language), selected: status == option,
                    id: "\(prefix).status.\(option == .visited ? "visited" : "want")"
                ) { onStatus(status == option ? nil : option) }
            }
        }
        LiveToolFilterGroup(title: language.localized(english: "Category", traditionalChinese: "分類", simplifiedChinese: "分类", japanese: "カテゴリ", korean: "카테고리")) {
            LiveToolChip(title: all, selected: category == nil, id: "\(prefix).cat.all") { onCategory(nil) }
            ForEach(PlaceCategory.allCases, id: \.self) { option in
                LiveToolChip(
                    title: option.displayName(language: language.language), selected: category == option,
                    id: "\(prefix).cat.\(option.rawValue)"
                ) { onCategory(category == option ? nil : option) }
            }
        }
    }
}

/// The map dock uses a compact 1-tap Liquid Glass filter & action panel. Legacy quick add remains separate.
@MainActor
struct LiveMapUpwardGlassSheet: View {
    let mode: LiveDockExpandMode
    let savedOnly: Bool
    let selectedStatus: PlaceStatus?
    let selectedCategory: PlaceCategory?
    @Binding var showsHeatZones: Bool
    let onSelectSavedOnly: (Bool) -> Void
    let onSelectStatus: (PlaceStatus?) -> Void
    let onSelectCategory: (PlaceCategory?) -> Void
    let onResetFilters: () -> Void
    let onPasteLinkFromClipboard: () -> Void
    let onCapturePhotoOrManual: () -> Void
    var onCapturePhoto: (() -> Void)? = nil
    var activeFieldFilters: Set<LiveMapFieldFilter> = []
    var onToggleFieldFilter: ((LiveMapFieldFilter) -> Void)? = nil
    var friendLayerEnabled: Bool = false
    var onOpenFriends: (() -> Void)? = nil
    var onPlanMicroRoute: (() -> Void)? = nil

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filtersExpanded = false

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var hasActiveFilters: Bool {
        savedOnly || selectedStatus != nil || selectedCategory != nil || !activeFieldFilters.isEmpty || (showsHeatZones != LiveMapHeatZoneEngine.defaultEnabled)
    }

    private var panelSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }

    private var accordionSpring: Animation? {
        reduceMotion ? nil : .interpolatingSpring(mass: 0.72, stiffness: 240, damping: 22)
    }

    private var accordionTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }

    private var activeDetailSummary: String {
        var parts: [String] = []
        if let selectedStatus {
            parts.append(LiveToolPlaceFilters.statusTitle(selectedStatus, in: language.language))
        }
        if let selectedCategory {
            parts.append(selectedCategory.displayName(language: language.language))
        }
        if activeFieldFilters.contains(.multiSource) {
            parts.append(LiveMapFieldFilter.multiSource.title(language: language.language))
        }
        return parts.isEmpty
            ? copy("All", "全部", "全部", "すべて", "전체")
            : parts.joined(separator: " · ")
    }

    private var hasActiveDetailFilters: Bool {
        selectedStatus != nil || selectedCategory != nil || activeFieldFilters.contains(.multiSource)
    }

    @ViewBuilder
    private var quickFocusRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                LiveToolChip(
                    title: friendLayerEnabled
                        ? copy("Saves + friends", "收藏與朋友", "收藏与朋友", "保存済みと友だち", "저장 및 친구")
                        : copy("Saved only", "只看收藏", "只看收藏", "保存済み", "내 저장만"),
                    selected: savedOnly,
                    id: "live.map.glass.scope.saved"
                ) { onSelectSavedOnly(!savedOnly) }

                if let onToggleFieldFilter {
                    ForEach([LiveMapFieldFilter.openNow, .walk10m]) { filter in
                        LiveToolChip(
                            title: filter.title(language: language.language),
                            selected: activeFieldFilters.contains(filter),
                            id: "live.map.glass.fieldFilter.\(filter.rawValue)"
                        ) { onToggleFieldFilter(filter) }
                    }
                }

                if let onOpenFriends {
                    LiveToolChip(
                        title: friendLayerEnabled
                            ? copy("Friends · On", "朋友 · 已開", "朋友 · 已开", "友だち · オン", "친구 · 켜짐")
                            : copy("Friends", "朋友分享", "朋友分享", "友だち", "친구 공유"),
                        selected: friendLayerEnabled,
                        id: "friends.map.open"
                    ) { onOpenFriends() }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// Label button + unobstructed native `Toggle` so both label tap AND switch swipe/drag work natively.
    private func mapSwitch(_ title: String, icon: String, isOn: Binding<Bool>, id: String) -> some View {
        HStack(spacing: 8) {
            Button {
                SaveHaptics.select()
                withAnimation(panelSpring) { isOn.wrappedValue.toggle() }
            } label: {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            Toggle(title, isOn: Binding(
                get: { isOn.wrappedValue },
                set: { newValue in
                    guard newValue != isOn.wrappedValue else { return }
                    SaveHaptics.select()
                    withAnimation(panelSpring) { isOn.wrappedValue = newValue }
                }
            ))
            .labelsHidden()
            .fixedSize()
            .frame(minHeight: 44)
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 4)
        .tint(EditsPalette.ink)
    }

    var body: some View {
        switch mode {
        case .collapsed:
            EmptyView()
        case .primary:
            LiveToolPanel(identifier: "live.map.glass.filter") {
                HStack(spacing: 8) {
                    Text(copy("Map tools", "地圖工具", "地图工具", "地図ツール", "지도 도구"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.leading, 4)
                    Spacer(minLength: 4)
                    if hasActiveFilters {
                        Button {
                            SaveHaptics.tap()
                            withAnimation(panelSpring) { onResetFilters() }
                        } label: {
                            Text(copy("Reset", "重設", "重置", "リセット", "초기화"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.ink)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(Color.white.opacity(0.68), in: Capsule())
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("live.map.glass.filter.reset")
                    }
                }
                .frame(minHeight: 34)

                // Tier 1: calm 1-row quick focus
                quickFocusRow

                // Tier 1: native glow-zone switch
                mapSwitch(
                    copy("Trending glow zones", "熱議區光暈", "热门区光晕", "注目エリアのグロー表示", "인기 구역 글로우"),
                    icon: showsHeatZones ? "flame.fill" : "flame",
                    isOn: $showsHeatZones,
                    id: "live.map.glass.heatZones"
                )

                // Tier 1: expandable filter summary + half-day route pill
                HStack(spacing: 8) {
                    Button {
                        SaveHaptics.select()
                        withAnimation(accordionSpring) {
                            filtersExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.caption.weight(.semibold))
                            Text(copy("Filters", "篩選條件", "筛选条件", "絞り込み", "필터"))
                                .font(.caption.weight(.semibold))
                            Text("· \(activeDetailSummary)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(hasActiveDetailFilters ? Color.white.opacity(0.86) : EditsPalette.muted)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.bold))
                                .rotationEffect(.degrees(filtersExpanded ? 180 : 0))
                        }
                        .foregroundStyle(hasActiveDetailFilters ? Color.white : EditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(hasActiveDetailFilters ? EditsPalette.ink : Color.white.opacity(0.68), in: Capsule())
                        .overlay(Capsule().stroke(hasActiveDetailFilters ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .savvyPressFeedback(prominent: hasActiveDetailFilters)
                    .accessibilityIdentifier("live.map.glass.filter.expand")

                    if let onPlanMicroRoute {
                        compactActionPill(
                            icon: "point.topleft.down.curvedto.point.bottomright.up",
                            title: copy("Half-day route", "半日路線", "半日路线", "半日ルート", "반나절 코스"),
                            active: false,
                            id: "live.map.glass.action.microRoute",
                            action: onPlanMicroRoute
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }

                // Tier 2: progressive disclosure accordion (Status, Category, Multi-source)
                if filtersExpanded {
                    VStack(alignment: .leading, spacing: 2) {
                        Divider().padding(.vertical, 3)
                        LiveToolPlaceFilters(
                            prefix: "live.map.glass",
                            status: selectedStatus,
                            category: selectedCategory,
                            onStatus: onSelectStatus,
                            onCategory: onSelectCategory
                        )
                        if let onToggleFieldFilter {
                            LiveToolFilterGroup(title: copy("Signals", "社群訊號", "社交信号", "シグナル", "소셜 시그널")) {
                                LiveToolChip(
                                    title: LiveMapFieldFilter.multiSource.title(language: language.language),
                                    selected: activeFieldFilters.contains(.multiSource),
                                    id: "live.map.glass.fieldFilter.\(LiveMapFieldFilter.multiSource.rawValue)"
                                ) { onToggleFieldFilter(.multiSource) }
                            }
                        }
                    }
                    .clipped()
                    .transition(accordionTransition)
                }
            }

        case .secondary:
            LiveUpwardGlassSheet(identifier: "live.map.glass.add") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(copy("Quick add", "快速新增", "快速添加", "クイック追加", "빠른 추가"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.bottom, 2)

                    addMenuRow(
                        icon: "link.badge.plus",
                        title: copy("Paste IG / Threads / Maps link", "貼上 IG / Threads / Maps 連結", "粘贴 IG / Threads / Maps 链接", "IG / Threads / Maps のリンクを貼り付け", "IG / Threads / Maps 링크 붙여넣기"),
                        subtitle: copy("Reads clipboard only when you tap", "點一下才讀取剪貼簿連結", "点一下才读取剪贴板链接", "タップしたときだけクリップボードを読み取ります", "탭할 때만 클립보드를 읽어요"),
                        id: "live.map.glass.add.paste",
                        action: onPasteLinkFromClipboard
                    )
                    addMenuRow(
                        icon: "photo.on.rectangle.angled",
                        title: copy("Import screenshot or photo", "從截圖 / 照片匯入", "从截图 / 照片导入", "スクショ・写真から取り込む", "스크린샷 / 사진에서 가져오기"),
                        subtitle: copy("Extract place clues for review", "從截圖擷取地點線索待確認", "从截图提取地点线索待确认", "画像から場所の手がかりを抽出して確認", "이미지에서 장소 단서를 추출해 확인해요"),
                        id: "live.map.glass.add.photo",
                        action: onCapturePhoto ?? onCapturePhotoOrManual
                    )
                    addMenuRow(
                        icon: "magnifyingglass",
                        title: copy("Search & add manually", "手動搜尋新增", "手动搜索添加", "手動で検索して追加", "직접 검색해 추가"),
                        subtitle: copy("Search by place name or address", "輸入店名或地址精準收藏", "输入店名或地址精准收藏", "店名や住所で検索して正確に保存", "가게 이름이나 주소로 정확하게 저장"),
                        id: "live.map.glass.add.manual",
                        action: onCapturePhotoOrManual
                    )
                }
            }
        }
    }

    private func compactActionPill(icon: String, title: String, active: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
            }
            .foregroundStyle(active ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(active ? EditsPalette.ink : Color.white.opacity(0.68), in: Capsule())
            .overlay(Capsule().stroke(active ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: active)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func addMenuRow(icon: String, title: String, subtitle: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 34, height: 34)
                    .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .savvyPressFeedback()
        .accessibilityIdentifier(id)
    }
}

// MARK: - Build 226 V2 Minimal Canvas: Unified 0ms Search + Savvy AI & Contextual Tool Sheets

/// Pure, 0ms synchronous local search engine spanning Saved, Memory (visited + sanitized notes),
/// and City Trips. Strictly strips machine-imported `Source URL:` / `Venue name:` / `Highlight:`
/// metadata via `LivePlaceNotePersistence.split(rawNote:)` so raw URLs never match or leak.
struct LiveUnifiedSearchResult: Equatable {
    let query: String
    let savedMatches: [Place]
    let memoryMatches: [Place]
    let cityMatches: [LiveTripCitySummary]

    var hasAnyLocalMatch: Bool {
        !savedMatches.isEmpty || !memoryMatches.isEmpty || !cityMatches.isEmpty
    }
}

enum LiveUnifiedSearchEngine {
    static func quickPrompts(for places: [Place], language: AppLanguage) -> [String] {
        if places.isEmpty {
            return LiveAssistantQuickPromptCatalog.discovery.map { $0.title(for: language) }
        }
        let cities = Set(LiveTripCitySummary.build(from: places).map(\.city))
        let hasShanghai = cities.contains(.shanghai)
        switch language {
        case .english:
            return [
                "Taipei 2-day route plan",
                "Quiet cafes I haven't visited",
                "Dinner spots in Taipei tonight",
                hasShanghai ? "Shanghai 1-day walking route" : "Hidden gems from my saves",
            ]
        case .traditionalChinese:
            return [
                "台北 2 天順路行程",
                "今晚大安區吃什麼",
                "台北安靜咖啡廳",
                hasShanghai ? "上海靜安寺推薦" : "還沒去過的口袋名單",
            ]
        case .simplifiedChinese:
            return [
                "台北 2 天顺路行程",
                "今晚大安区吃什么",
                "台北安静咖啡馆",
                hasShanghai ? "上海静安寺推荐" : "还没去过的宝藏名单",
            ]
        case .japanese:
            return [
                "台北2日間ルートプラン",
                "まだ行っていない静かなカフェ",
                "今夜台北でおすすめのディナー",
                hasShanghai ? "上海1日散歩ルート" : "保存リストの穴場スポット",
            ]
        case .korean:
            return [
                "타이베이 2일 동선 일정",
                "아직 안 가본 조용한 카페",
                "오늘 밤 타이베이 저녁 추천",
                hasShanghai ? "상하이 1일 산책 코스" : "저장 목록 속 숨은 명소",
            ]
        }
    }

    static func search(query: String, in places: [Place], language: AppLanguage) -> LiveUnifiedSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LiveUnifiedSearchResult(query: "", savedMatches: [], memoryMatches: [], cityMatches: [])
        }
        let normalized = trimmed.replacingOccurrences(of: "臺", with: "台")
        let sorted = places.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }

        func matchesPlace(_ place: Place) -> Bool {
            let cleanName = place.name.replacingOccurrences(of: "臺", with: "台")
            let cleanAddress = place.address.replacingOccurrences(of: "臺", with: "台")
            if cleanName.localizedStandardContains(normalized)
                || cleanAddress.localizedStandardContains(normalized)
                || AppLanguage.allCases.contains(where: {
                    place.category.displayName(language: $0).localizedStandardContains(normalized)
                }) {
                return true
            }
            let cleanNote = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                .replacingOccurrences(of: "臺", with: "台")
            return !cleanNote.isEmpty && cleanNote.localizedStandardContains(normalized)
        }

        let saved = Array(sorted.filter(matchesPlace).prefix(4))
        let memory = Array(sorted.filter { $0.status == .visited && matchesPlace($0) }.prefix(3))
        let cities = Array(LiveTripsHomeView.filteredCitySummaries(from: places, query: trimmed, language: language).prefix(3))
        return LiveUnifiedSearchResult(
            query: trimmed,
            savedMatches: saved,
            memoryMatches: memory,
            cityMatches: cities
        )
    }

    static func buildAssistantRequest(
        query: String,
        places: [Place],
        language: AppLanguage
    ) -> SaveAssistantQueryRequest {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let locale = language.rawValue
        let inputs: [SaveAssistantPlaceInput] = places
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            .prefix(80)
            .map { place in
                let cleanNote = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                let detectedCity = LiveCityFilter.detect(
                    address: place.address,
                    coordinate: place.hasValidCoordinate ? place.coordinate : nil
                )?.displayName(language: language)
                return SaveAssistantPlaceInput(
                    id: place.id.uuidString,
                    name: place.name,
                    address: place.address,
                    city: detectedCity,
                    category: place.category.rawValue,
                    status: place.status == .visited ? "visited" : "want_to_go",
                    note: cleanNote.isEmpty ? nil : String(cleanNote.prefix(160))
                )
            }
        let detectedCity = LiveCityFilter.allCases
            .first(where: { city in
                city != .all && AppLanguage.allCases.contains(where: {
                    trimmed.localizedStandardContains(city.displayName(language: $0))
                })
            })?
            .displayName(language: language)
        return SaveAssistantQueryRequest(
            query: trimmed,
            locale: locale,
            city: detectedCity,
            places: inputs,
            supportsGroundingSources: true
        )
    }
}

/// Crisp monochrome 3-dot wave (`• • •`) inside Savvy AI's thinking speech bubble.
/// Renders static balanced dots when `accessibilityReduceMotion` is enabled.
@MainActor
private struct LiveThinkingDotsWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeDot = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                let isElevated = !reduceMotion && activeDot == index
                Circle()
                    .fill(EditsPalette.ink)
                    .frame(width: 5, height: 5)
                    .opacity(reduceMotion ? 0.65 : (isElevated ? 1.0 : 0.30))
                    .scaleEffect(isElevated ? 1.22 : 0.92)
                    .offset(y: isElevated ? -2.5 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.68),
                        value: activeDot
                    )
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled else { break }
                activeDot = (activeDot + 1) % 3
            }
        }
        .accessibilityHidden(true)
    }
}

/// State machine for the Camille Duprat style Unified Search + Savvy AI upward card.
enum LiveUnifiedSearchAIState: Equatable {
    case idle
    case thinking(query: String, phase: Int)
    case answered(
        query: String,
        answer: String,
        matchedPlaceIDs: [UUID],
        groundingPlaces: [LiveAssistantGroundingPlace],
        detectedURL: String?
    )
    case failed(query: String, message: String)

    var isThinking: Bool {
        if case .thinking = self { return true }
        return false
    }

    var isAnswered: Bool {
        if case .answered = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Renders Savvy AI assistant replies into crisp native styled text (`**bold**`, `*italic*`, `` `code` ``)
/// with ZERO visible raw `**` or `###` Markdown noise, including CJK-adjacent bold spans like `**讚鐵板燒**：`.
nonisolated enum LiveAssistantMarkdownRenderer {
    /// Normalizes heading hashes (`### Title` -> `**Title**`) and bullet asterisks (`* Item` -> `• Item`)
    /// per line before inline emphasis parsing.
    static func preprocessMarkdownLines(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        let processed: [String] = lines.map { line in
            let trimmedLeading = line.drop(while: { $0 == " " || $0 == "\t" })
            // Convert ATX headings (`# ...` .. `###### ...`) into clean bold lines without `###`
            if trimmedLeading.hasPrefix("#") {
                let hashPrefix = trimmedLeading.prefix(while: { $0 == "#" })
                if hashPrefix.count <= 6 {
                    let afterHashes = trimmedLeading.dropFirst(hashPrefix.count)
                    if afterHashes.first == " " || afterHashes.first == "\t" {
                        let headingBody = afterHashes
                            .trimmingCharacters(in: .whitespaces)
                            .replacingOccurrences(of: "**", with: "")
                        return headingBody.isEmpty ? "" : "**\(headingBody)**"
                    }
                }
            }
            // Convert markdown list bullets (`* ` or `- `) to crisp typographic bullet (`• `)
            if trimmedLeading.hasPrefix("* ") {
                return "• " + String(trimmedLeading.dropFirst(2))
            }
            if trimmedLeading.hasPrefix("- ") {
                return "• " + String(trimmedLeading.dropFirst(2))
            }
            return line
        }
        return processed.joined(separator: "\n")
    }

    /// Defensive plain-text fallback that guarantees zero stray `**` or leading `###` tokens.
    static func stripResidualMarkdownTokens(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            var cleaned = line.replacingOccurrences(of: "**", with: "")
            let trimmed = cleaned.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count <= 6 {
                    let rest = trimmed.dropFirst(hashes.count)
                    if rest.first == " " || rest.first == "\t" {
                        cleaned = rest.trimmingCharacters(in: .whitespaces)
                    }
                }
            }
            return cleaned
        }
        return lines.joined(separator: "\n")
    }

    private static func parseInlineSegment(_ segment: String) -> AttributedString {
        guard !segment.isEmpty else { return AttributedString() }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: segment, options: options) {
            let rendered = String(parsed.characters)
            if !rendered.contains("**") {
                return parsed
            }
        }
        return AttributedString(stripResidualMarkdownTokens(segment))
    }

    /// Parses Markdown into a clean `AttributedString` with native `.stronglyEmphasized` bold spans
    /// (working reliably even adjacent to full-width CJK punctuation like `**讚鐵板燒**：`) and zero `**`/`###`.
    static func attributedText(from raw: String) -> AttributedString {
        let preprocessed = preprocessMarkdownLines(raw)
        guard preprocessed.contains("**") else {
            return parseInlineSegment(preprocessed)
        }

        // Split explicitly on `**` pairs so CJK punctuation adjacency (`**讚鐵板燒**：`, `**台北（大安）**`)
        // always renders as real bold instead of falling afoul of CommonMark flanking rules.
        let parts = preprocessed.components(separatedBy: "**")
        // Pair count: if parts.count is even, the final `**` was unbalanced — keep it unbolded & stripped.
        let completeBoldPairCount = (parts.count - 1) / 2
        var result = AttributedString()
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty else { continue }
            let isBoldSpan = index.isMultiple(of: 2) == false && (index / 2) < completeBoldPairCount
            if isBoldSpan {
                var boldPart = parseInlineSegment(part)
                boldPart.inlinePresentationIntent = .stronglyEmphasized
                result.append(boldPart)
            } else {
                result.append(parseInlineSegment(part))
            }
        }
        // Final guarantee: zero literal `**` or `###` survives
        if String(result.characters).contains("**") || String(result.characters).contains("###") {
            return AttributedString(stripResidualMarkdownTokens(preprocessed))
        }
        return result
    }
}

/// Pure routing helper for unified Search + Savvy AI sheet opening behavior.
nonisolated enum LiveUnifiedSearchSheetRouter {
    /// When the user already has an active multi-turn conversation (or Savvy AI is thinking),
    /// opening the unified sheet jumps directly into the conversation so turns are immediately readable.
    static func shouldOpenDirectlyIntoChat(existingTurnCount: Int, isThinking: Bool) -> Bool {
        existingTurnCount > 0 || isThinking
    }
}

/// Interactive bottom composer bar embedded directly inside the unified Search / Savvy AI sheet
/// The sheet header owns the single assistant avatar, even while editing the draft.
@MainActor
struct LiveUnifiedBottomSearchBar: View {
    @Binding var query: String
    let aiState: LiveUnifiedSearchAIState
    var focusBinding: FocusState<Bool>.Binding? = nil
    var isEmbeddedInUnifiedSheet: Bool = false
    let onClear: () -> Void
    let onAskSavvy: () -> Void
    let onStopAI: () -> Void
    var onDismiss: (() -> Void)? = nil
    var onTools: (() -> Void)? = nil
    var onTrips: (() -> Void)? = nil
    var suggestedPrompt: String? = nil

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var placeholderText: String {
        copy("Search places, notes, or ask Savvy…", "搜尋地點、筆記，或問 Savvy…", "搜索地点、笔记，或问 Savvy…", "場所やメモを検索、または Savvy に質問…", "장소, 메모 검색 또는 Savvy에게 묻기…")
    }

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let promptView = Text(placeholderText)
            .foregroundStyle(Color(hex: "6E6D6A"))

        HStack(spacing: 4) {
            if trimmed.isEmpty, !aiState.isThinking, let onTools {
                Button(action: onTools) {
                    Image(systemName: suggestedPrompt == nil ? "chevron.backward" : "plus")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(copy("Toggle prompts", "切換建議問法", "切换建议问法", "質問候補を切り替える", "추천 질문 전환"))
                .accessibilityIdentifier("live.searchAI.prompts")
            }
            Group {
                if let focusBinding {
                    TextField("", text: $query, prompt: promptView)
                        .focused(focusBinding)
                } else {
                    TextField("", text: $query, prompt: promptView)
                }
            }
            .font(.subheadline)
            .foregroundStyle(EditsPalette.ink)
            .tint(EditsPalette.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit {
                if !trimmed.isEmpty { onAskSavvy() }
            }
            .accessibilityIdentifier("live.searchAI.field")

            if aiState.isThinking {
                Button {
                    SaveHaptics.tap()
                    onStopAI()
                } label: {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .frame(width: 32, height: 32)
                        .background(Color.saveError, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityLabel(copy("Stop Savvy AI", "停止 Savvy AI", "停止 Savvy AI", "Savvy AI を停止", "Savvy AI 중지"))
                .accessibilityIdentifier("live.searchAI.stop")
            } else if !trimmed.isEmpty {
                Button {
                    SaveHaptics.tap()
                    onClear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(EditsPalette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Clear search", "清除搜尋", "清除搜索", "検索をクリア", "검색 지우기"))
                .accessibilityIdentifier("live.searchAI.clear")

                Button {
                    SaveHaptics.tap()
                    onAskSavvy()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                        Text(copy("Ask AI", "問 Savvy", "问 Savvy", "AI に聞く", "AI에게 묻기"))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(EditsPalette.ink, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.searchAI.ask")
            } else if isEmbeddedInUnifiedSheet {
                if let onTrips {
                    Button(action: onTrips) {
                        Image(systemName: "bookmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(copy("My trips", "我的行程", "我的行程", "旅行プラン", "내 일정"))
                    .accessibilityIdentifier("live.searchAI.trips")
                }
                if let suggestedPrompt {
                    Button {
                        query = suggestedPrompt
                        focusBinding?.wrappedValue = true
                    } label: {
                        Image(systemName: "arrow.up.right").foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(EditsPalette.ink, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(copy("Use prompt", "填入建議問句", "填入建议问题", "質問を入力", "추천 질문 입력"))
                    .accessibilityIdentifier("live.searchAI.fill")
                }
            } else if let onDismiss {
                Button {
                    SaveHaptics.tap()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 30, height: 30)
                        .background(EditsPalette.card, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityLabel(copy("Dismiss search", "關閉搜尋", "关闭搜索", "検索を閉じる", "검색 닫기"))
                .accessibilityIdentifier("live.searchAI.dismiss")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: isEmbeddedInUnifiedSheet ? 54 : 52, maxHeight: isEmbeddedInUnifiedSheet ? 56 : 52)
        .foregroundStyle(EditsPalette.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.bar")
    }
}

/// Unified single-layer Search + Savvy AI card with integrated bottom composer (zero detached floating input pill).
@MainActor
struct LiveUnifiedSearchAIUpwardSheet: View {
    let query: String
    let places: [Place]
    let aiState: LiveUnifiedSearchAIState
    var prefersTripPrompts: Bool = false
    var resumableChatTurnCount: Int = 0
    var onResumeChat: (() -> Void)? = nil
    let onSelectPrompt: (String) -> Void
    let onAskSavvy: (String) -> Void
    let onStopAI: () -> Void
    let onResetToSearch: () -> Void
    let onOpenPlace: (Place) -> Void
    let onOpenCityPlanner: (LiveCityFilter) -> Void
    let onCaptureURL: (String) -> Void
    var onDismiss: (() -> Void)? = nil
    var composerQuery: Binding<String>? = nil
    var composerFocusBinding: FocusState<Bool>.Binding? = nil
    var onComposerClear: (() -> Void)? = nil
    var onComposerAskSavvy: (() -> Void)? = nil
    var isFullScreenSheet: Bool = false
    var savedThreads: [SavvyAIChatThreadRecord] = []
    var onOpenHistory: (() -> Void)? = nil
    var onSelectHistoryThread: ((SavvyAIChatThreadRecord) -> Void)? = nil
    var onPickOpenNearby: (() -> Void)? = nil
    var onPlanMicroRoute: (() -> Void)? = nil
    var avatarSpace: Namespace.ID?

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var companionMood: SavvyCompanionMood {
        if aiState.isThinking { return .thinking }
        if aiState.isFailed { return .confused }
        if aiState.isAnswered { return .happy }
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .searching }
        return .listening
    }

    var body: some View {
        let contentBody = VStack(spacing: 0) {
            // Top header (in legacy floating mode includes grabber + drag-to-dismiss; in native full-screen .sheet uses native drag indicator)
            VStack(spacing: 8) {
                if !isFullScreenSheet {
                    Capsule()
                        .fill(EditsPalette.hairline)
                        .frame(width: 36, height: 4)
                        .padding(.top, 8)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 9) {
                    SavvyAIAvatar(size: SavvyAIAvatar.headerSize, mood: companionMood)
                        .modifier(SavvyAIAnchor(space: avatarSpace))
                    Text(copy("Search your map or ask Savvy", "搜尋你的收藏，或直接問 Savvy", "搜索你的收藏，或直接问 Savvy", "マップを検索、または Savvy に質問", "내 지도 검색 또는 Savvy에게 묻기"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)

                    if !savedThreads.isEmpty, let onOpenHistory {
                        Button {
                            SaveHaptics.tap()
                            onOpenHistory()
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(EditsPalette.ink)
                                .frame(width: 30, height: 30)
                                .background(EditsPalette.card, in: Circle())
                                .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityLabel(copy("Chat history (\(savedThreads.count))", "歷史對話紀錄（\(savedThreads.count)）", "历史对话记录（\(savedThreads.count)）", "チャット履歴（\(savedThreads.count)）", "대화 기록 (\(savedThreads.count))"))
                        .accessibilityIdentifier("live.searchAI.history")
                    }

                    if let onDismiss {
                        Button {
                            SaveHaptics.tap()
                            onDismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(EditsPalette.ink)
                                .frame(width: 30, height: 30)
                                .background(EditsPalette.card, in: Circle())
                                .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityLabel(copy("Close search", "關閉搜尋", "关闭搜索", "検索を閉じる", "검색 닫기"))
                        .accessibilityIdentifier("live.searchAI.close")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isFullScreenSheet ? 14 : 0)
                .padding(.bottom, 12)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: isFullScreenSheet ? 10_000 : 24)
                    .onEnded { value in
                        guard !isFullScreenSheet else { return }
                        if value.translation.height > 44, abs(value.translation.height) > abs(value.translation.width) * 1.3 {
                            onDismiss?()
                        }
                    }
            )

            Rectangle()
                .fill(Color(hex: "E6E5E2"))
                .frame(height: 1)

            VStack(spacing: 10) {
                if aiState == .idle, resumableChatTurnCount > 0, let onResumeChat {
                    Button {
                        SaveHaptics.tap()
                        onResumeChat()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .accessibilityHidden(true)
                            Text(
                                copy(
                                    "Resume AI chat (\(resumableChatTurnCount))",
                                    "繼續剛才的 AI 對話（\(resumableChatTurnCount) 則）",
                                    "继续刚才的 AI 对话（\(resumableChatTurnCount) 条）",
                                    "さっきの AI チャットを再開（\(resumableChatTurnCount)件）",
                                    "이전 AI 대화 이어하기 (\(resumableChatTurnCount)개)"
                                )
                            )
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(EditsPalette.ink, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("live.searchAI.resumeChat")
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        switch aiState {
                        case .thinking(let activeQuery, let phase):
                            thinkingContent(query: activeQuery, phase: phase)
                        case .answered(let activeQuery, let answer, let matchedIDs, let grounding, let detectedURL):
                            answeredContent(
                                query: activeQuery,
                                answer: answer,
                                matchedIDs: matchedIDs,
                                grounding: grounding,
                                detectedURL: detectedURL
                            )
                        case .failed(let activeQuery, let message):
                            failedContent(query: activeQuery, message: message)
                        case .idle:
                            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                emptyPromptsContent
                            } else {
                                instantLocalResultsContent(query: trimmed)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(maxWidth: .infinity, maxHeight: isFullScreenSheet ? .infinity : 360)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, isFullScreenSheet ? 8 : 12)
            .frame(maxWidth: .infinity, maxHeight: isFullScreenSheet ? .infinity : nil, alignment: .top)

            if !isFullScreenSheet, let composerQuery {
                Rectangle()
                    .fill(Color(hex: "E6E5E2"))
                    .frame(height: 1)

                LiveUnifiedBottomSearchBar(
                    query: composerQuery,
                    aiState: aiState,
                    focusBinding: composerFocusBinding,
                    isEmbeddedInUnifiedSheet: true,
                    onClear: onComposerClear ?? {},
                    onAskSavvy: onComposerAskSavvy ?? { onAskSavvy(composerQuery.wrappedValue) },
                    onStopAI: onStopAI,
                    onDismiss: onDismiss
                )
            }
        }

        Group {
            if isFullScreenSheet {
                contentBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                contentBody
                    .background(
                        EditsPalette.canvas.opacity(0.98),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(EditsPalette.hairline, lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(0.10), radius: 18, x: 0, y: 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.sheet")
    }

    private var emptyPromptsContent: some View {
        let basePrompts = LiveUnifiedSearchEngine.quickPrompts(for: places, language: language.language)
        let prompts: [String] = {
            guard prefersTripPrompts, !places.isEmpty else { return basePrompts }
            let topCities = LiveTripCitySummary.build(from: places).prefix(2).map(\.city)
            if let primary = topCities.first {
                let primaryName = primary.displayName(language: language.language)
                let secondaryPrompt: String = {
                    if let second = topCities.dropFirst().first {
                        let secondName = second.displayName(language: language.language)
                        return copy(
                            "\(secondName) 1-day walking route",
                            "\(secondName)一日散步行程",
                            "\(secondName)一日散步行程",
                            "\(secondName)1日散歩ルート",
                            "\(secondName) 1일 산책 코스"
                        )
                    }
                    return copy(
                        "Weekend cafe & walk route",
                        "週末咖啡廳散步路線",
                        "周末咖啡馆散步路线",
                        "週末のカフェ＆散歩コース",
                        "주말 카페 & 산책 코스"
                    )
                }()
                let primaryPrompt = copy(
                    "\(primaryName) 2-day route plan",
                    "\(primaryName) 2 天順路行程",
                    "\(primaryName) 2 天顺路行程",
                    "\(primaryName)2日間ルートプラン",
                    "\(primaryName) 2일 동선 일정"
                )
                let tailPrompts: [String] = [
                    copy("Weekend cafe & walk route", "週末咖啡廳散步路線", "周末咖啡馆散步路线", "週末のカフェ＆散歩コース", "주말 카페 & 산책 코스"),
                    copy("Hidden gems from my saves", "還沒去過的口袋名單", "还没去过的宝藏名单", "保存リストの穴場スポット", "저장 목록 속 숨은 명소"),
                ]
                var combined = [primaryPrompt, secondaryPrompt]
                for item in tailPrompts where !combined.contains(item) && combined.count < 4 {
                    combined.append(item)
                }
                return combined
            }
            switch language.language {
            case .english:
                return [
                    "Taipei 2-day route plan",
                    "Shanghai 1-day walking route",
                    "Weekend cafe & walk route",
                    "Hidden gems from my saves",
                ]
            case .traditionalChinese:
                return [
                    "台北 2 天順路行程",
                    "上海一日散步行程",
                    "週末咖啡廳散步路線",
                    "還沒去過的口袋名單",
                ]
            case .simplifiedChinese:
                return [
                    "台北 2 天顺路行程",
                    "上海一日散步行程",
                    "周末咖啡馆散步路线",
                    "还没去过的宝藏名单",
                ]
            case .japanese:
                return [
                    "台北2日間ルートプラン",
                    "上海1日散歩ルート",
                    "週末のカフェ＆散歩コース",
                    "保存リストの穴場スポット",
                ]
            case .korean:
                return [
                    "타이베이 2일 동선 일정",
                    "상하이 1일 산책 코스",
                    "주말 카페 & 산책 코스",
                    "저장 목록 속 숨은 명소",
                ]
            }
        }()
        let recent = Array(places.sorted { $0.createdAt > $1.createdAt }.prefix(3))
        return VStack(alignment: .leading, spacing: 12) {
            if onPickOpenNearby != nil || onPlanMicroRoute != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("On the map right now", "現在就能走", "现在就能走", "今すぐマップで使う", "지금 지도에서 바로 쓰기"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    HStack(spacing: 8) {
                        if let onPickOpenNearby {
                            Button {
                                SaveHaptics.tap()
                                onPickOpenNearby()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "clock.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                    Text(copy("Open nearby", "附近營業中口袋名單", "附近营业中口袋名单", "近くで営業中", "주변 영업 중"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.80)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(EditsPalette.ink.opacity(0.16), lineWidth: 0.75)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.searchAI.quick.openNearby")
                        }
                        if let onPlanMicroRoute {
                            Button {
                                SaveHaptics.tap()
                                onPlanMicroRoute()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                    Text(copy("Plan micro-route", "排半日順路微行程", "排半日顺路微行程", "半日ルート作成", "반나절 동선 짜기"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.80)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(EditsPalette.ink.opacity(0.16), lineWidth: 0.75)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .savvyPressFeedback()
                            .accessibilityIdentifier("live.searchAI.quick.microRoute")
                        }
                    }
                }
            }

            // City-aware quick prompt chips
            VStack(alignment: .leading, spacing: 6) {
                Text(copy("Try asking", "試試這樣問", "试试这样问", "こんな聞き方も", "이렇게 물어보세요"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(EditsPalette.muted)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(prompts, id: \.self) { prompt in
                        Button {
                            SaveHaptics.tap()
                            onSelectPrompt(prompt)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(EditsPalette.ink)
                                Text(prompt)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.84)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
                            )
                        }
                        .savvyPressFeedback()
                    }
                }
            }

            if !savedThreads.isEmpty, let onSelectHistoryThread {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(copy("Recent chats", "最近對話", "最近对话", "最近のチャット", "최근 대화"))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(EditsPalette.muted)
                        Spacer(minLength: 4)
                        if savedThreads.count > 3, let onOpenHistory {
                            Button {
                                SaveHaptics.tap()
                                onOpenHistory()
                            } label: {
                                HStack(spacing: 2) {
                                    Text(copy("View all (\(savedThreads.count))", "查看全部 (\(savedThreads.count))", "查看全部 (\(savedThreads.count))", "すべて表示 (\(savedThreads.count))", "모두 보기 (\(savedThreads.count))"))
                                        .font(.caption2.weight(.bold))
                                        .monospacedDigit()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .foregroundStyle(EditsPalette.ink)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("live.searchAI.recentThreads.viewAll")
                        }
                    }

                    ForEach(Array(savedThreads.prefix(3))) { thread in
                        recentThreadRow(thread: thread, onSelect: onSelectHistoryThread)
                    }
                }
            }

            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("Recent saves", "最近收藏", "最近收藏", "最近の保存", "최근 저장"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(recent) { place in
                        placeResultRow(place: place, subtitleOverride: nil)
                    }
                }
            }
        }
    }

    private func instantLocalResultsContent(query trimmed: String) -> some View {
        let result = LiveUnifiedSearchEngine.search(query: trimmed, in: places, language: language.language)
        return VStack(alignment: .leading, spacing: 11) {
            if !result.savedMatches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("Your Saved (\(result.savedMatches.count))", "你的收藏 (\(result.savedMatches.count))", "你的收藏 (\(result.savedMatches.count))", "保存済み (\(result.savedMatches.count))", "내 저장 장소 (\(result.savedMatches.count))"))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(result.savedMatches) { place in
                        placeResultRow(place: place, subtitleOverride: nil)
                    }
                }
            }

            if !result.memoryMatches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("Walk Footprints (\(result.memoryMatches.count))", "散步足跡 (\(result.memoryMatches.count))", "散步足迹 (\(result.memoryMatches.count))", "散歩の足あと (\(result.memoryMatches.count))", "산책 발자취 (\(result.memoryMatches.count))"))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(result.memoryMatches) { place in
                        let note = LivePlaceNotePersistence.split(rawNote: place.note, sourceURL: place.sourceUrl).personalNote
                        placeResultRow(place: place, subtitleOverride: note.isEmpty ? nil : note)
                    }
                }
            }

            if !result.cityMatches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("City Trips", "城市行程", "城市行程", "都市プラン", "도시 일정"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(result.cityMatches) { summary in
                        Button {
                            SaveHaptics.tap()
                            onOpenCityPlanner(summary.city)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "suitcase.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(EditsPalette.ink)
                                    .frame(width: 32, height: 32)
                                    .background(EditsPalette.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(summary.city.displayName(language: language.language))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                    Text(copy("\(summary.totalCount) saved · Plan route", "\(summary.totalCount) 間收藏 · 排行程", "\(summary.totalCount) 处收藏 · 排行程", "\(summary.totalCount)件保存・ルート作成", "\(summary.totalCount)곳 저장 · 일정 짜기"))
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(EditsPalette.muted)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(minHeight: 44)
                            .background(Color.white.opacity(0.90), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
                        }
                        .savvyPressFeedback()
                    }
                }
            }

            if !result.hasAnyLocalMatch {
                Text(copy("Not in your saves yet for “\(trimmed)”.", "你的收藏裡還沒有「\(trimmed)」。", "你的收藏里还没有“\(trimmed)”。", "保存済みに「\(trimmed)」はまだありません。", "저장한 장소에 ‘\(trimmed)’이(가) 아직 없어요."))
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
            }

            // Always offer 1-tap Gemini AI escalation row at bottom
            Button {
                SaveHaptics.tap()
                onAskSavvy(trimmed)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .bold))
                    Text(copy("Ask Savvy AI about “\(trimmed)”", "讓 Savvy AI 幫你找「\(trimmed)」", "让 Savvy AI 帮你找“\(trimmed)”", "Savvy AI に「\(trimmed)」を聞く", "Savvy AI에게 ‘\(trimmed)’ 물어보기"))
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(EditsPalette.ink, in: Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.searchAI.escalateRow")
        }
    }

    private func thinkingContent(query activeQuery: String, phase: Int) -> some View {
        let bubbleText = phase % 2 == 0
            ? copy("Scanning your saved places…", "正在翻你的收藏…", "正在翻看你的收藏…", "保存済みの場所を確認中…", "저장한 장소를 살펴보는 중…")
            : copy("Comparing venues & routes…", "比對地點與路線…", "比对地点与路线…", "スポットとルートを比較中…", "장소와 동선을 비교하는 중…")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // Mosey-matched crisp black-bordered speech bubble with animated monochrome dots
                HStack(spacing: 8) {
                    Text(bubbleText)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    LiveThinkingDotsWave()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(EditsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(EditsPalette.ink, lineWidth: 1.5)
                )
                Spacer(minLength: 4)
            }

            HStack {
                Text("「\(activeQuery)」")
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    SaveHaptics.tap()
                    onStopAI()
                } label: {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 9, height: 9)
                        Text(copy("Stop", "停止", "停止", "停止", "중지"))
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Color.saveError, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("live.searchAI.thinkingStop")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.thinking")
    }

    private func answeredContent(
        query activeQuery: String,
        answer: String,
        matchedIDs: [UUID],
        grounding: [LiveAssistantGroundingPlace],
        detectedURL: String?
    ) -> some View {
        let byID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        let matchedPlaces = matchedIDs.compactMap { byID[$0] }
        let validGrounding: [(place: LiveAssistantGroundingPlace, url: URL)] = grounding.compactMap { item in
            guard let url = URL(string: item.uri),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return nil }
            return (item, url)
        }

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(copy("Savvy AI Recommendation", "Savvy AI 推薦", "Savvy AI 推荐", "Savvy AI のおすすめ", "Savvy AI 추천"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(activeQuery)
                        .font(.caption2)
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    SaveHaptics.tap()
                    onResetToSearch()
                } label: {
                    Text(copy("Ask more", "繼續問", "继续问", "続けて質問", "더 물어보기"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(EditsPalette.card, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("live.searchAI.askMore")
            }

            // Mosey-matched monochrome recommendation card (styled Markdown, zero raw `**` asterisks)
            Text(LiveAssistantMarkdownRenderer.attributedText(from: answer))
                .font(.subheadline)
                .foregroundStyle(EditsPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(EditsPalette.ink, lineWidth: 1.25)
                )

            if !matchedPlaces.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("From your saves", "來自你的收藏", "来自你的收藏", "あなたの保存から", "내 저장 장소에서"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(matchedPlaces) { place in
                                Button {
                                    SaveHaptics.tap()
                                    onOpenPlace(place)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: place.category.iconName)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(place.name)
                                            .font(.caption.weight(.bold))
                                            .lineLimit(1)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .opacity(0.7)
                                    }
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                                    .background(EditsPalette.ink, in: Capsule())
                                }
                                .savvyPressFeedback(prominent: true)
                            }
                        }
                    }
                }
            }

            if !validGrounding.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("Google Maps grounding", "Google Maps 參考地點", "Google Maps 参考地点", "Google Maps の参考スポット", "Google Maps 참고 장소"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(EditsPalette.muted)
                    ForEach(validGrounding.prefix(3), id: \.place.id) { row in
                        HStack(spacing: 8) {
                            Link(destination: row.url) {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .frame(width: 26, height: 26)
                                        .background(EditsPalette.card, in: Circle())
                                    Text(verbatim: row.place.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(EditsPalette.muted)
                                }
                                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            }
                            Button {
                                SaveHaptics.tap()
                                onCaptureURL(row.place.uri)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .frame(width: 30, height: 30)
                                    .background(EditsPalette.ink, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
                    }
                }
            }

            if let detectedURL, !detectedURL.isEmpty {
                Button {
                    SaveHaptics.tap()
                    onCaptureURL(detectedURL)
                } label: {
                    Label(copy("Extract places from link", "解析此連結中的地點線索", "解析此链接中的地点线索", "リンクから場所の手がかりを抽出", "링크에서 장소 단서 추출"), systemImage: "link.badge.plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.answered")
    }

    private func failedContent(query activeQuery: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(EditsPalette.muted)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(EditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    SaveHaptics.tap()
                    onAskSavvy(activeQuery)
                } label: {
                    Text(copy("Retry", "重試", "重试", "再試行", "다시 시도"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    SaveHaptics.tap()
                    onResetToSearch()
                } label: {
                    Text(copy("Back to search", "回本機搜尋", "回本地搜索", "検索に戻る", "검색으로 돌아가기"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentThreadRow(
        thread: SavvyAIChatThreadRecord,
        onSelect: @escaping (SavvyAIChatThreadRecord) -> Void
    ) -> some View {
        let city = LiveCityFilter(rawValue: thread.cityRawValue) ?? .all
        let titleText = LiveUnifiedChatHistoryFormatting.displayTitle(for: thread, language: language.language)
        let metaText = LiveUnifiedChatHistoryFormatting.compactMeta(for: thread, city: city, language: language.language)
        return Button {
            SaveHaptics.tap()
            onSelect(thread)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 28, height: 28)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: titleText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(verbatim: metaText)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: "6E6D6A"))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6D6A"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Color(hex: "F7F7F5"), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color(hex: "E6E5E2"), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .savvyPressFeedback()
        .accessibilityIdentifier("live.searchAI.recentThread.\(thread.id.uuidString)")
    }

    private func placeResultRow(place: Place, subtitleOverride: String?) -> some View {
        Button {
            SaveHaptics.tap()
            onOpenPlace(place)
        } label: {
            HStack(spacing: 10) {
                LiveSavedPlaceCover(place: place)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(subtitleOverride ?? place.address)
                        .font(.caption2)
                        .foregroundStyle(EditsPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(place.status == .visited ? copy("Visited", "去過", "去过", "訪問済み", "방문함") : copy("Want", "想去", "想去", "行きたい", "가고 싶음"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(place.status == .visited ? Color.white : EditsPalette.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(place.status == .visited ? EditsPalette.ink : EditsPalette.card, in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .background(Color.white.opacity(0.90), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        }
        .savvyPressFeedback()
    }
}

// MARK: - Persistent AI Chat History Formatting & Monochrome List View (Build 250)

enum LiveUnifiedChatHistoryFormatting {
    static func displayTitle(for thread: SavvyAIChatThreadRecord, language: AppLanguage) -> String {
        let trimmed = thread.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let derived = SavvyAIChatThreadRecord.derivedTitle(from: thread.turns)
        if !derived.isEmpty { return derived }
        return language.localized(
            english: "Untitled chat",
            traditionalChinese: "未命名對話",
            simplifiedChinese: "未命名对话",
            japanese: "無題のチャット",
            korean: "제목 없는 대화"
        )
    }

    static func assistantPreview(for thread: SavvyAIChatThreadRecord) -> String? {
        guard let assistant = thread.turns.last(where: { $0.role == .assistant && !$0.isError }) else {
            return nil
        }
        let cleaned = assistant.text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        return cleaned.isEmpty ? nil : cleaned
    }

    static func relativeTimestamp(
        _ date: Date,
        relativeTo now: Date = Date(),
        language: AppLanguage
    ) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 60 {
            return language.localized(
                english: "Just now",
                traditionalChinese: "剛剛",
                simplifiedChinese: "刚刚",
                japanese: "たった今",
                korean: "방금 전"
            )
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: language.localeIdentifier)
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func compactMeta(
        for thread: SavvyAIChatThreadRecord,
        city: LiveCityFilter,
        relativeTo now: Date = Date(),
        language: AppLanguage
    ) -> String {
        var parts: [String] = []
        if city != .all {
            parts.append(city.displayName(language: language))
        }
        let msgCount = thread.turns.count
        parts.append(language.localized(
            english: "\(msgCount) msgs",
            traditionalChinese: "\(msgCount) 則",
            simplifiedChinese: "\(msgCount) 条",
            japanese: "\(msgCount)件",
            korean: "\(msgCount)개"
        ))
        parts.append(relativeTimestamp(thread.updatedAt, relativeTo: now, language: language))
        return parts.joined(separator: " · ")
    }
}

/// Pure monochrome Edits full-height conversation history list rendered directly inside the
/// native full-screen Savvy AI `.sheet` (zero nested sheet flash).
@MainActor
struct LiveUnifiedChatHistoryView: View {
    let threads: [SavvyAIChatThreadRecord]
    let activeThreadID: UUID?
    let onBack: () -> Void
    let onNewChat: () -> Void
    let onSelectThread: (SavvyAIChatThreadRecord) -> Void
    let onDeleteThread: (SavvyAIChatThreadRecord) -> Void
    let onDismiss: () -> Void
    var referenceDate: Date = Date()

    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Fixed monochrome top header
            HStack(spacing: 10) {
                Button {
                    SaveHaptics.tap()
                    onBack()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.bold))
                        Text(copy("Back", "返回", "返回", "戻る", "뒤로"))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .fixedSize()
                .savvyPressFeedback()
                .accessibilityIdentifier("live.searchAI.history.back")

                VStack(alignment: .leading, spacing: 1) {
                    Text(copy("Chat History", "歷史對話紀錄", "历史对话记录", "チャット履歴", "대화 기록"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    Text(
                        copy(
                            "\(threads.count) saved",
                            "共 \(threads.count) 則對話",
                            "共 \(threads.count) 条对话",
                            "\(threads.count)件のチャット",
                            "대화 \(threads.count)개 저장됨"
                        )
                    )
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Color(hex: "6E6D6A"))
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button {
                        SaveHaptics.tap()
                        onNewChat()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "square.and.pencil")
                                .font(.caption2.weight(.bold))
                            Text(copy("New", "新對話", "新对话", "新規", "새 대화"))
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(EditsPalette.card, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .fixedSize()
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.searchAI.history.newChat")

                    Button {
                        SaveHaptics.tap()
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(EditsPalette.ink)
                            .frame(width: 30, height: 30)
                            .background(EditsPalette.card, in: Circle())
                            .overlay(Circle().stroke(EditsPalette.hairline, lineWidth: 0.75))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(copy("Close history", "關閉歷史紀錄", "关闭历史记录", "履歴を閉じる", "기록 닫기"))
                    .accessibilityIdentifier("live.searchAI.history.close")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Rectangle()
                .fill(Color(hex: "E6E5E2"))
                .frame(height: 1)

            if threads.isEmpty {
                VStack(spacing: 14) {
                    Spacer(minLength: 24)
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 56, height: 56)
                        .background(Color(hex: "F7F7F5"), in: Circle())
                        .overlay(Circle().stroke(Color(hex: "E6E5E2"), lineWidth: 0.75))
                    VStack(spacing: 4) {
                        Text(copy("No saved chats yet", "還沒有歷史對話紀錄", "还没有历史对话记录", "保存されたチャットはまだありません", "저장된 대화가 아직 없어요"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(EditsPalette.ink)
                        Text(copy("Your Savvy AI conversations appear here automatically.", "與 Savvy AI 討論行程後，對話紀錄會自動保存在這裡。", "与 Savvy AI 讨论行程后，对话记录会自动保存在这里。", "Savvy AI との会話は自動的にここへ保存されます。", "Savvy AI와 나눈 대화는 이곳에 자동으로 저장돼요."))
                            .font(.caption)
                            .foregroundStyle(Color(hex: "6E6D6A"))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 28)

                    Button {
                        SaveHaptics.tap()
                        onNewChat()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 12, weight: .bold))
                            Text(copy("Start a new chat", "開始新對話", "开始新对话", "新しいチャットを始める", "새 대화 시작하기"))
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 48)
                        .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("live.searchAI.history.emptyNewChat")
                    Spacer(minLength: 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(threads) { thread in
                        historyThreadCard(thread)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    SaveHaptics.warning()
                                    onDeleteThread(thread)
                                } label: {
                                    Label(copy("Delete", "刪除", "删除", "削除", "삭제"), systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contentMargins(.top, 8, for: .scrollContent)
                .contentMargins(.bottom, 16, for: .scrollContent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(EditsPalette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.searchAI.history.view")
    }

    private func historyThreadCard(_ thread: SavvyAIChatThreadRecord) -> some View {
        let isActive = thread.id == activeThreadID
        let city = LiveCityFilter(rawValue: thread.cityRawValue) ?? .all
        let titleText = LiveUnifiedChatHistoryFormatting.displayTitle(for: thread, language: language.language)
        let preview = LiveUnifiedChatHistoryFormatting.assistantPreview(for: thread)
        let relativeTime = LiveUnifiedChatHistoryFormatting.relativeTimestamp(
            thread.updatedAt,
            relativeTo: referenceDate,
            language: language.language
        )

        return HStack(alignment: .center, spacing: 10) {
            Button {
                SaveHaptics.tap()
                onSelectThread(thread)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(verbatim: titleText)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: "111111"))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if isActive {
                            Text(copy("Active", "目前", "当前", "現在", "현재"))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color(hex: "111111"), in: Capsule())
                                .fixedSize()
                        }
                        Spacer(minLength: 0)
                    }

                    if let preview {
                        Text(verbatim: preview)
                            .font(.caption)
                            .foregroundStyle(Color(hex: "6E6D6A"))
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        if city != .all {
                            Text(verbatim: city.displayName(language: language.language))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(hex: "111111"))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    isActive ? Color(hex: "F7F7F5") : Color.white,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(Color(hex: "E6E5E2"), lineWidth: 0.75)
                                )
                        }

                        Text(
                            copy(
                                "\(thread.turns.count) msgs",
                                "\(thread.turns.count) 則訊息",
                                "\(thread.turns.count) 条消息",
                                "\(thread.turns.count)件のメッセージ",
                                "메시지 \(thread.turns.count)개"
                            )
                        )
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: "6E6D6A"))

                        Text("·")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(hex: "6E6D6A"))

                        Text(verbatim: relativeTime)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color(hex: "6E6D6A"))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .savvyPressFeedback()
            .accessibilityIdentifier("live.searchAI.history.row.\(thread.id.uuidString)")

            Button {
                SaveHaptics.warning()
                onDeleteThread(thread)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "6E6D6A"))
                    .frame(width: 32, height: 32)
                    .background(isActive ? Color(hex: "F7F7F5") : Color.white, in: Circle())
                    .overlay(Circle().stroke(Color(hex: "E6E5E2"), lineWidth: 0.75))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .savvyPressFeedback()
            .accessibilityLabel(copy("Delete chat", "刪除對話", "删除对话", "チャットを削除", "대화 삭제"))
            .accessibilityIdentifier("live.searchAI.history.delete.\(thread.id.uuidString)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            isActive ? Color.white : Color(hex: "F7F7F5"),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isActive ? Color(hex: "111111") : Color(hex: "E6E5E2"),
                    lineWidth: isActive ? 1.5 : 0.75
                )
        )
    }
}

/// Saved calm Liquid Glass tools: Tier 1 view-mode capsule + compact 1-row status strip & filter toggle,
/// Tier 2 progressive-disclosure accordion for City & Category chips.
@MainActor
struct LiveSavedV2ToolsUpwardSheet: View {
    let selectedCity: LiveCityFilter
    let selectedStatus: PlaceStatus?
    let selectedCategory: PlaceCategory?
    let pendingReviewCount: Int
    let onSelectCity: (LiveCityFilter) -> Void
    let onSelectStatus: (PlaceStatus?) -> Void
    let onSelectCategory: (PlaceCategory?) -> Void
    let onResetFilters: () -> Void
    let onOpenReviewInbox: () -> Void
    enum Page { case overview, filters, display }
    @Binding var page: Page
    var onFinishDisplaySelection: (() -> Void)? = nil
    var overrideViewMode: LiveSavedViewMode? = nil

    @AppStorage(LiveSavedViewMode.storageKey) private var savedViewModeRaw: String = LiveSavedViewMode.gallery.rawValue
    @Namespace private var viewModeNS
    @State private var filtersExpanded = false
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var activeViewMode: LiveSavedViewMode {
        overrideViewMode ?? LiveSavedViewMode.resolved(from: savedViewModeRaw)
    }

    private var hasAnyFilter: Bool {
        selectedCity != .all || selectedStatus != nil || selectedCategory != nil
    }

    private var activeAdvancedFilterCount: Int {
        (selectedCity != .all ? 1 : 0) + (selectedCategory != nil ? 1 : 0)
    }

    private var panelSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }

    private var accordionSpring: Animation? {
        reduceMotion ? nil : .interpolatingSpring(mass: 0.72, stiffness: 240, damping: 22)
    }

    private var accordionTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }

    var body: some View {
        LiveToolPanel(identifier: "live.saved.glass.tools") {
            switch page {
            case .overview:
                VStack(alignment: .leading, spacing: 8) {
                    headerRow
                    savedViewModePicker
                    if pendingReviewCount > 0 {
                        reviewRow
                    }
                    statusAndFilterRow
                    if filtersExpanded {
                        VStack(alignment: .leading, spacing: 2) {
                            Divider().padding(.vertical, 2)
                            advancedFilters
                        }
                        .clipped()
                        .transition(accordionTransition)
                    }
                }
            case .filters:
                VStack(alignment: .leading, spacing: 6) {
                    headerRow
                    statusAndFilterRow
                    advancedFilters
                }
            case .display:
                VStack(alignment: .leading, spacing: 8) {
                    headerRow
                    savedViewModePicker
                }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(copy("Organize saves", "整理收藏", "整理收藏", "保存を整理", "저장 정리"))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
                .padding(.leading, 4)

            Spacer(minLength: 4)

            if hasAnyFilter {
                Button {
                    SaveHaptics.tap()
                    withAnimation(panelSpring) { onResetFilters() }
                } label: {
                    Text(copy("Reset", "重設", "重置", "リセット", "초기화"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Color.white.opacity(0.68), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("live.saved.glass.tools.reset")
            }
        }
        .frame(minHeight: 36)
    }

    private var reviewRow: some View {
        Button {
            SaveHaptics.tap()
            onOpenReviewInbox()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "tray.full.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                Text(copy("Review pending", "待確認", "待确认", "確認待ち", "확인 대기"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(pendingReviewCount)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(EditsPalette.ink, in: Capsule())
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(EditsPalette.hairline, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback()
        .accessibilityIdentifier("live.saved.glass.tools.review")
    }

    private var savedViewModePicker: some View {
        HStack(spacing: 4) {
            ForEach(LiveSavedViewMode.allCases) { mode in
                let isSelected = activeViewMode == mode
                Button {
                    SaveHaptics.select()
                    withAnimation(panelSpring) {
                        savedViewModeRaw = mode.rawValue
                    }
                    onFinishDisplaySelection?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isSelected ? mode.selectedIconName : mode.iconName)
                            .font(.subheadline.weight(.semibold))
                        Text(mode.title(language: language.language))
                            .font(.subheadline.weight(isSelected ? .bold : .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                    }
                    .foregroundStyle(isSelected ? Color.white : EditsPalette.ink)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(EditsPalette.ink)
                                .matchedGeometryEffect(id: "savedViewModeCapsule", in: viewModeNS)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                }
                .savvyPressFeedback(prominent: isSelected)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier(mode.accessibilityIdentifier)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.64), in: Capsule())
        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.saved.viewMode.picker")
    }

    private var statusAndFilterRow: some View {
        let allTitle = copy("All", "全部", "全部", "すべて", "전체")
        let hasBadge = activeAdvancedFilterCount > 0
        return HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    LiveToolChip(
                        title: allTitle,
                        selected: selectedStatus == nil,
                        id: "live.saved.glass.status.all"
                    ) { onSelectStatus(nil) }
                    ForEach([PlaceStatus.wantToGo, .visited], id: \.self) { option in
                        LiveToolChip(
                            title: LiveToolPlaceFilters.statusTitle(option, in: language.language),
                            selected: selectedStatus == option,
                            id: "live.saved.glass.status.\(option == .visited ? "visited" : "want")"
                        ) { onSelectStatus(selectedStatus == option ? nil : option) }
                    }
                }
            }
            .scrollIndicators(.hidden)

            Button {
                SaveHaptics.select()
                withAnimation(accordionSpring) {
                    filtersExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption2.weight(.bold))
                    Text(copy("Filter", "篩選", "筛选", "絞り込み", "필터"))
                        .font(.caption.weight(.semibold))
                    if hasBadge {
                        Text("\(activeAdvancedFilterCount)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.24), in: Capsule())
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(filtersExpanded ? 180 : 0))
                }
                .foregroundStyle(hasBadge ? Color.white : EditsPalette.ink)
                .padding(.horizontal, 11)
                .frame(minHeight: 34)
                .background(hasBadge ? EditsPalette.ink : Color.white.opacity(0.68), in: Capsule())
                .overlay(Capsule().stroke(hasBadge ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .savvyPressFeedback(prominent: hasBadge)
            .accessibilityIdentifier("live.saved.glass.tools.filtersToggle")
        }
    }

    private var advancedFilters: some View {
        let allTitle = copy("All", "全部", "全部", "すべて", "전체")
        return VStack(alignment: .leading, spacing: 2) {
            LiveToolFilterGroup(title: copy("City", "城市", "城市", "都市", "도시")) {
                ForEach(LiveCityFilter.allCases) { option in
                    LiveToolChip(
                        title: option == .all ? allTitle : option.displayName(language: language.language),
                        selected: selectedCity == option,
                        id: "live.saved.glass.city.\(option.rawValue)"
                    ) { onSelectCity(option) }
                }
            }
            LiveToolFilterGroup(title: copy("Category", "分類", "分类", "カテゴリ", "카테고리")) {
                LiveToolChip(
                    title: allTitle,
                    selected: selectedCategory == nil,
                    id: "live.saved.glass.cat.all"
                ) { onSelectCategory(nil) }
                ForEach(PlaceCategory.allCases, id: \.self) { option in
                    LiveToolChip(
                        title: option.displayName(language: language.language),
                        selected: selectedCategory == option,
                        id: "live.saved.glass.cat.\(option.rawValue)"
                    ) { onSelectCategory(selectedCategory == option ? nil : option) }
                }
            }
        }
    }
}

/// V2 Tab 3 (`旅程` Unified Journey & Memory Hub) upward tool sheet:
/// Top quick-action strip (`✎ 快速打卡今天` + `🏅 城市護照 (N)` + `＋ 共編 / 新增`),
/// plus compact Gemini AI Quick Planner (and inline 2×2 City Passport grid switcher!).
@MainActor
struct LiveJourneyV2ToolsUpwardSheet: View {
    let places: [Place]
    let badges: [LiveCityBadge]
    let activeBadge: LiveCityBadge?
    let pendingReviewCount: Int
    @Binding var selectedCity: LiveCityFilter?
    @Binding var selectedDays: Int
    @Binding var selectedPacing: LiveTripAIPacing
    let onQuickCheckInToday: () -> Void
    let onSelectCityBadge: (String?) -> Void
    let onViewAllBadges: () -> Void
    let onManageTrips: () -> Void
    let onStartAIPlan: (LiveCityFilter, Int, LiveTripAIPacing) -> Void
    let onCapture: () -> Void

    @State private var showingPassportGrid = false
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    var body: some View {
        let unlockedCount = badges.filter(\.isUnlocked).count
        let summaries = LiveTripCitySummary.build(from: places)
        let resolvedCity = selectedCity.flatMap { chosen in
            summaries.contains(where: { $0.city == chosen }) ? chosen : nil
        } ?? summaries.first?.city

        LiveUpwardGlassSheet(identifier: "live.journey.glass.tools") {
            VStack(alignment: .leading, spacing: 12) {
                // Top quick-action strip
                HStack(spacing: 6) {
                    quickTile(icon: "pencil", title: copy("Today", "今天打卡", "今天打卡", "今日チェックイン", "오늘 체크인"), active: false, id: "live.journey.tools.checkin") {
                        onQuickCheckInToday()
                    }
                    quickTile(
                        icon: "medal.fill",
                        title: copy("Passport (\(unlockedCount))", "護照 (\(unlockedCount))", "护照 (\(unlockedCount))", "パスポート (\(unlockedCount))", "패스포트 (\(unlockedCount))"),
                        active: showingPassportGrid || activeBadge != nil,
                        id: "live.journey.tools.passport"
                    ) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            showingPassportGrid.toggle()
                        }
                    }
                    quickTile(icon: "plus", title: copy("Shared / Add", "共編 / 新增", "共编 / 添加", "共有 / 追加", "공유 / 추가"), active: false, id: "live.journey.tools.add") {
                        onManageTrips()
                    }
                }

                Divider().overlay(EditsPalette.hairline)

                if showingPassportGrid {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(copy("City Passport", "城市護照", "城市护照", "シティパスポート", "도시 패스포트"), systemImage: "medal.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                            Spacer(minLength: 4)
                            if activeBadge != nil {
                                Button {
                                    SaveHaptics.tap()
                                    onSelectCityBadge(nil)
                                } label: {
                                    Text(copy("All", "全部", "全部", "すべて", "전체"))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(EditsPalette.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(EditsPalette.card, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                SaveHaptics.tap()
                                onViewAllBadges()
                            } label: {
                                HStack(spacing: 3) {
                                    Text(copy("All badges", "全部徽章", "全部徽章", "すべてのバッジ", "모든 배지"))
                                        .font(.caption.weight(.semibold))
                                    Image(systemName: "arrow.right")
                                        .font(.caption2.weight(.bold))
                                        .accessibilityHidden(true)
                                }
                                .foregroundStyle(EditsPalette.ink)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .savvyPressFeedback()
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(badges) { badge in
                                let isSelected = activeBadge?.id == badge.id
                                Button {
                                    guard badge.isUnlocked else { return }
                                    SaveHaptics.select()
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                        onSelectCityBadge(isSelected ? nil : badge.id)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(badge.code)
                                            .font(.caption.weight(.black))
                                        Text(badge.displayName(language: language.language))
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        if badge.isUnlocked {
                                            Text("\(badge.visitedCount)")
                                                .font(.caption2.weight(.bold))
                                                .monospacedDigit()
                                        } else {
                                            Image(systemName: "lock.fill")
                                                .font(.caption2.weight(.semibold))
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .foregroundStyle(isSelected ? Color.white : (badge.isUnlocked ? EditsPalette.ink : EditsPalette.muted))
                                    .padding(.horizontal, 10)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(isSelected ? EditsPalette.ink : Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(isSelected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: isSelected ? 1 : 0.75)
                                    )
                                }
                                .savvyPressFeedback(prominent: isSelected)
                                .disabled(!badge.isUnlocked)
                            }
                        }
                    }
                } else {
                    // Compact Gemini AI Quick Plan
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(copy("Gemini AI Quick Plan", "Gemini AI 快排", "Gemini AI 快排", "Gemini AI クイックプラン", "Gemini AI 빠른 일정"), systemImage: "sparkles")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(EditsPalette.ink)
                            Spacer(minLength: 4)
                            Text(copy("From your saves", "依你的收藏排程", "按你的收藏排程", "保存済みから作成", "내 저장 장소로 생성"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                        }

                        if summaries.isEmpty {
                            Button(action: onCapture) {
                                Text(copy("Save a few places to start planning", "先收藏幾個地點，就能用 Gemini 排行程", "先收藏几个地点，就能用 Gemini 排行程", "いくつか場所を保存してプラン作成を始めましょう", "장소를 몇 곳 저장하면 Gemini로 일정을 짤 수 있어요"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(EditsPalette.ink, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(summaries) { summary in
                                        let selected = resolvedCity == summary.city
                                        Button {
                                            SaveHaptics.select()
                                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                                selectedCity = summary.city
                                            }
                                        } label: {
                                            Text("\(summary.city.displayName(language: language.language)) · \(summary.totalCount)")
                                                .font(.caption.weight(selected ? .bold : .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                                                .padding(.horizontal, 12)
                                                .frame(minHeight: 34)
                                                .background(selected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                                .overlay(Capsule().stroke(selected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: 0.75))
                                                .frame(minHeight: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .savvyPressFeedback(prominent: selected)
                                    }
                                }
                            }

                            HStack(spacing: 6) {
                                ForEach([1, 2, 3], id: \.self) { count in
                                    let selected = selectedDays == count
                                    Button {
                                        SaveHaptics.select()
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                            selectedDays = count
                                        }
                                    } label: {
                                        Text(copy("\(count)D", "\(count) 天", "\(count) 天", "\(count)日", "\(count)일"))
                                            .font(.caption.weight(selected ? .bold : .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(selected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                            .overlay(Capsule().stroke(selected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: 0.75))
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .savvyPressFeedback(prominent: selected)
                                }
                            }

                            HStack(spacing: 6) {
                                ForEach(LiveTripAIPacing.allCases) { option in
                                    let selected = selectedPacing == option
                                    Button {
                                        SaveHaptics.select()
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                            selectedPacing = option
                                        }
                                    } label: {
                                        Text(option.title(language: language.language))
                                            .font(.caption.weight(selected ? .bold : .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.84)
                                            .foregroundStyle(selected ? Color.white : EditsPalette.ink)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(selected ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
                                            .overlay(Capsule().stroke(selected ? EditsPalette.ink : EditsPalette.hairline, lineWidth: 0.75))
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .savvyPressFeedback(prominent: selected)
                                }
                            }

                            if let city = resolvedCity {
                                Button {
                                    SaveHaptics.tap()
                                    onStartAIPlan(city, selectedDays, selectedPacing)
                                } label: {
                                    Label(copy("Start planning with Gemini", "開始用 Gemini 排行程", "开始用 Gemini 排行程", "Gemini でプランを作成", "Gemini로 일정 만들기"), systemImage: "sparkles")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Color.white)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(EditsPalette.ink, in: Capsule())
                                }
                                .savvyPressFeedback(prominent: true)
                                .accessibilityIdentifier("live.journey.tools.ai.start")
                            }
                        }
                    }
                }
            }
        }
    }

    private func quickTile(icon: String, title: String, active: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(active ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(active ? EditsPalette.ink : Color.white.opacity(0.92), in: Capsule())
            .overlay(Capsule().stroke(active ? EditsPalette.ink : EditsPalette.hairline, lineWidth: 0.75))
        }
        .savvyPressFeedback(prominent: active)
        .accessibilityIdentifier(id)
    }
}

/// Calm, scannable 2×2 Liquid Glass mode grid + compact horizontal quick-action row for Journey & Memory.
@MainActor
struct LiveJourneyMenuListSheet: View {
    let activeSubmode: LiveJourneySubmode
    let unlockedCityCount: Int
    let pendingReviewCount: Int
    let onSelectMosey: () -> Void
    let onSelectTrips: () -> Void
    let onQuickCheckInToday: () -> Void
    let onOpenCityPassport: () -> Void
    let onAddOrManageTrips: () -> Void
    var onImportStarterPack: (() -> Void)? = nil
    var showsPassport = false
    var hasSavedPlaces = true
    var overrideMemoryViewMode: String? = nil

    @AppStorage("savvy.memory.viewMode") private var memoryViewModeRaw: String = "walk"
    @Environment(\.appLanguageSettings) private var language

    private func copy(
        _ english: String,
        _ traditionalChinese: String,
        _ simplifiedChinese: String,
        _ japanese: String,
        _ korean: String
    ) -> String {
        language.localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private var activeMemoryViewMode: String {
        overrideMemoryViewMode ?? memoryViewModeRaw
    }

    private func modeTile(
        icon: String,
        title: String,
        badge: String? = nil,
        selected: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            SaveHaptics.select()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: selected ? .bold : .semibold))
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(selected ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                Spacer(minLength: 2)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(selected ? EditsPalette.ink : Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(selected ? Color.white : EditsPalette.ink, in: Capsule())
                }
            }
            .foregroundStyle(selected ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(
                selected ? EditsPalette.ink : Color.white.opacity(0.64),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? Color.clear : EditsPalette.hairline, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .savvyPressFeedback(prominent: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func quickActionPill(
        icon: String,
        title: String,
        badge: String? = nil,
        selected: Bool = false,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            SaveHaptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(selected ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : EditsPalette.muted)
                }
            }
            .foregroundStyle(selected ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(selected ? EditsPalette.ink : Color.white.opacity(0.68), in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .savvyPressFeedback(prominent: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    var body: some View {
        let viewingMemory = activeSubmode == .mosey && !showsPassport
        let isWalkSelected = viewingMemory && activeMemoryViewMode != "calendar" && activeMemoryViewMode != "streak"
        LiveToolPanel(identifier: "live.journey.menu.sheet") {
            VStack(alignment: .leading, spacing: 8) {
                // Calm 2×2 journey mode grid
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        modeTile(
                            icon: "figure.walk",
                            title: copy("Walk wall", "散步牆", "散步墙", "散歩ウォール", "산책 월"),
                            selected: isWalkSelected,
                            id: "live.journey.menu.mosey"
                        ) {
                            memoryViewModeRaw = "walk"
                            onSelectMosey()
                        }
                        modeTile(
                            icon: "calendar",
                            title: copy("Calendar", "拱門月曆", "拱门月历", "月カレンダー", "아치 달력"),
                            selected: viewingMemory && activeMemoryViewMode == "calendar",
                            id: "live.journey.menu.calendar"
                        ) {
                            memoryViewModeRaw = "calendar"
                            onSelectMosey()
                        }
                    }
                    HStack(spacing: 8) {
                        modeTile(
                            icon: "flame",
                            title: copy("Streak", "打卡連勝", "打卡连胜", "連続記録", "연속 체크인"),
                            selected: viewingMemory && activeMemoryViewMode == "streak",
                            id: "live.journey.menu.streak"
                        ) {
                            memoryViewModeRaw = "streak"
                            onSelectMosey()
                        }
                        modeTile(
                            icon: "suitcase",
                            title: copy("City trips", "城市行程", "城市行程", "都市プラン", "도시 일정"),
                            badge: pendingReviewCount > 0 ? "\(pendingReviewCount)" : nil,
                            selected: activeSubmode == .trips,
                            id: "live.journey.menu.trips",
                            action: onSelectTrips
                        )
                    }
                }

                Divider().padding(.vertical, 2)

                // Compact horizontal quick-action row
                HStack(spacing: 6) {
                    quickActionPill(
                        icon: "square.and.pencil",
                        title: copy("Check in", "今天打卡", "今天打卡", "チェックイン", "오늘 체크인"),
                        id: "live.journey.menu.checkIn",
                        action: onQuickCheckInToday
                    )
                    quickActionPill(
                        icon: "medal",
                        title: copy("Passport", "城市護照", "城市护照", "パスポート", "패스포트"),
                        badge: unlockedCityCount > 0 ? "\(unlockedCityCount)" : nil,
                        selected: showsPassport,
                        id: "live.journey.menu.passport",
                        action: onOpenCityPassport
                    )
                    quickActionPill(
                        icon: hasSavedPlaces ? "person.2" : "plus",
                        title: hasSavedPlaces
                            ? copy("Shared", "共編", "共编", "共有", "공유")
                            : copy("Add", "新增", "添加", "追加", "추가"),
                        id: "live.journey.menu.add",
                        action: onAddOrManageTrips
                    )
                }

                if let onImportStarterPack {
                    Button {
                        SaveHaptics.tap()
                        onImportStarterPack()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.semibold))
                            Text(copy("Explore city packs", "探索城市精選包", "探索城市精选包", "都市パックを探す", "도시 추천 팩"))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(Color.white.opacity(0.54), in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("live.saved.glass.tools.starterBundle")
                }
            }
        }
    }
}
#endif
