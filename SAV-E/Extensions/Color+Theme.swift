import CoreText
import SwiftUI
import UIKit

/// 8pt spacing scale for the doodle journal. Allowed values: 4 / 8 / 12 / 16 / 24 / 32 / 48.
enum SaveSpace {
    static let tight: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

enum SaveLayout {
    static let screenMargin: CGFloat = 24
    static let rowMinHeight: CGFloat = 68
    static let rowVerticalPadding: CGFloat = 12
    static let stickerBox: CGFloat = 48
    static let stickerArt: CGFloat = 40
    static let passportSlot: CGFloat = 64
    static let stickerToText: CGFloat = 12
    static let numberBadge: CGFloat = 24
    static let titleToMeta: CGFloat = 4
    static let sectionGap: CGFloat = 24
    static let cardPadding: CGFloat = 16
    static let cardGap: CGFloat = 16
    static let minTap: CGFloat = 44
    static let buttonHeight: CGFloat = 48
    static let chipHeight: CGFloat = 32
}

enum SaveTheme {
    enum Colors {
        static let nearBlack = Color(hex: "050403")
        static let cream = Color(hex: "FFF5E7")
        static let mint = Color(hex: "C8EBCF")
        static let amber = Color(hex: "FFD66B")
    }

    /// Compatibility aliases for the 8pt `SaveSpace` scale.
    /// `xl` was the off-grid 22; it now maps to `SaveSpace.lg` (24).
    enum Spacing {
        static let xs = SaveSpace.tight
        static let sm = SaveSpace.xs
        static let md = SaveSpace.sm
        static let lg = SaveSpace.md
        static let xl = SaveSpace.lg
    }

    enum Elevation {
        static let cardOpacity = 0.09
        static let cardRadius: CGFloat = 12
        static let cardY: CGFloat = 5
    }

    enum Motion {
        static let breathingDuration: TimeInterval = 2.8
        static let standardResponse: Double = 0.52
        static let standardDamping: Double = 0.86

        static var breathing: Animation {
            .easeInOut(duration: breathingDuration).repeatForever(autoreverses: true)
        }

        static var standardSpring: Animation {
            .spring(response: standardResponse, dampingFraction: standardDamping)
        }

        /// Punchy rubber-stamp spring for the clue -> Map Stamp brand moment.
        static var stampSpring: Animation {
            .spring(response: 0.38, dampingFraction: 0.6)
        }
    }

    // Weight ladder — exactly one loud level per screen:
    //   black    → brand hero only (wordmark moments)
    //   bold     → titles, CTAs, stamps
    //   semibold → rows, section labels, eyebrows
    //   medium   → supporting / muted copy
    // When everything is black nothing is emphasized.
    enum Typography {
        static let brandTitle = Font.system(size: 64, weight: .black, design: .rounded)
        static let entryTitle = Font.title3.weight(.bold)
        static let cta = Font.caption.weight(.bold)
        static let eyebrow = Font.caption2.weight(.semibold)
        /// Card titles: the one bold element inside a card.
        static let cardTitle = Font.headline.weight(.bold)
        /// Compact list-row titles.
        static let rowTitle = Font.subheadline.weight(.semibold)
        /// Section labels inside cards and panels.
        static let sectionLabel = Font.caption.weight(.semibold)
        /// Status stamps — brand moment, keeps punch at tiny size.
        static let stamp = Font.caption2.weight(.bold)
        /// Supporting / muted copy.
        static let supporting = Font.caption.weight(.medium)
    }
}

/// Centralized haptics with cached, prepared generators so key Savvy actions
/// feel immediate and consistent without Taptic Engine wake latency.
/// `stamp()` is reserved for the save moment (clue -> Map Stamp).
@MainActor
enum SaveHaptics {
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let selectionGenerator = UISelectionFeedbackGenerator()

    static func prepare() {
        lightImpactGenerator.prepare()
        mediumImpactGenerator.prepare()
        selectionGenerator.prepare()
        notificationGenerator.prepare()
    }

    /// Pre-warms the Taptic Engine ahead of a tactile threshold crossing (0ms detent latency).
    static func prepareDetent() {
        mediumImpactGenerator.prepare()
    }

    /// Crisp tactile detent ("頓點") for pull-to-refresh release thresholds.
    static func detent() {
        mediumImpactGenerator.prepare()
        mediumImpactGenerator.impactOccurred()
        mediumImpactGenerator.prepare()
    }

    static func stamp() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.success)
        notificationGenerator.prepare()
    }

    static func tap() {
        lightImpactGenerator.prepare()
        lightImpactGenerator.impactOccurred()
        lightImpactGenerator.prepare()
    }

    static func medium() {
        mediumImpactGenerator.prepare()
        mediumImpactGenerator.impactOccurred()
        mediumImpactGenerator.prepare()
    }

    static func select() {
        selectionGenerator.prepare()
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    static func warning() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.warning)
        notificationGenerator.prepare()
    }

    static func error() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.error)
        notificationGenerator.prepare()
    }
}

struct SaveBrandPrimaryButtonStyle: ButtonStyle {
    var fill: Color = SaveTheme.Colors.cream
    var foreground: Color = SaveTheme.Colors.nearBlack
    var cornerRadius: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SaveTheme.Typography.cta)
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(fill.opacity(configuration.isPressed ? 0.82 : 1))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .animation(reduceMotion ? nil : SaveTheme.Motion.standardSpring, value: configuration.isPressed)
    }
}

extension Color {
    // MARK: - Savvy Scrapbook Theme
    static let saveCream = Color(light: "FFF5E7", dark: "15191F")
    static let saveMint = Color(light: "C8EBCF", dark: "4F7D5D")
    static let saveCocoa = Color(light: "3A2415", dark: "F7EFE5")
    static let saveHoney = Color(light: "FFD66B", dark: "986724")
    static let saveSky = Color(light: "8FCAEA", dark: "3F7F97")
    static let saveInk = Color(light: "3A2415", dark: "FFF8ED")
    static let saveMutedText = Color(light: "7A5D45", dark: "CFC4B8")
    static let saveDisabled = Color(light: "D7C0A6", dark: "4E4842")
    static let savePaper = Color(light: "FFF0DC", dark: "1B2027")
    static let saveLedger = Color(light: "FFF5E7", dark: "15191F")
    static let saveSignal = Color(light: "EE9C78", dark: "9F523F")
    static let saveSuccess = Color(light: "C8EBCF", dark: "4F7D5D")
    static let saveCoral = Color(light: "EE9C78", dark: "9F523F")
    static let saveCoralInk = Color(light: "9F523F", dark: "EE9C78")
    static let savePink = Color(light: "F6C1CB", dark: "96586B")
    static let saveBlush = Color(light: "FFF6F8", dark: "281A20")
    static let saveLavender = Color(light: "DCC8FF", dark: "44345F")
    static let saveLeaf = Color(light: "D9F2C7", dark: "435F3D")
    static let saveBlueInk = Color(light: "315D76", dark: "BEE7F8")
    static let saveNotebookBackground = Color(light: "FFF5E7", dark: "101419")
    static let saveNotebookPage = Color(light: "FFF0DC", dark: "1B2027")
    static let saveNotebookSpine = Color(light: "F6C181", dark: "7A5533")
    static let saveNotebookLine = Color(light: "3A2415", dark: "6E6257")

    // MARK: - Drawer surface (cream-notebook tint over the system blur)
    /// Adaptive tint laid over the drawer's material blur so the AI drawer
    /// reads as the cream notebook canvas instead of generic glass.
    static let saveDrawerSurface = Color(light: "FFF0DC", dark: "1B2027")
    /// Hairline stroke for drawer surfaces (search bar, nav header, glass edge).
    static let saveDrawerStroke = Color(light: "3A2415", dark: "F7EFE5")

    /// Notebook-friendly red/coral for error banners and destructive actions.
    /// Muted enough to sit on cream in light mode and stay readable in dark.
    static let saveError = Color(light: "C0392B", dark: "E88A7D")

    // MARK: - Category Colors
    static func categoryColor(for category: PlaceCategory) -> Color {
        saveStampColor(for: category)
    }

    static func saveStampColor(for category: PlaceCategory) -> Color {
        .saveHoney
    }

    static func saveStampForeground(for category: PlaceCategory) -> Color {
        .saveInk
    }

    // MARK: - Hex Initializer
    init(hex: String) {
        self.init(UIColor(hex: hex))
    }

    init(light lightHex: String, dark darkHex: String) {
        self.init(UIColor.adaptive(lightHex: lightHex, darkHex: darkHex))
    }
}

/// Opt-in detail styling for the main planning preview.
private struct SaveBrandDetailStyleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var useSaveBrandDetailStyle: Bool {
        get { self[SaveBrandDetailStyleKey.self] }
        set { self[SaveBrandDetailStyleKey.self] = newValue }
    }
}

enum SaveBrandUI {
    private static let pink = "FCDDEA"
    private static let indigo = "4F43B9"
    private static let plum = "231835"
    private static let lavender = "8481F5"

    static let brand = Color(light: indigo, dark: lavender)
    static let ink = Color(light: plum, dark: "F1EAFD")
    static let muted = Color(light: "61516E", dark: "C8BCDB")
    static let canvas = Color(light: "FDEBF2", dark: plum)
    static let surface = Color(light: "FFFAFD", dark: "302343")
    static let soft = Color(light: pink, dark: "3D2C55")
    static let accent = Color(light: indigo, dark: "B6ACFF")
    static let action = brand
    static let actionInk = Color(light: pink, dark: plum)
    static let darkTabFill = Color(hex: "59489D")
}

enum SaveAtlasPalette {
    /// Doodle journal lock 2026-10-19. Warm paper, warm charcoal dark.
    /// Landing / Atlas cream. Canvas and paper light columns use this hex.
    nonisolated static let creamHex = "FFF9EB"
    static let cream = Color(hex: creamHex)
    /// Non-adaptive #F26B4A. Icon, wordmark, and the tile-town pin. Do not recolor assets.
    nonisolated static let brandCoralHex = "F26B4A"
    static let brandCoral = Color(hex: brandCoralHex)
    /// Postage accent: primary CTA and source-clue fill. Matches landing `--coral`.
    nonisolated static let coralLightHex = brandCoralHex
    nonisolated static let coralDarkHex = "D97861"
    /// Home hint `Review ›` only. Founder 2026-10-24: light #C8442A, dark #F26B4A.
    /// Do not reuse this pair for other coral.
    nonisolated static let homeReviewActionLightHex = "C8442A"
    nonisolated static let homeReviewActionDarkHex = brandCoralHex
    static let homeReviewAction = Color(light: homeReviewActionLightHex, dark: homeReviewActionDarkHex)

    static let canvas = Color(light: creamHex, dark: "1E1C19")
    static let paper = Color(light: creamHex, dark: "1E1C19")
    static let forest = Color(light: "0E4A33", dark: "B9E0C9")
    static let ink = Color(light: "2F2E23", dark: "F4F1E4")
    static let muted = Color(light: "62594F", dark: "CFC4B8")
    static let coral = Color(light: coralLightHex, dark: coralDarkHex)
    static let mint = Color(light: "D6E8C4", dark: "4F7258")
    static let sky = Color(light: "B5E3F5", dark: "3F758B")
    static let lavender = Color(light: "E3D6F7", dark: "57466F")
    static let kraft = Color(light: "EADDC6", dark: "4A3F32")
    static let kraftLight = Color(light: "F0E3CA", dark: "3A332A")
    static let honey = Color(light: "FFCC4F", dark: "A87328")
    /// 1pt hairline. Alias of `line`.
    static let stroke = Color(light: "DCCFB9", dark: "4A443B")
    static let line = stroke
    static let cardRadius: CGFloat = 12
    static let strokeWidth: CGFloat = 1
}

/// Hand-drawn extras. Coral stays the only CTA / pin / + color.
/// Do not add muted-map or overlay tokens; Map stays native Apple Maps.
enum SaveDoodle {
    static let pencil = Color(light: "A39C8E", dark: "8A8478")
    static let washGreen = Color(light: "D3E4C1", dark: "3E5236")
    static let washBlue = Color(light: "D2E6EC", dark: "33505A")
    static let stampRed = Color(light: "C8372D", dark: "E0675C")
    static let stampGold = Color(light: "B8902F", dark: "D9B45A")
}

enum SaveAtlasType {
    static func display(
        _ size: CGFloat,
        relativeTo style: Font.TextStyle = .body
    ) -> Font {
        rounded(size, weight: .semibold, relativeTo: style)
    }

    static func strong(
        _ size: CGFloat,
        relativeTo style: Font.TextStyle = .body
    ) -> Font {
        rounded(size, weight: .bold, relativeTo: style)
    }

    static func body(
        _ size: CGFloat,
        relativeTo style: Font.TextStyle = .body
    ) -> Font {
        rounded(size, weight: .medium, relativeTo: style)
    }

    static func regular(
        _ size: CGFloat,
        relativeTo style: Font.TextStyle = .body
    ) -> Font {
        rounded(size, weight: .regular, relativeTo: style)
    }

    static func editorial(_ size: CGFloat) -> Font {
        rounded(size, weight: .regular, relativeTo: .headline).italic()
    }

    private static func rounded(
        _ size: CGFloat,
        weight: UIFont.Weight,
        relativeTo style: Font.TextStyle
    ) -> Font {
        let systemFont = UIFont.systemFont(ofSize: size, weight: weight)
        let descriptor = systemFont.fontDescriptor.withDesign(.rounded)
            ?? systemFont.fontDescriptor
        let roundedFont = UIFont(descriptor: descriptor, size: size)
        let scaledFont = UIFontMetrics(forTextStyle: style.uiTextStyle)
            .scaledFont(for: roundedFont)
        return Font(scaledFont)
    }
}

/// Caveat (Latin) + Iansui (CJK subset) for the logo and page titles.
/// Stamp names stay `SaveAtlasType` until the shared stamp PR. Body copy
/// stays San Francisco via `SaveAtlasType`.
enum SaveDisplayType {
    static let latinName = "Caveat-SemiBold"
    static let cjkName = "Iansui-Regular"

    private static let register: Void = {
        let files: [(String, String)] = [
            ("Caveat-SemiBold", "ttf"),
            ("Iansui-SavvySubset", "ttf"),
        ]
        for (name, ext) in files {
            let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "DisplayFont")
                ?? Bundle.main.url(forResource: name, withExtension: ext)
            if let url {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    static func display(
        _ size: CGFloat,
        relativeTo style: Font.TextStyle = .title
    ) -> Font {
        Font(scaledFont(size: size, name: latinName, relativeTo: style))
    }

    /// Spec-locked wordmark and city sizes. Dynamic Type must not shrink
    /// Caveat 34 / 20 down to the visual 22 / 12 the Home mock measured.
    static func fixed(_ size: CGFloat) -> Font {
        Font(cascadeFont(size: size, name: latinName))
    }

    private static func scaledFont(
        size: CGFloat,
        name: String,
        relativeTo style: Font.TextStyle
    ) -> UIFont {
        UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(
            for: cascadeFont(size: size, name: name)
        )
    }

    private static func cascadeFont(size: CGFloat, name: String) -> UIFont {
        _ = register
        let latin = UIFont(name: name, size: size)
            ?? UIFont.systemFont(ofSize: size, weight: .semibold)
        var cascade: [UIFontDescriptor] = []
        if let cjk = UIFont(name: cjkName, size: size) {
            cascade.append(cjk.fontDescriptor)
        }
        if let pingFang = UIFont(name: "PingFangTC-Regular", size: size) {
            cascade.append(pingFang.fontDescriptor)
        }
        guard !cascade.isEmpty else { return latin }
        let descriptor = latin.fontDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontCascadeListAttribute as String): cascade,
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}

private extension Font.TextStyle {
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

private extension UIColor {
    nonisolated static func adaptive(lightHex: String, darkHex: String) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: darkHex)
                : UIColor(hex: lightHex)
        }
    }

    nonisolated
    convenience init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 6:
            (a, r, g, b) = (255, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            red: CGFloat(r) / 255,
            green: CGFloat(g) / 255,
            blue: CGFloat(b) / 255,
            alpha: CGFloat(a) / 255
        )
    }
}

extension View {
    func saveAtlasPaper(radius: CGFloat = SaveAtlasPalette.cardRadius, shadow: Bool = false) -> some View {
        background(
            SaveAtlasPalette.paper,
            in: RoundedRectangle(cornerRadius: radius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(SaveAtlasPalette.stroke, lineWidth: SaveAtlasPalette.strokeWidth)
        }
        .shadow(
            color: shadow ? SaveAtlasPalette.ink.opacity(SaveTheme.Elevation.cardOpacity) : .clear,
            radius: shadow ? SaveTheme.Elevation.cardRadius : 0,
            y: shadow ? SaveTheme.Elevation.cardY : 0
        )
    }

    /// Keeps list and form content on the Savvy notebook canvas while leaving
    /// navigation and tab chrome to the system material.
    func saveNotebookListCanvas() -> some View {
        scrollContentBackground(.hidden)
            .background(SaveDottedBackground().ignoresSafeArea())
    }

    /// A readable notebook page for rows; content stays opaque enough to avoid
    /// competing with the canvas pattern beneath it.
    func saveNotebookListRow(opacity: Double = 0.94) -> some View {
        listRowBackground(Color.saveNotebookPage.opacity(opacity))
            .listRowSeparatorTint(Color.saveNotebookLine.opacity(0.18))
    }

    func saveNotebookPage(cornerRadius: CGFloat = 18) -> some View {
        background(Color.saveNotebookPage)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.saveNotebookLine.opacity(0.35), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    func saveNotebookSurface(
        cornerRadius: CGFloat = 16,
        fill: Color = .saveNotebookPage,
        opacity: Double = 0.76,
        strokeOpacity: Double = 0.35,
        lineWidth: CGFloat = 1
    ) -> some View {
        background(fill.opacity(opacity))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.saveNotebookLine.opacity(strokeOpacity), lineWidth: lineWidth)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    func saveOutlinedButton(
        fill: Color = .saveHoney,
        foreground: Color = .saveInk,
        cornerRadius: CGFloat = 14
    ) -> some View {
        font(.subheadline.weight(.black))
            .foregroundColor(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(fill)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.saveNotebookLine, lineWidth: 1.4)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct SaveIconTile: View {
    let systemName: String
    var size: CGFloat = 32
    var iconSize: CGFloat? = nil
    var fill: Color = .saveNotebookPage
    var foreground: Color = .saveCocoa
    var strokeOpacity: Double = 0.56
    var cornerRadius: CGFloat? = nil

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize ?? size * 0.42, weight: .bold))
            .foregroundColor(foreground)
            .frame(width: size, height: size)
            .background(fill)
            .overlay(
                RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous)
                    .stroke(Color.saveNotebookLine.opacity(strokeOpacity), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous))
    }

    private var resolvedCornerRadius: CGFloat {
        cornerRadius ?? max(size * 0.28, 7)
    }
}

/// Canvas plus a tiled `PaperGrain` / `PaperGrainDark` asset.
/// The checked-in tiles are placeholders from `scripts/generate-paper-grain.py`
/// until DESIGN ships the official 256pt grain.
struct SaveDottedBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SaveAtlasPalette.canvas
            .overlay {
                Image(colorScheme == .dark ? "PaperGrainDark" : "PaperGrain")
                    .resizable(resizingMode: .tile)
                    .allowsHitTesting(false)
            }
    }
}

/// Shared loading treatment for Atlas surfaces. Callers own retry, cancel, and
/// timeout behavior; this view only keeps progress hierarchy consistent.
struct SaveAtlasLoadingCard: View {
    let eyebrow: String
    let title: String
    let detail: String
    var systemImage: String = "sparkles"

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                SavePostcardPerforatedMedallion(
                    systemName: systemImage,
                    tint: SaveAtlasPalette.sky,
                    edge: SaveAtlasPalette.forest
                )
                ProgressView()
                    .controlSize(.small)
                    .tint(SaveAtlasPalette.forest)
                    .padding(5)
                    .background(SaveAtlasPalette.paper, in: Circle())
                    .offset(x: 5, y: 5)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(eyebrow.uppercased())
                    .font(SaveAtlasType.strong(10))
                    .tracking(0.7)
                    .foregroundStyle(SaveAtlasPalette.coral)
                Text(title)
                    .font(SaveAtlasType.strong(19, relativeTo: .headline))
                    .foregroundStyle(SaveAtlasPalette.forest)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(SaveAtlasType.body(12))
                    .foregroundStyle(SaveAtlasPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(SaveAtlasPalette.paper.opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(SaveAtlasPalette.line.opacity(0.36), lineWidth: 1)
        }
        .shadow(color: SaveAtlasPalette.ink.opacity(0.06), radius: 5, y: 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(detail)")
    }
}

struct SavePostcardPerforatedMedallion: View {
    let systemName: String
    let tint: Color
    let edge: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(SaveAtlasPalette.forest)
            .frame(width: 49, height: 49)
            .background(tint, in: SavePostcardSealShape())
            .overlay {
                SavePostcardSealShape()
                    .stroke(
                        edge.opacity(0.74),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                    )
            }
    }
}

struct SavePostcardPostmark: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(SaveAtlasPalette.line.opacity(0.70), lineWidth: 1)
                .frame(width: 46, height: 46)
            Image(systemName: "airplane")
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(SaveAtlasPalette.line)
        }
        .overlay(alignment: .trailing) {
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle()
                        .fill(SaveAtlasPalette.line.opacity(0.58))
                        .frame(width: 24, height: 1)
                }
            }
            .offset(x: 20)
        }
        .frame(width: 64)
        .accessibilityHidden(true)
    }
}

nonisolated struct SavePostcardScallopedRectangle: Shape {
    var depth: CGFloat = 4
    var pitch: CGFloat = 11

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = pitch / 2
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY + depth))

        var x = rect.minX + radius
        while x < rect.maxX - radius {
            path.addQuadCurve(
                to: CGPoint(x: x + pitch, y: rect.minY + depth),
                control: CGPoint(x: x + radius, y: rect.minY - depth)
            )
            x += pitch
        }

        path.addLine(to: CGPoint(x: rect.maxX - depth, y: rect.minY + radius))
        var y = rect.minY + radius
        while y < rect.maxY - radius {
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - depth, y: y + pitch),
                control: CGPoint(x: rect.maxX + depth, y: y + radius)
            )
            y += pitch
        }

        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.maxY - depth))
        x = rect.maxX - radius
        while x > rect.minX + radius {
            path.addQuadCurve(
                to: CGPoint(x: x - pitch, y: rect.maxY - depth),
                control: CGPoint(x: x - radius, y: rect.maxY + depth)
            )
            x -= pitch
        }

        path.addLine(to: CGPoint(x: rect.minX + depth, y: rect.maxY - radius))
        y = rect.maxY - radius
        while y > rect.minY + radius {
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + depth, y: y - pitch),
                control: CGPoint(x: rect.minX - depth, y: y - radius)
            )
            y -= pitch
        }

        path.closeSubpath()
        return path
    }
}

nonisolated struct SavePostcardSealShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = min(rect.width, rect.height) / 2 - 2
        let steps = 96
        var path = Path()

        for step in 0...steps {
            let angle = CGFloat(step) / CGFloat(steps) * .pi * 2 - .pi / 2
            let radius = baseRadius + cos(angle * 16) * 2
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}
