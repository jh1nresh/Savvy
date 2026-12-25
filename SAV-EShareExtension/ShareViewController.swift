import UIKit
import SwiftUI
import SafariServices
import UniformTypeIdentifiers
import ImageIO

class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        let hostingController = UIHostingController(rootView: ShareExtensionView(
            extensionContext: extensionContext,
            hostViewController: self
        ))
        view.backgroundColor = .clear
        hostingController.view.backgroundColor = .clear
        addChild(hostingController)
        view.addSubview(hostingController.view)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hostingController.didMove(toParent: self)
    }
}

// MARK: - Parsed Place Model

struct ParsedPlace {
    var name: String
    var address: String
    var category: String
    var iconName: String
    var latitude: Double?
    var longitude: Double?
    var dishes: [String]
    var priceRange: String?
    var googlePlaceId: String? = nil
    var coordinateSystem: String? = nil
    var locationProvider: String? = nil
    var providerPlaceId: String? = nil
    var providerMapUrl: String? = nil
    var visitStatus: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [ShareOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil
}

// MARK: - Build 237 Share-as-Prompt & Screenshot Capture Models

nonisolated struct ShareScreenshotPromptPlace: Codable, Equatable, Sendable {
    var name: String
    var address: String?
    var city: String?
    var category: String
    var mustOrderDishes: [String]?
    var scheduledTimeText: String?
    var partySize: Int?
    var note: String?
    var confidence: String
}

nonisolated struct ShareScreenshotPromptPlan: Codable, Equatable, Sendable {
    var intent: String
    var headline: String
    var suggestedSteps: [String]
    var places: [ShareScreenshotPromptPlace]
    var mode: String
    var model: String?
}

private struct SharePlanPlaceExtras: Equatable {
    var mustOrderDishes: [String] = []
    var scheduledTimeText: String? = nil
    var partySize: Int? = nil
    var note: String? = nil
    var city: String? = nil
    var confidenceLabel: String? = nil
}

private enum SharePlanVisitIntent: String, CaseIterable {
    case wantToGo = "want_to_go"
    case visited = "visited"

    func label(language: ShareExtensionLanguage = .current()) -> String {
        switch self {
        case .wantToGo:
            return language.localized(
                english: "Want to go",
                traditionalChinese: "想去",
                simplifiedChinese: "想去",
                japanese: "行きたい",
                korean: "가고 싶어요"
            )
        case .visited:
            return language.localized(
                english: "Been here",
                traditionalChinese: "去過",
                simplifiedChinese: "去过",
                japanese: "行った",
                korean: "가봤어요"
            )
        }
    }

    var systemImage: String {
        switch self {
        case .wantToGo: return "bookmark"
        case .visited: return "checkmark.circle"
        }
    }
}

private nonisolated final class ShareScreenshotNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

nonisolated enum ShareScreenshotCaptureHelper {
    static let maxPixelDimension: CGFloat = 1_200
    static let maxJPEGBytes: Int = 2_500_000
    static let maxResponseBytes: Int = 1_000_000

    static func compressedJPEGData(
        from imageData: Data,
        maxPixelSize: CGFloat = maxPixelDimension,
        maxByteCount: Int = maxJPEGBytes
    ) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, sourceOptions) else {
            return nil
        }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else {
            return nil
        }
        let uiImage = UIImage(cgImage: cgImage)
        for quality in [CGFloat(0.80), CGFloat(0.65), CGFloat(0.50), CGFloat(0.38)] {
            if let jpeg = uiImage.jpegData(compressionQuality: quality), jpeg.count <= maxByteCount {
                return jpeg
            }
        }
        return nil
    }

    static func thumbnailImage(from imageData: Data, maxPixelSize: CGFloat = 240) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, sourceOptions) else {
            return nil
        }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    static func normalizedSavvyCategory(from raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "food", "restaurant", "dining":
            return "food"
        case "cafe", "coffee", "bakery", "dessert":
            return "cafe"
        case "bar", "pub", "nightlife":
            return "bar"
        case "spot", "culture", "attraction", "sight", "museum", "park":
            return "attraction"
        case "shop", "shopping", "store":
            return "shopping"
        case "hotel", "stay", "lodging":
            return "stay"
        default:
            return "food"
        }
    }

    static func confidenceScore(from raw: String) -> Double {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high": return 0.86
        case "medium": return 0.68
        case "low": return 0.48
        default: return 0.62
        }
    }

    static func capturePlan(
        imageData: Data,
        caption: String?,
        credential: ShareAnalysisCredential,
        locale: String,
        session: URLSession = .shared
    ) async -> ShareScreenshotPromptPlan? {
        guard SaveSharedAIConsent.isGranted() else {
            return nil
        }
        guard !credential.token.isEmpty,
              !credential.ownerSubject.isEmpty,
              credential.expiresAt > Date(),
              let origin = URL(string: credential.apiBaseURL),
              origin.scheme == "https",
              origin.host != nil,
              origin.user == nil,
              origin.password == nil,
              origin.query == nil,
              origin.fragment == nil,
              let endpoint = URL(
                  string: credential.apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                      + "/v0/capture/screenshot"
              ),
              let jpegData = compressedJPEGData(from: imageData) else {
            return nil
        }

        var payload: [String: Any] = [
            "imageBase64": jpegData.base64EncodedString(),
            "mimeType": "image/jpeg",
            "locale": locale,
            "sourceHint": "share_extension"
        ]
        if let trimmedCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedCaption.isEmpty {
            payload["caption"] = String(trimmedCaption.prefix(1_000))
        }

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return nil
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 22
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(credential.token, forHTTPHeaderField: "x-save-share-token")
        request.httpBody = body

        do {
            let (data, response) = try await session.data(for: request, delegate: ShareScreenshotNoRedirect())
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= maxResponseBytes else {
                return nil
            }
            let plan = try JSONDecoder().decode(ShareScreenshotPromptPlan.self, from: data)
            guard plan.mode.lowercased() == "gemini", !plan.places.isEmpty else {
                return nil
            }
            return plan
        } catch {
            return nil
        }
    }
}

struct ShareSavvyCompanionEyes: View {
    var size: CGFloat = 28

    var body: some View {
        let eyeWidth = max(2.8, size * 0.145)
        let eyeHeight = max(6.0, size * 0.34)
        let spacing = max(3.2, size * 0.17)

        ZStack {
            Circle()
                .fill(SaveTheme.ink)
            HStack(spacing: spacing) {
                Capsule()
                    .fill(SaveTheme.canvas)
                    .frame(width: eyeWidth, height: eyeHeight)
                Capsule()
                    .fill(SaveTheme.canvas)
                    .frame(width: eyeWidth, height: eyeHeight)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

private enum SaveTheme {
    // Target-local twins of the unified Edits monochrome light tokens.
    static let canvas = Color(hex: "FFFFFF")
    static let surface = Color(hex: "F2F2F5")
    static let hairline = Color(hex: "E5E5EA")
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let accentDot = Color(hex: "FF4D6D")
    static let brandFill = Color(hex: "FADCE8")
    static let brandInk = Color(hex: "4946C7")
}

private enum ShareDisplayHost {
    /// Extracts a compact display host (e.g. `instagram.com`, `threads.net`, `maps.google.com`)
    /// so raw multi-hundred-character URLs with tracking query strings are never shown in UI.
    static func compactHost(from rawURL: String?) -> String? {
        guard let rawURL else { return nil }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              var host = url.host?.lowercased(),
              !host.isEmpty else { return nil }
        if host.hasPrefix("www.") {
            host = String(host.dropFirst(4))
        } else if host.hasPrefix("m.") {
            host = String(host.dropFirst(2))
        }
        return host
    }

    static func sanitizeDisplayLine(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://"),
           let host = compactHost(from: trimmed) {
            return host
        }
        return trimmed
    }
}

private enum ShareAtlasType {
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: size, weight: .bold)
    }

    static func strong(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func body(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: size, weight: .regular)
    }
}

private struct ShareBrandWordmarkPill: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(SaveTheme.accentDot)
                .frame(width: 6, height: 6)
            Text("Savvy")
                .font(.system(size: 13, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(SaveTheme.ink)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(SaveTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
        .accessibilityLabel("Savvy")
    }
}

private struct ShareHostBadge: View {
    var host: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SaveTheme.muted)
            Text(host)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SaveTheme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(SaveTheme.canvas, in: Capsule())
        .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
    }
}

private struct ShareStatusPill: View {
    var text: String
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(prominent ? SaveTheme.canvas : SaveTheme.ink)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? SaveTheme.canvas : SaveTheme.ink)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(prominent ? SaveTheme.ink : SaveTheme.surface, in: Capsule())
        .overlay(Capsule().stroke(prominent ? Color.clear : SaveTheme.hairline, lineWidth: 0.5))
    }
}

private struct ShareBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(SaveTheme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(SaveTheme.canvas, in: Capsule())
            .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
    }
}

private struct ShareIdentifiableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ShareSafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredBarTintColor = .white
        controller.preferredControlTintColor = UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

private enum ShareExtensionURLOpener {
    /// Attempts to open a strictly sanitized `tel://` URL through the UIResponder chain.
    /// Calls `completion(false)` if the Share Extension host blocks opening so callers can
    /// gracefully copy the phone number to the clipboard instead.
    static func openTelURL(
        _ url: URL,
        from viewController: UIViewController?,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        guard url.scheme?.lowercased() == "tel" else {
            completion(false)
            return
        }
        let selector = sel_registerName("openURL:options:completionHandler:")
        var responder: UIResponder? = viewController
        while let current = responder {
            if current.responds(to: selector),
               let implementation = current.method(for: selector) {
                typealias OpenFunction = @convention(c) (
                    AnyObject,
                    Selector,
                    NSURL,
                    NSDictionary,
                    (@convention(block) (Bool) -> Void)?
                ) -> Void
                let open = unsafeBitCast(implementation, to: OpenFunction.self)
                let callback: @convention(block) (Bool) -> Void = { accepted in
                    Task { @MainActor in
                        completion(accepted)
                    }
                }
                open(current, selector, url as NSURL, [:], callback)
                return
            }
            responder = current.next
        }
        completion(false)
    }
}

private struct ShareQuickFactsStrip: View {
    var facts: ShareQuickFacts?
    var compact: Bool = false

    var body: some View {
        let chips = ShareQuickFactsPresenter.chips(for: facts)
        let hoursSubtitle = compact ? nil : ShareQuickFactsPresenter.hoursSubtitle(for: facts)
        if !chips.isEmpty || hoursSubtitle != nil {
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                if !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(chips) { chip in
                                HStack(spacing: 4) {
                                    Image(systemName: chip.systemImage)
                                        .font(.system(size: compact ? 10 : 11, weight: .semibold))
                                    Text(chip.displayText)
                                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                                .foregroundStyle(chip.isProminent ? SaveTheme.canvas : SaveTheme.ink)
                                .padding(.horizontal, compact ? 8 : 10)
                                .padding(.vertical, compact ? 4 : 6)
                                .background(chip.isProminent ? SaveTheme.ink : SaveTheme.canvas, in: Capsule())
                                .overlay(
                                    Capsule().stroke(chip.isProminent ? Color.clear : SaveTheme.hairline, lineWidth: 0.5)
                                )
                                .accessibilityIdentifier("share.quickFacts.chip.\(chip.id)")
                            }
                        }
                    }
                }
                if let hoursSubtitle {
                    Text(hoursSubtitle)
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(SaveTheme.muted)
                        .lineLimit(1)
                        .accessibilityIdentifier("share.quickFacts.hours")
                }
            }
            .accessibilityIdentifier("share.quickFacts.strip")
        }
    }
}

private struct ShareSmartHandoffRow: View {
    var actions: [ShareHandoffAction]
    var onSelect: (ShareHandoffAction) -> Void

    var body: some View {
        if !actions.isEmpty {
            HStack(spacing: 8) {
                ForEach(actions) { handoff in
                    Button {
                        onSelect(handoff)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: handoff.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                            Text(handoff.title)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(SaveTheme.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                        .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(SaveTheme.hairline, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("share.handoff.\(handoff.action.rawValue)")
                }
            }
        }
    }
}

private struct ShareScrapbookButton: View {
    var title: String
    var systemImage: String
    var isPrimary: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(isPrimary ? SaveTheme.canvas : SaveTheme.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isPrimary ? SaveTheme.ink : SaveTheme.surface,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isPrimary ? Color.clear : SaveTheme.hairline, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct ShareCategoryGlyph: View {
    var systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(SaveTheme.ink)
            .frame(width: 40, height: 40)
            .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(SaveTheme.hairline, lineWidth: 0.5)
            )
    }
}

private struct ShareEvidenceRow: View {
    var text: String
    var isComplete: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isComplete ? SaveTheme.ink : SaveTheme.muted)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(isComplete ? SaveTheme.ink : SaveTheme.muted)
            Spacer()
        }
    }
}

private struct ShareCheckingStepRow: View {
    var systemImage: String
    var title: String
    var subtitle: String
    var isActive: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            ShareCategoryGlyph(systemImage: systemImage)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SaveTheme.ink)
                Text(subtitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(SaveTheme.muted)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if isActive {
                ProgressView()
                    .tint(SaveTheme.ink)
                    .scaleEffect(0.82)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SaveTheme.ink)
            }
        }
        .padding(12)
        .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(SaveTheme.hairline, lineWidth: 0.5)
        )
    }
}

private struct ShareCaptureFooter: View {
    var text: String = ShareExtensionLanguage.current().localized(
        english: "Confirm to save to Savvy",
        traditionalChinese: "確認後保存至 Savvy",
        simplifiedChinese: "确认后保存至 Savvy",
        japanese: "確認して Savvy に保存",
        korean: "확인 후 Savvy에 저장"
    )

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SaveTheme.muted)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SaveTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 8)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(SaveTheme.hairline, lineWidth: 0.5)
        )
    }
}

private struct PendingSharedPlace: Codable {
    var ownerSubject: String? = nil
    var googlePlaceId: String? = nil
    var name: String
    var address: String
    var category: String
    var latitude: Double
    var longitude: Double
    var dishes: [String]
    var priceRange: String?
    var sourceURL: String?
    var sourceText: String?
    var savedAt: Date
    var coordinateSystem: String? = nil
    var locationProvider: String? = nil
    var providerPlaceId: String? = nil
    var providerMapUrl: String? = nil
    var visitStatus: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [ShareOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil
}

private struct ShareMetadata {
    var resolvedURL: String?
    var title: String?
    var description: String?
    var imageURL: URL?
    var htmlText: String?
    var publicListAnalysis: GoogleMapsListAnalysis?
}

private let shareMetadataHTMLByteLimit = 2_000_000
private let sharedImageOCRLineLimit = 80

private nonisolated func boundedSharedImageData(_ data: Data) -> Data? {
    guard !data.isEmpty, data.count <= 12_000_000 else {
        return nil
    }
    return data
}

private struct SocialPlaceEvidenceDiagnostic: Codable {
    var found: [String]
    var attempts: [String]
    var missingFields: [String]
    var nextBestClue: String
    var suggestedSearchQueries: [String]? = nil

    var statusLabel: String {
        if canSaveAsMapStamp { return "Ready to save" }
        if found.joined(separator: "\n").lowercased().contains("place-bearing source") { return "Possible place" }
        if lowercasedMissingFields.contains(where: { $0.contains("place name") }) { return "Saved for later" }
        if lowercasedMissingFields.contains(where: { $0.contains("address") || $0.contains("coordinates") }) { return "Review candidate" }
        return "Review candidate"
    }

    var primaryActionLabel: String {
        if canSaveAsMapStamp { return "Save place" }
        if statusLabel == "Possible place" { return "Review options" }
        if statusLabel == "Saved for later" { return "Add details" }
        if lowercasedMissingFields.contains(where: { $0.contains("address") || $0.contains("coordinates") }) { return "Confirm place" }
        return "Review"
    }

    var consumerSummary: String {
        if canSaveAsMapStamp { return "Savvy matched this to a place. Review it once, then save it to your map." }
        if statusLabel == "Possible place" { return "Savvy found a likely place in this share. Pick or confirm the place before saving." }
        if statusLabel == "Saved for later" { return "Savvy saved this share. Add a caption, screenshot, or map link when you want it turned into a place." }
        return "Savvy found a possible place. Confirm the details before saving it to your map."
    }

    var canSaveAsMapStamp: Bool {
        let foundText = found.joined(separator: "\n").lowercased()
        return foundText.contains("google places match") &&
            foundText.contains("verified coordinates") &&
            !lowercasedMissingFields.contains(where: { $0.contains("coordinate") })
    }

    private var lowercasedMissingFields: [String] {
        missingFields.map { $0.lowercased() }
    }
}

private struct PendingReviewCandidate: Codable {
    var ownerSubject: String? = nil
    // Preserve app-assigned retry identity when the extension rewrites the shared queue.
    var localVaultRecordID: UUID? = nil
    var candidateName: String
    var address: String
    var category: String
    var latitude: Double? = nil
    var longitude: Double? = nil
    var sourceURL: String?
    var sourceText: String?
    var evidence: [String]
    var confidence: Double
    var missingInfo: [String]
    var savedAt: Date
    // Shared queue key also decoded by the app PendingReviewCandidate model.
    var googlePlaceId: String? = nil
    var evidenceDiagnostic: SocialPlaceEvidenceDiagnostic? = nil
    var isSourceOnly: Bool = false
    var reviewState: String? = nil
    var openingHours: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [ShareOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var hoursRefreshedAt: Date? = nil

    var isPlaceBearingSource: Bool {
        reviewState == "place_bearing_source"
    }

    var isUnresolvedPlaceCandidate: Bool {
        reviewState == "unresolved_place_candidate"
    }
}

private struct ShareMemoryRecord: Codable {
    var id: UUID
    var state: String
    var sourceURL: String?
    var sourceText: String?
    var title: String
    var placeName: String?
    var address: String?
    var evidence: [String]
    var evidenceDiagnostic: SocialPlaceEvidenceDiagnostic? = nil
    var createdAt: Date
    var ownerSubject: String? = nil
}

// MARK: - Share Extension SwiftUI View

struct ShareExtensionView: View {
    weak var extensionContext: NSExtensionContext?
    weak var hostViewController: UIViewController? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sharedURL: String = ""
    @State private var sharedText: String = ""
    @State private var sharedTitle: String = ""
    @State private var parsedPlace: ParsedPlace?
    @State private var reviewCandidate: PendingReviewCandidate?
    @State private var reviewCandidates: [PendingReviewCandidate] = []
    @State private var responseQuickFacts: ShareQuickFacts?
    @State private var responseSuggestedActions: [String]?
    @State private var candidateQuickFactsByIndex: [Int: ShareQuickFacts] = [:]
    @State private var activeSafariURL: ShareIdentifiableURL?
    @State private var pendingDeliveryLinks: [ShareDeliveryLink] = []
    @State private var showingDeliveryPicker = false
    @State private var handoffToastMessage: String?
    @State private var isParsing = true
    @State private var isSaved = false
    @State private var savedReviewCandidateCount: Int?
    @State private var parseError: String?
    @State private var requiresAIConsent = false
    @State private var offersAnalysisRetry = true
    @State private var selectedCategory: String = "food"
    @State private var analysisCredential: ShareAnalysisCredential?
    @State private var socialSelection: SharePlaceSelection?
    @State private var selectionError: String?
    @State private var isSavingSelection = false
    @State private var analysisAttempt = 0
    @State private var analysisID = UUID()
    @State private var analysisInputKey: String?
    @State private var rotateAnalysisIDOnRetry = false
    @State private var isSocialAnalysis = false
    @State private var shareOwnerSnapshot: ShareOwnerSnapshot?
    @State private var sharedScreenshotThumbnail: UIImage?
    @State private var screenshotPromptPlan: ShareScreenshotPromptPlan?
    @State private var planPlaceExtrasByIndex: [Int: SharePlanPlaceExtras] = [:]
    @State private var selectedCandidateIndices: Set<Int>? = nil
    @State private var movieFrameTimes: [String] = []
    @State private var isMovieInput = false
    @State private var isEditingPlan = false
    @State private var editableCandidateNames: [Int: String] = [:]
    @State private var editableCandidateCategories: [Int: String] = [:]
    @State private var editablePlaceName: String = ""
    @State private var planVisitIntent: SharePlanVisitIntent = .wantToGo
    @State private var planQuickNote: String = ""
    @State private var showQuickNoteField = false
    @State private var isEnqueueingAsyncJob = false
    @State private var asyncJobEnqueued = false
    @State private var asyncJobNotice: String?
    @State private var pendingAutoDismissTask: Task<Void, Never>?
    @State private var isPresentingPartnerShare = false

    private let categories = ["food", "cafe", "bar", "attraction", "stay", "shopping"]

    private var showingConsent: Bool {
        requiresAIConsent && !isParsing && !isSaved && !asyncJobEnqueued
    }

    private var shareContent: some View {
        NavigationView {
            VStack(spacing: 24) {
                if isParsing {
                    if isMovieInput {
                        readingMovieView
                    } else if sharedScreenshotThumbnail != nil {
                        ProgressView(shareText(
                            english: "Looking for places in this screenshot",
                            traditionalChinese: "正在找出截圖中的地點",
                            simplifiedChinese: "正在查找截图中的地点",
                            japanese: "スクリーンショットから場所を探しています",
                            korean: "스크린샷에서 장소를 찾고 있어요"
                        ))
                        .font(ShareAtlasType.body(14))
                        .foregroundStyle(SaveTheme.ink)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .accessibilityIdentifier("share.capture.screenshotLoading")
                    } else {
                        checkingPlaceCluesView
                    }
                } else if asyncJobEnqueued {
                    asyncJobEnqueuedConfirmationView
                } else if isSaved {
                    savedConfirmationView
                } else if let error = parseError {
                    VStack(spacing: 16) {
                        Image(systemName: isMovieInput ? "film" : "link.badge.plus")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(SaveTheme.ink)
                            .frame(width: 56, height: 56)
                            .background(SaveTheme.canvas, in: Circle())
                            .overlay(Circle().stroke(SaveTheme.hairline, lineWidth: 0.5))
                        Text(
                            isSocialAnalysis
                                ? shareText(
                                    english: "Analysis incomplete",
                                    traditionalChinese: "分析未完成",
                                    simplifiedChinese: "分析未完成",
                                    japanese: "解析を完了できませんでした",
                                    korean: "분석이 완료되지 않았어요"
                                )
                                : shareText(
                                    english: "Savvy needs one more clue",
                                    traditionalChinese: "Savvy 還需要一個線索",
                                    simplifiedChinese: "Savvy 还需要一条线索",
                                    japanese: "もうひとつ手がかりが必要です",
                                    korean: "단서가 하나 더 필요해요"
                                )
                        )
                            .font(ShareAtlasType.display(21, relativeTo: .title3))
                            .foregroundStyle(SaveTheme.ink)
                        if let host = ShareDisplayHost.compactHost(from: sharedURL) {
                            ShareHostBadge(host: host)
                        }
                        Text(error)
                            .font(ShareAtlasType.body(14))
                            .foregroundStyle(SaveTheme.muted)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                        if isSocialAnalysis {
                            if offersAnalysisRetry {
                                ShareScrapbookButton(
                                    title: shareText(
                                        english: "Retry analysis",
                                        traditionalChinese: "重新分析",
                                        simplifiedChinese: "重新分析",
                                        japanese: "再解析する",
                                        korean: "다시 분석하기"
                                    ),
                                    systemImage: "arrow.clockwise",
                                    isPrimary: true
                                ) {
                                    if rotateAnalysisIDOnRetry {
                                        analysisID = UUID()
                                        rotateAnalysisIDOnRetry = false
                                    }
                                    analysisAttempt += 1
                                }
                                .accessibilityIdentifier("share.capture.retryAnalysis")
                            }
                            ShareScrapbookButton(
                                title: shareText(
                                    english: "Keep source",
                                    traditionalChinese: "先保存來源",
                                    simplifiedChinese: "先保存来源",
                                    japanese: "元情報を保存",
                                    korean: "출처 먼저 보관"
                                ),
                                systemImage: "bookmark",
                                isPrimary: false,
                                action: keepSocialSource
                            )
                            .accessibilityIdentifier("share.capture.keepSource")
                        } else if canKeepSharedWebSource {
                            ShareScrapbookButton(
                                title: shareText(
                                    english: "Keep source",
                                    traditionalChinese: "先保存來源",
                                    simplifiedChinese: "先保存来源",
                                    japanese: "元情報を保存",
                                    korean: "출처 먼저 보관"
                                ),
                                systemImage: "bookmark",
                                isPrimary: true,
                                action: keepSharedWebSource
                            )
                            .accessibilityIdentifier("share.capture.keepSource")
                        }
                        Text(
                            (isMovieInput || isSocialAnalysis || canKeepSharedWebSource)
                                ? shareText(
                                    english: "No place has been added to your map.",
                                    traditionalChinese: "來源尚未加入地圖。",
                                    simplifiedChinese: "来源尚未加入地图。",
                                    japanese: "まだ地図には追加されていません。",
                                    korean: "아직 지도에 추가된 장소가 없어요."
                                )
                                : shareText(
                                    english: "Try sharing a map link, a clearer caption, or a frame with the place name.",
                                    traditionalChinese: "試試分享地圖連結、更清楚的貼文內容，或有店名的畫面。",
                                    simplifiedChinese: "试试分享地图链接、更清晰的帖子内容，或包含店名的画面。",
                                    japanese: "地図リンクや分かりやすい本文、店名が写った画面を共有してみてください。",
                                    korean: "지도 링크나 더 명확한 게시물, 장소 이름이 보이는 화면을 공유해 보세요."
                                )
                        )
                            .font(ShareAtlasType.body(12))
                            .foregroundStyle(SaveTheme.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(SaveTheme.hairline, lineWidth: 0.5)
                    )
                    .padding(.horizontal, 18)
                    .frame(maxHeight: .infinity)
                    .accessibilityIdentifier("share.capture.error")
                } else if let currentSelection = socialSelection {
                    socialPlanToReviewSheet(
                        selection: Binding(
                            get: { socialSelection ?? currentSelection },
                            set: { socialSelection = $0 }
                        )
                    )
                } else if !reviewCandidates.isEmpty {
                    reviewCandidatesPreview(reviewCandidates)
                } else if let candidate = reviewCandidate {
                    reviewCandidatesPreview([candidate])
                } else if let place = parsedPlace {
                    placePreview(place)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SaveTheme.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SaveTheme.canvas, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(
                        socialSelection?.completed.isEmpty == false
                            ? shareText(
                                english: "Done",
                                traditionalChinese: "完成",
                                simplifiedChinese: "完成",
                                japanese: "完了",
                                korean: "완료"
                            )
                            : shareText(
                                english: "Cancel",
                                traditionalChinese: "取消",
                                simplifiedChinese: "取消",
                                japanese: "キャンセル",
                                korean: "취소"
                            )
                    ) {
                        if socialSelection?.completed.isEmpty == false {
                            extensionContext?.completeRequest(returningItems: nil)
                        } else {
                            extensionContext?.cancelRequest(withError: NSError(domain: "com.save", code: 0))
                        }
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(SaveTheme.ink)
                }
                ToolbarItem(placement: .principal) {
                    ShareBrandWordmarkPill()
                }
            }
        }
        .preferredColorScheme(.light)
        .tint(SaveTheme.ink)
        .background(SaveTheme.canvas.ignoresSafeArea())
    }

    @GestureState private var consentDrag: CGFloat = 0

    private func closeConsent() {
        guard showingConsent else { return }
        requiresAIConsent = false
        extensionContext?.completeRequest(returningItems: nil)
    }

    // The extension host is transparent. This is the only card above the source app.
    private var consentSurface: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: closeConsent)
                    .accessibilityHidden(true)
                aiConsentPromptView(maxCardHeight: max(240, proxy.size.height - 64))
                    .overlay(alignment: .top) {
                        Capsule().fill(Color.black.opacity(0.2))
                            .frame(width: 42, height: 5)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .contentShape(Rectangle())
                            .gesture(DragGesture()
                                .updating($consentDrag) { value, offset, _ in offset = max(0, value.translation.height) }
                                .onEnded { value in
                                    if value.translation.height > 80 { closeConsent() }
                                })
                            .accessibilityHidden(true)
                    }
                    .overlay(alignment: .topLeading) {
                        if let host = ShareDisplayHost.compactHost(from: sharedURL) {
                            ShareHostBadge(host: host)
                                .frame(maxWidth: 112, alignment: .leading)
                                .padding(.leading, 18).padding(.top, 32)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button(action: closeConsent) {
                            Image(systemName: "xmark").font(.body.weight(.medium))
                                .foregroundStyle(SaveTheme.ink)
                                .frame(width: 34, height: 34).background(Color.black.opacity(0.06), in: Circle())
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(shareText(english: "Close", traditionalChinese: "關閉", simplifiedChinese: "关闭",
                                                      japanese: "閉じる", korean: "닫기"))
                        .accessibilityIdentifier("share.aiConsent.close")
                        .padding(.trailing, 12).padding(.top, 22)
                    }
                    .padding(.bottom, 12)
                    .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .offset(y: consentDrag)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .accessibilityAction(.escape, closeConsent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    var body: some View {
        ZStack {
            if showingConsent {
                consentSurface
            } else {
                shareContent
            }
        }
        .sheet(item: $activeSafariURL) { item in
            ShareSafariSheet(url: item.url)
                .ignoresSafeArea()
        }
        .confirmationDialog(
            shareText(
                english: "Choose delivery app",
                traditionalChinese: "選擇外送平台",
                simplifiedChinese: "选择外卖平台",
                japanese: "デリバリーアプリを選択",
                korean: "배달 앱 선택"
            ),
            isPresented: $showingDeliveryPicker,
            titleVisibility: .visible
        ) {
            ForEach(pendingDeliveryLinks, id: \.provider) { link in
                if let url = ShareHandoffResolver.sanitizedHTTPSURL(link.url) {
                    Button(ShareHandoffResolver.deliveryProviderDisplayName(link.provider)) {
                        presentSafariURL(url)
                    }
                }
            }
            Button(shareText(
                english: "Cancel",
                traditionalChinese: "取消",
                simplifiedChinese: "取消",
                japanese: "キャンセル",
                korean: "취소"
            ), role: .cancel) {}
        }
        .overlay(alignment: .bottom) {
            if let toast = handoffToastMessage {
                Text(toast)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SaveTheme.canvas)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(SaveTheme.ink, in: Capsule())
                    .padding(.bottom, 22)
                    .padding(.horizontal, 20)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("share.handoff.toast")
            }
        }
        .task(id: analysisAttempt) {
            // Saving or background-enqueueing during analysis cancels this task;
            // its replacement must not restart foreground work.
            guard !isSaved, !asyncJobEnqueued else { return }
            isParsing = true
            asyncJobNotice = nil
            requiresAIConsent = false
            parseError = nil
            parsedPlace = nil
            socialSelection = nil
            selectionError = nil
            reviewCandidates = []
            responseQuickFacts = nil
            responseSuggestedActions = nil
            candidateQuickFactsByIndex = [:]
            sharedScreenshotThumbnail = nil
            screenshotPromptPlan = nil
            planPlaceExtrasByIndex = [:]
            selectedCandidateIndices = nil
            movieFrameTimes = []
            isMovieInput = false
            isEditingPlan = false
            editableCandidateNames = [:]
            editableCandidateCategories = [:]
            editablePlaceName = ""
            planVisitIntent = .wantToGo
            planQuickNote = ""
            showQuickNoteField = false
            await extractAndParse()
        }
    }

    private func aiConsentPromptView(maxCardHeight: CGFloat) -> some View {
        let disclosure = SavvyAISharingDisclosure(language: .current())
        let canKeep = isSocialAnalysis || canKeepSharedWebSource
        let keep = shareText(
            english: "Keep source without AI", traditionalChinese: "只保存來源，不使用 AI",
            simplifiedChinese: "只保存来源，不使用 AI", japanese: "AI を使わず元情報を保存", korean: "AI 없이 출처만 보관"
        )
        let decline = shareText(
            english: "Not Now", traditionalChinese: "暫時不要", simplifiedChinese: "暂不开启",
            japanese: "今はしない", korean: "나중에"
        )
        return SavvyPermissionSheet(
            title: shareText(
                english: "Find places with Savvy AI", traditionalChinese: "用 Savvy AI 找出地點",
                simplifiedChinese: "用 Savvy AI 找出地点", japanese: "Savvy AI で場所を探す", korean: "Savvy AI로 장소 찾기"
            ),
            message: disclosure.leadMessage,
            details: disclosure.detailItems,
            note: disclosure.controlNote,
            privacy: SAVEProAccessPolicy.Legal.privacyURL(languageCode: disclosure.language.rawValue).map {
                .init(
                    title: disclosure.privacyPolicyLinkTitle,
                    url: $0,
                    id: "share.aiConsent.privacyLink",
                    open: presentSafariURL
                )
            },
            primary: .init(title: shareText(
                english: "Agree & Analyze", traditionalChinese: "同意並開始分析", simplifiedChinese: "同意并开始分析",
                japanese: "同意して解析する", korean: "동의하고 분석 시작"
            ), id: "share.aiConsent.agree") {
                guard requiresAIConsent else { return }
                SaveSharedAIConsent.setGranted(true)
                requiresAIConsent = false
                parseError = nil
                analysisAttempt += 1
            },
            secondary: .init(title: canKeep ? keep : decline,
                             id: canKeep ? "share.aiConsent.keepSource" : "share.aiConsent.decline") {
                guard requiresAIConsent else { return }
                requiresAIConsent = false
                if isSocialAnalysis { keepSocialSource() }
                else if canKeepSharedWebSource { keepSharedWebSource() }
                else { extensionContext?.completeRequest(returningItems: nil) }
            },
            maxCardHeight: maxCardHeight
        )
        .accessibilityIdentifier("share.aiConsent.card")
    }

    private var readingMovieView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(SaveTheme.ink)
            Text(shareText(
                english: "Reading video on this device",
                traditionalChinese: "正在這台裝置上分析影片",
                simplifiedChinese: "正在这台设备上分析视频",
                japanese: "この端末で動画を解析中",
                korean: "이 기기에서 영상 분석 중"
            ))
            .font(ShareAtlasType.display(20, relativeTo: .title3))
            .foregroundStyle(SaveTheme.ink)
            Text(shareText(
                english: "Looking for place names in up to \(SocialMovieAnalysis.maxFrames) frames. Audio isn’t analyzed.",
                traditionalChinese: "從最多 \(SocialMovieAnalysis.maxFrames) 個畫面找出地點名稱，不分析聲音。",
                simplifiedChinese: "从最多 \(SocialMovieAnalysis.maxFrames) 个画面查找地点名称，不分析声音。",
                japanese: "最大 \(SocialMovieAnalysis.maxFrames) 枚の画像から場所の名前を探します。音声は解析しません。",
                korean: "최대 \(SocialMovieAnalysis.maxFrames)개 장면에서 장소 이름을 찾아요. 소리는 분석하지 않아요."
            ))
            .font(ShareAtlasType.body(14))
            .foregroundStyle(SaveTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 18)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.capture.movieLoading")
    }

    private var checkingPlaceCluesView: some View {
        VStack(spacing: 14) {
            HStack {
                if let host = ShareDisplayHost.compactHost(from: sharedURL) {
                    ShareHostBadge(host: host)
                }
                Spacer()
                ShareStatusPill(text: shareText(
                    english: "Checking place clues",
                    traditionalChinese: "解析地點線索中",
                    simplifiedChinese: "解析地点线索中",
                    japanese: "場所の手がかりを確認中",
                    korean: "장소 단서 확인 중"
                ))
            }
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    ShareCategoryGlyph(systemImage: "magnifyingglass")

                    VStack(alignment: .leading, spacing: 4) {
                        Text(shareText(
                            english: "Reading the shared post",
                            traditionalChinese: "正在讀取分享內容",
                            simplifiedChinese: "正在读取分享内容",
                            japanese: "共有された投稿を読み込み中",
                            korean: "공유된 게시물을 읽는 중"
                        ))
                            .font(ShareAtlasType.display(20, relativeTo: .title3))
                            .foregroundStyle(SaveTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(shareText(
                            english: "Savvy is looking for a real place name before it creates a review card.",
                            traditionalChinese: "Savvy 正在尋找真實店名，再為你建立待確認卡片。",
                            simplifiedChinese: "Savvy 正在识别真实店名，再为你生成待确认卡片。",
                            japanese: "確認カードを作成する前に、Savvy が実際の店名を探しています。",
                            korean: "확인 카드를 만들기 전에 Savvy가 실제 장소 이름을 찾고 있어요."
                        ))
                            .font(ShareAtlasType.body(13))
                            .foregroundStyle(SaveTheme.muted)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ShareBadge(text: shareText(
                    english: "No map pin until the place is confirmed",
                    traditionalChinese: "確認地點前不會釘上地圖",
                    simplifiedChinese: "确认地点前不会添加到地图",
                    japanese: "確認するまで地図には追加されません",
                    korean: "장소를 확인하기 전에는 지도에 추가되지 않아요"
                ))

                VStack(spacing: 8) {
                    ShareCheckingStepRow(
                        systemImage: "link",
                        title: shareText(
                            english: "Source received",
                            traditionalChinese: "已收到來源",
                            simplifiedChinese: "已收到来源",
                            japanese: "元情報を受信しました",
                            korean: "출처를 받았어요"
                        ),
                        subtitle: shareText(
                            english: "Link received. Keep it to continue later.",
                            traditionalChinese: "已收到連結；保存後才能稍後處理。",
                            simplifiedChinese: "已收到链接；保存后即可稍后处理。",
                            japanese: "リンクを受け取りました。保存すればあとから続けられます。",
                            korean: "링크를 받았습니다. 보관해 두면 나중에 이어서 처리할 수 있어요."
                        )
                    )
                    ShareCheckingStepRow(
                        systemImage: "text.magnifyingglass",
                        title: shareText(
                            english: "Finding place names",
                            traditionalChinese: "辨識店名線索",
                            simplifiedChinese: "识别店名线索",
                            japanese: "店名を探しています",
                            korean: "장소 이름 찾는 중"
                        ),
                        subtitle: shareText(
                            english: "Captions, handles, and visible clues are being checked.",
                            traditionalChinese: "正在比對貼文文字、帳號與畫面線索。",
                            simplifiedChinese: "正在比对帖子文字、账号与画面线索。",
                            japanese: "本文、アカウント名、見える手がかりを確認しています。",
                            korean: "본문, 계정, 화면 속 단서를 확인하고 있어요."
                        ),
                        isActive: true
                    )
                    ShareCheckingStepRow(
                        systemImage: "rectangle.stack.badge.plus",
                        title: shareText(
                            english: "Review Candidate next",
                            traditionalChinese: "下一步：待確認地點",
                            simplifiedChinese: "下一步：待确认地点",
                            japanese: "次：確認待ちに追加",
                            korean: "다음: 확인 대기 목록"
                        ),
                        subtitle: shareText(
                            english: "Possible places wait in Review before saving.",
                            traditionalChinese: "候選地點會先留在待確認清單，由你核對後再儲存。",
                            simplifiedChinese: "候选地点会先留在待确认列表，经你核对后再保存。",
                            japanese: "候補の場所は保存前に確認待ちに保管されます。",
                            korean: "후보 장소는 저장 전에 확인 대기에서 기다립니다."
                        )
                    )
                }
            }
            .padding(16)
            .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SaveTheme.hairline, lineWidth: 0.5)
            )

            if isSocialAnalysis {
                VStack(spacing: 8) {
                    ShareScrapbookButton(
                        title: isEnqueueingAsyncJob
                            ? shareText(
                                english: "Scheduling background check…",
                                traditionalChinese: "正在排程背景解析…",
                                simplifiedChinese: "正在安排后台解析…",
                                japanese: "バックグラウンド解析を予約中…",
                                korean: "백그라운드 분석 예약 중…"
                            )
                            : shareText(
                                english: "Notify when ready",
                                traditionalChinese: "背景解析完成通知我",
                                simplifiedChinese: "后台解析完成通知我",
                                japanese: "解析完了を通知してもらう",
                                korean: "분석 완료되면 알림 받기"
                            ),
                        systemImage: "bell.badge",
                        isPrimary: true,
                        action: {
                            Task { await enqueueAsyncSocialAnalysis() }
                        }
                    )
                    .disabled(isEnqueueingAsyncJob)
                    .accessibilityIdentifier("share.capture.notifyWhenReady")

                    ShareScrapbookButton(
                        title: shareText(
                            english: "Keep source for later in Savvy",
                            traditionalChinese: "先保存，稍後在 Savvy 處理",
                            simplifiedChinese: "先保存，稍后在 Savvy 处理",
                            japanese: "元情報を保存してあとで Savvy で確認",
                            korean: "먼저 보관하고 나중에 Savvy에서 확인"
                        ),
                        systemImage: "bookmark",
                        isPrimary: false,
                        action: keepSocialSource
                    )
                    .accessibilityIdentifier("share.capture.keepWhileAnalyzing")

                    if let asyncJobNotice {
                        Text(asyncJobNotice)
                            .font(ShareAtlasType.body(12))
                            .foregroundStyle(SaveTheme.muted)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("share.capture.asyncNotice")
                    } else {
                        Text(shareText(
                            english: "Closes now and notifies you to review places before saving to your map.",
                            traditionalChinese: "立即關閉分享視窗，解析完成後通知你進待確認清單核對。",
                            simplifiedChinese: "立即关闭分享窗口，解析完成后通知你进入待确认列表核对。",
                            japanese: "今すぐ閉じて、解析が終わったら確認待ちへの通知をお届けします。",
                            korean: "지금 닫고, 분석이 끝나면 지도에 저장하기 전에 확인 알림을 보내드려요."
                        ))
                            .font(ShareAtlasType.body(12))
                            .foregroundStyle(SaveTheme.muted)
                            .multilineTextAlignment(.center)
                    }
                }
            }

            Spacer(minLength: 8)

            ShareCaptureFooter()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .accessibilityIdentifier("share.capture.loading")
    }

    private var asyncJobEnqueuedConfirmationView: some View {
        VStack(spacing: 14) {
            ShareStatusPill(
                text: shareText(
                    english: "Analyzing in background",
                    traditionalChinese: "背景解析中",
                    simplifiedChinese: "后台解析中",
                    japanese: "バックグラウンド解析中",
                    korean: "백그라운드 분석 중"
                ),
                prominent: true
            )

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    ShareCategoryGlyph(systemImage: "bell.badge.fill")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(shareText(
                            english: "We'll notify you when ready",
                            traditionalChinese: "解析完成會通知你",
                            simplifiedChinese: "解析完成后会通知你",
                            japanese: "解析完了時にお知らせします",
                            korean: "분석이 끝나면 알려드릴게요"
                        ))
                            .font(ShareAtlasType.display(20, relativeTo: .title3))
                            .foregroundStyle(SaveTheme.ink)
                        Text(shareText(
                            english: "Candidates will wait in Plan to review before anything is pinned to your map.",
                            traditionalChinese: "候選地點會先送到「待確認」讓你核對，確認前不會釘上地圖。",
                            simplifiedChinese: "候选地点会先送到“待确认”由你核对，确认前不会钉上地图。",
                            japanese: "候補は「確認待ち」に届き、確認するまで地図には追加されません。",
                            korean: "후보 장소는 확인 대기 목록에 먼저 도착하며, 확인 전에는 지도에 추가되지 않아요."
                        ))
                            .font(ShareAtlasType.body(13))
                            .foregroundStyle(SaveTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SaveTheme.hairline, lineWidth: 0.5)
            )

            Spacer(minLength: 8)
            ShareCaptureFooter()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .accessibilityIdentifier("share.capture.asyncEnqueued")
    }

    private var savedSourceOnly: Bool {
        savedReviewCandidateCount != nil && !reviewCandidates.isEmpty && reviewCandidates.allSatisfy(\.isSourceOnly)
    }

    private var savedAnalysisPending: Bool {
        savedSourceOnly && reviewCandidates.contains { $0.reviewState == "analysis_pending" }
    }

    private var savedConfirmationView: some View {
        VStack(spacing: 14) {
            ShareStatusPill(
                text: savedSourceOnly
                    ? shareText(
                        english: "Source clue saved",
                        traditionalChinese: "來源線索已保存",
                        simplifiedChinese: "来源线索已保存",
                        japanese: "手がかりを保存しました",
                        korean: "출처 단서 저장됨"
                    )
                    : savedReviewCandidateCount == nil
                        ? shareText(
                            english: "Map Stamp saved",
                            traditionalChinese: "地圖章已保存",
                            simplifiedChinese: "地图章已保存",
                            japanese: "マップスタンプを保存しました",
                            korean: "맵 스탬프 저장됨"
                        )
                        : shareText(
                            english: "Added to Review",
                            traditionalChinese: "已加入待確認",
                            simplifiedChinese: "已加入待确认",
                            japanese: "確認待ちに追加しました",
                            korean: "확인 대기에 추가됨"
                        ),
                prominent: true
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    ShareCategoryGlyph(
                        systemImage: savedReviewCandidateCount == nil ? "checkmark.seal.fill" : "tray.and.arrow.down.fill"
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(savedConfirmationTitle)
                            .font(ShareAtlasType.display(20, relativeTo: .title3))
                            .foregroundStyle(SaveTheme.ink)
                            .lineLimit(2)

                        Text(savedConfirmationSubtitle)
                            .font(ShareAtlasType.body(13))
                            .foregroundStyle(SaveTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ShareEvidenceRow(
                        text: isMovieInput ? shareText(
                            english: "Place names saved. Video not saved.",
                            traditionalChinese: "已儲存地點名稱，未儲存影片。",
                            simplifiedChinese: "已保存地点名称，未保存视频。",
                            japanese: "場所の名前を保存しました。動画は保存していません。",
                            korean: "장소 이름만 저장했어요. 영상은 저장하지 않았어요."
                        ) : sharedScreenshotThumbnail != nil && !savedSourceOnly ? shareText(
                            english: "Place names saved from the screenshot",
                            traditionalChinese: "已儲存截圖中的地點名稱",
                            simplifiedChinese: "已保存截图中的地点名称",
                            japanese: "スクリーンショットから場所の名前を保存しました",
                            korean: "스크린샷에서 찾은 장소 이름을 저장했어요"
                        ) : shareText(
                            english: "Source saved",
                            traditionalChinese: "來源已保存",
                            simplifiedChinese: "来源已保存",
                            japanese: "元情報を保存しました",
                            korean: "출처 저장됨"
                        ),
                        isComplete: true
                    )
                    if savedSourceOnly {
                        ShareEvidenceRow(
                            text: savedAnalysisPending
                                ? semanticPendingLabel
                                : shareText(
                                    english: "Exact place still needed",
                                    traditionalChinese: "仍需確認確切地點",
                                    simplifiedChinese: "仍需确认确切地点",
                                    japanese: "正確な場所の確認が必要です",
                                    korean: "정확한 장소 확인 필요"
                                ),
                            isComplete: false
                        )
                        ShareEvidenceRow(
                            text: shareText(
                                english: "Open Savvy to finish analysis",
                                traditionalChinese: "開啟 Savvy 完成分析",
                                simplifiedChinese: "打开 Savvy 完成分析",
                                japanese: "Savvy を開いて解析を完了",
                                korean: "Savvy를 열어 분석 완료하기"
                            ),
                            isComplete: false
                        )
                    } else {
                        ShareEvidenceRow(
                            text: savedReviewCandidateCount == nil
                                ? shareText(
                                    english: "Map pin ready",
                                    traditionalChinese: "地圖標記已就緒",
                                    simplifiedChinese: "地图标记已就绪",
                                    japanese: "マップピンの準備完了",
                                    korean: "지도 핀 준비 완료"
                                )
                                : shareText(
                                    english: "Waiting in Review",
                                    traditionalChinese: "已在待確認清單等待",
                                    simplifiedChinese: "已在待确认列表等待",
                                    japanese: "確認待ちに保管中",
                                    korean: "확인 대기 목록에 보관됨"
                                ),
                            isComplete: true
                        )
                        ShareEvidenceRow(
                            text: shareText(
                                english: "Open Savvy to confirm",
                                traditionalChinese: "開啟 Savvy 確認",
                                simplifiedChinese: "打开 Savvy 确认",
                                japanese: "Savvy を開いて確認",
                                korean: "Savvy를 열어 확인하기"
                            ),
                            isComplete: savedReviewCandidateCount != nil
                        )
                    }
                }
                .padding(12)
                .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )

                if canShareWithPartner {
                    ShareScrapbookButton(
                        title: partnerShareButtonTitle,
                        systemImage: "paperplane",
                        isPrimary: false,
                        action: presentPartnerShareSheet
                    )
                    .accessibilityIdentifier("share.partner.handoff")
                }

                if !isPresentingPartnerShare {
                    Text(shareText(
                        english: "Closing in a moment...",
                        traditionalChinese: "即將自動關閉…",
                        simplifiedChinese: "即将自动关闭…",
                        japanese: "まもなく閉じます…",
                        korean: "잠시 후 닫힙니다…"
                    ))
                        .font(ShareAtlasType.strong(12))
                        .foregroundStyle(SaveTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(16)
            .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SaveTheme.hairline, lineWidth: 0.5)
            )

            Spacer(minLength: 8)

            if !isMovieInput && sharedScreenshotThumbnail == nil {
                ShareCaptureFooter()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var savedConfirmationTitle: String {
        if reviewCandidates.contains(where: { $0.reviewState == "analysis_pending" }) {
            return shareText(
                english: "Source saved; analysis pending",
                traditionalChinese: "來源已保存，分析待完成",
                simplifiedChinese: "来源已保存，分析待完成",
                japanese: "元情報を保存しました（解析待ち）",
                korean: "출처 저장됨 · 분석 대기 중"
            )
        }
        guard let count = savedReviewCandidateCount else {
            return shareText(
                english: "Saved to Savvy",
                traditionalChinese: "已保存至 Savvy",
                simplifiedChinese: "已保存至 Savvy",
                japanese: "Savvy に保存しました",
                korean: "Savvy에 저장됨"
            )
        }
        return count == 1
            ? shareText(
                english: "Review Candidate added",
                traditionalChinese: "已加入 1 個待確認地點",
                simplifiedChinese: "已加入 1 个待确认地点",
                japanese: "確認待ちの場所を 1 件追加しました",
                korean: "확인 대기 장소 1곳 추가됨"
            )
            : shareText(
                english: "\(count) Review Candidates added",
                traditionalChinese: "已加入 \(count) 個待確認地點",
                simplifiedChinese: "已加入 \(count) 个待确认地点",
                japanese: "確認待ちの場所を \(count) 件追加しました",
                korean: "확인 대기 장소 \(count)곳 추가됨"
            )
    }

    private var savedConfirmationSubtitle: String {
        if reviewCandidates.contains(where: { $0.reviewState == "analysis_pending" }) {
            return shareText(
                english: "Open Savvy to finish analysis and map verification.",
                traditionalChinese: "開啟 Savvy 完成分析與地圖核對。",
                simplifiedChinese: "打开 Savvy 完成分析与地图核对。",
                japanese: "Savvy を開いて解析と地図での確認を完了してください。",
                korean: "Savvy를 열어 분석과 지도 확인을 완료해 주세요."
            )
        }
        guard let count = savedReviewCandidateCount else {
            return shareText(
                english: "Open the app to see it on your map.",
                traditionalChinese: "開啟 App 即可在地圖上看到。",
                simplifiedChinese: "打开 App 即可在地图上看到。",
                japanese: "アプリを開くと地図上で確認できます。",
                korean: "앱을 열면 지도에서 바로 볼 수 있어요."
            )
        }
        return count == 1
            ? shareText(
                english: "It will wait in Savvy Review before becoming a Map Stamp.",
                traditionalChinese: "它會先留在 Savvy 待確認清單，確認後再變成地圖章。",
                simplifiedChinese: "它会先留在 Savvy 待确认列表，确认后再变成地图章。",
                japanese: "マップスタンプになる前に Savvy の確認待ちに保管されます。",
                korean: "맵 스탬프가 되기 전 Savvy 확인 대기 목록에 보관됩니다."
            )
            : shareText(
                english: "They will wait in Savvy Review before becoming Map Stamps.",
                traditionalChinese: "這些地點會先留在 Savvy 待確認清單，確認後再變成地圖章。",
                simplifiedChinese: "这些地点会先留在 Savvy 待确认列表，确认后再变成地图章。",
                japanese: "マップスタンプになる前に Savvy の確認待ちに保管されます。",
                korean: "맵 스탬프가 되기 전 Savvy 확인 대기 목록에 보관됩니다."
            )
    }

    // MARK: - Unified Edits Monochrome Light "Plan to review" Floating Agent Sheet

    private var shareLanguage: ShareExtensionLanguage {
        .current()
    }

    private var isMovieReview: Bool { reviewCandidates.first?.reviewState == "movie_ocr_candidate" }

    private func planSourceBadge(urlString: String?, isScreenshot: Bool) -> some View {
        Group {
            if isScreenshot || isMovieReview {
                HStack(spacing: 4) {
                    Image(systemName: isMovieReview ? "film" : "photo")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isMovieReview ? shareText(
                        english: "Video", traditionalChinese: "影片", simplifiedChinese: "视频", japanese: "動画", korean: "동영상"
                    ) : shareText(
                        english: "Screenshot",
                        traditionalChinese: "截圖",
                        simplifiedChinese: "截图",
                        japanese: "スクショ",
                        korean: "스크린샷"
                    ))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(SaveTheme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(SaveTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
            } else if let host = ShareDisplayHost.compactHost(from: urlString) {
                ShareHostBadge(host: host)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 11, weight: .semibold))
                    Text(shareText(
                        english: "Text",
                        traditionalChinese: "文字",
                        simplifiedChinese: "文字",
                        japanese: "テキスト",
                        korean: "텍스트"
                    ))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(SaveTheme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(SaveTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
            }
        }
    }

    private func planHeaderBar(
        headline: String,
        sourceURL: String?,
        isScreenshot: Bool,
        statusBadgeText: String? = nil
    ) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ShareSavvyCompanionEyes(size: 32)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(shareText(
                        english: "Plan to review",
                        traditionalChinese: "待確認計畫",
                        simplifiedChinese: "待确认计划",
                        japanese: "確認プラン",
                        korean: "확인할 항목"
                    ))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SaveTheme.muted)
                        .lineLimit(1)
                    if let statusBadgeText, !statusBadgeText.isEmpty {
                        Text(statusBadgeText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SaveTheme.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SaveTheme.surface, in: Capsule())
                            .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    planSourceBadge(urlString: sourceURL, isScreenshot: isScreenshot)
                }

                Text(headline)
                    .font(ShareAtlasType.display(18, relativeTo: .headline))
                    .foregroundStyle(SaveTheme.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func planSummaryStrip(steps: [String], thumbnail: UIImage?) -> some View {
        let visibleSteps = Array(steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(3))
        return Group {
            if thumbnail != nil || !visibleSteps.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(SaveTheme.hairline, lineWidth: 0.5)
                            )
                            .accessibilityIdentifier("share.plan.thumbnail")
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(visibleSteps.enumerated()), id: \.offset) { _, step in
                            HStack(alignment: .top, spacing: 7) {
                                Circle()
                                    .fill(SaveTheme.ink)
                                    .frame(width: 4, height: 4)
                                    .padding(.top, 6)
                                Text(step)
                                    .font(.system(size: 12.5, weight: .regular))
                                    .foregroundStyle(SaveTheme.muted)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(11)
                .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )
            }
        }
    }

    private var planQuickControlsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(SharePlanVisitIntent.allCases, id: \.self) { intent in
                        let isSelected = planVisitIntent == intent
                        Button {
                            planVisitIntent = intent
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: intent.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(intent.label(language: shareLanguage))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(isSelected ? SaveTheme.canvas : SaveTheme.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isSelected ? SaveTheme.ink : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("share.plan.intent.\(intent.rawValue)")
                    }
                }
                .padding(3)
                .background(SaveTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))

                Spacer(minLength: 6)

                Button {
                    showQuickNoteField.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: planQuickNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "plus.bubble" : "text.bubble.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(planQuickNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? shareText(
                                 english: "Add note",
                                 traditionalChinese: "補一句備註",
                                 simplifiedChinese: "补一句备注",
                                 japanese: "メモを追加",
                                 korean: "메모 추가"
                             )
                             : shareText(
                                 english: "Note added",
                                 traditionalChinese: "已加備註",
                                 simplifiedChinese: "已加备注",
                                 japanese: "メモ済み",
                                 korean: "메모 추가됨"
                             ))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(SaveTheme.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(SaveTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("share.plan.noteToggle")
            }

            if showQuickNoteField || isEditingPlan {
                TextField(
                    shareText(
                        english: "e.g. Saturday dinner with friends, must-order…",
                        traditionalChinese: "例如：週六晚上跟朋友吃、必點鴨血…",
                        simplifiedChinese: "例如：周六晚上跟朋友聚餐、必点招牌菜…",
                        japanese: "例：土曜の夜に友人と、名物メニュー…",
                        korean: "예: 토요일 저녁 친구들과, 대표 메뉴…"
                    ),
                    text: $planQuickNote
                )
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(SaveTheme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )
                .accessibilityIdentifier("share.plan.noteField")
            }
        }
    }

    private func planActionBar(
        editTitle: String,
        confirmTitle: String,
        confirmDisabled: Bool = false,
        confirmIdentifier: String,
        onEdit: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Button(action: onEdit) {
                Text(editTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SaveTheme.ink)
                    .frame(minWidth: 92, minHeight: 48)
                    .padding(.horizontal, 16)
                    .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(SaveTheme.hairline, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("share.plan.edit")

            Button(action: onConfirm) {
                Text(confirmTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SaveTheme.canvas)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.horizontal, 14)
                    .background(SaveTheme.ink.opacity(confirmDisabled ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(confirmDisabled)
            .accessibilityIdentifier(confirmIdentifier)
        }
    }

    private func localizedCategoryLabel(_ category: String) -> String {
        switch category {
        case "food":
            return shareText(
                english: "Food",
                traditionalChinese: "美食",
                simplifiedChinese: "美食",
                japanese: "グルメ",
                korean: "맛집"
            )
        case "cafe":
            return shareText(
                english: "Cafe",
                traditionalChinese: "咖啡廳",
                simplifiedChinese: "咖啡馆",
                japanese: "カフェ",
                korean: "카페"
            )
        case "bar":
            return shareText(
                english: "Bar",
                traditionalChinese: "酒吧",
                simplifiedChinese: "酒吧",
                japanese: "バー",
                korean: "바"
            )
        case "attraction":
            return shareText(
                english: "Attraction",
                traditionalChinese: "景點",
                simplifiedChinese: "景点",
                japanese: "スポット",
                korean: "명소"
            )
        case "stay":
            return shareText(
                english: "Stay",
                traditionalChinese: "住宿",
                simplifiedChinese: "住宿",
                japanese: "宿泊",
                korean: "숙소"
            )
        case "shopping":
            return shareText(
                english: "Shopping",
                traditionalChinese: "逛街",
                simplifiedChinese: "购物",
                japanese: "ショッピング",
                korean: "쇼핑"
            )
        default:
            return category.capitalized
        }
    }

    private func categoryEditorRow(selected: String, onSelect: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(categories, id: \.self) { cat in
                    let isSelected = cat == selected
                    Button { onSelect(cat) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: iconForCategory(cat))
                                .font(.system(size: 10, weight: .semibold))
                            Text(localizedCategoryLabel(cat))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(isSelected ? SaveTheme.canvas : SaveTheme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isSelected ? SaveTheme.ink : SaveTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(isSelected ? Color.clear : SaveTheme.hairline, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func planDetailChips(extras: SharePlanPlaceExtras?) -> some View {
        let timeText = extras?.scheduledTimeText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let party = extras?.partySize
        let dishes = Array((extras?.mustOrderDishes ?? []).prefix(3))
        let hasAny = (timeText?.isEmpty == false) || (party != nil && (party ?? 0) > 0) || !dishes.isEmpty

        return Group {
            if hasAny {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let timeText, !timeText.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(timeText)
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(SaveTheme.canvas)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(SaveTheme.ink, in: Capsule())
                        }
                        if let party, party > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "person.2")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(shareText(
                                    english: "\(party) people",
                                    traditionalChinese: "\(party) 人",
                                    simplifiedChinese: "\(party) 人",
                                    japanese: "\(party) 名",
                                    korean: "\(party)명"
                                ))
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(SaveTheme.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(SaveTheme.surface, in: Capsule())
                            .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
                        }
                        ForEach(dishes, id: \.self) { dish in
                            Text(dish)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(SaveTheme.ink)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(SaveTheme.surface, in: Capsule())
                                .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
                        }
                    }
                }
            }
        }
    }

    private func inferredPlanHeadline(for candidates: [PendingReviewCandidate]) -> String {
        if let customHeadline = screenshotPromptPlan?.headline.trimmingCharacters(in: .whitespacesAndNewlines),
           !customHeadline.isEmpty {
            return customHeadline
        }
        if candidates.count == 1, let first = candidates.first {
            if first.isSourceOnly {
                return shareText(
                    english: "Keep this source clue",
                    traditionalChinese: "先保留這筆靈感來源",
                    simplifiedChinese: "先保留这条灵感来源",
                    japanese: "この手がかりを保存",
                    korean: "이 출처 단서 보관"
                )
            }
            let cleanName = ShareDisplayHost.sanitizeDisplayLine(first.candidateName)
            return shareText(
                english: "Save \(cleanName)",
                traditionalChinese: "儲存「\(cleanName)」",
                simplifiedChinese: "保存“\(cleanName)”",
                japanese: "「\(cleanName)」を保存",
                korean: "'\(cleanName)' 저장"
            )
        }
        return shareText(
            english: "Found \(candidates.count) places to review",
            traditionalChinese: "找到 \(candidates.count) 個待確認地點",
            simplifiedChinese: "找到 \(candidates.count) 个待确认地点",
            japanese: "確認待ちの場所が \(candidates.count) 件見つかりました",
            korean: "확인할 장소 \(candidates.count)곳을 찾았어요"
        )
    }

    private func inferredPlanSteps(for candidates: [PendingReviewCandidate]) -> [String] {
        if isMovieReview {
            return [shareText(
                english: "Read from video frames on this device. Check the names and branches before adding them to Review.",
                traditionalChinese: "已在裝置上辨識影片畫面。請核對店名與分店，再加入待確認清單。",
                simplifiedChinese: "已在设备上识别视频画面。请核对店名与分店，再加入待确认列表。",
                japanese: "端末上で動画の文字を読み取りました。店名と支店を確認してください。",
                korean: "기기에서 영상 속 글자를 읽었어요. 확인 목록에 추가할 매장과 지점을 확인하세요."
            )]
        }
        if let steps = screenshotPromptPlan?.suggestedSteps, !steps.isEmpty {
            return Array(steps.prefix(3))
        }
        if candidates.count == 1, let first = candidates.first {
            if first.isSourceOnly {
                return [
                    shareText(
                        english: "Keep the source clue in Review",
                        traditionalChinese: "保留原文來源到待確認清單",
                        simplifiedChinese: "保留原文来源到待确认列表",
                        japanese: "元の手がかりを確認待ちに保存",
                        korean: "원본 출처 단서를 확인 대기에 보관"
                    ),
                    shareText(
                        english: "Add the venue or address in Savvy before pinning",
                        traditionalChinese: "回 Savvy 補上店名或地址再釘上地圖",
                        simplifiedChinese: "回 Savvy 补上店名或地址再添加到地图",
                        japanese: "Savvy で店名や住所を追加してから地図にピン留め",
                        korean: "Savvy에서 장소명이나 주소를 추가한 뒤 지도에 핀 추가"
                    )
                ]
            }
            return [
                shareText(
                    english: "Check place details and add to Savvy Review",
                    traditionalChinese: "確認店名與分類，加入 Savvy 待確認",
                    simplifiedChinese: "确认店名与分类，加入 Savvy 待确认",
                    japanese: "店名とカテゴリを確認して Savvy の確認待ちに追加",
                    korean: "장소 이름과 카테고리를 확인하고 Savvy 확인 대기에 추가"
                ),
                first.address.isEmpty
                    ? shareText(
                        english: "Verify exact address in Savvy to pin on your map",
                        traditionalChinese: "回 Savvy 補齊精確地址後即可釘上地圖",
                        simplifiedChinese: "回 Savvy 补全精确地址后即可添加到地图",
                        japanese: "Savvy で正確な住所を確認すると地図にピン留めできます",
                        korean: "Savvy에서 정확한 주소를 확인하면 지도에 핀으로 추가돼요"
                    )
                    : shareText(
                        english: "Address clue ready; confirm in Savvy to pin",
                        traditionalChinese: "已擷取地址線索，確認後即可變成地圖標記",
                        simplifiedChinese: "已提取地址线索，确认后即可添加为地图标记",
                        japanese: "住所の手がかりを取得済み。Savvy で確認すると地図に追加されます",
                        korean: "주소 단서를 찾았어요. Savvy에서 확인하면 지도에 추가돼요"
                    )
            ]
        }
        return [
            shareText(
                english: "Pick the places to save into Savvy Review",
                traditionalChinese: "勾選想存的地點，一次加入待確認清單",
                simplifiedChinese: "勾选想存的地点，一并加入待确认列表",
                japanese: "残したい場所を選んでまとめて確認待ちに追加",
                korean: "저장할 장소를 선택해 Savvy 확인 대기에 한 번에 추가"
            ),
            shareText(
                english: "Verify each place in Savvy before pinning on your map",
                traditionalChinese: "確認細節前不會直接變成地圖標記",
                simplifiedChinese: "确认细节前不会直接添加为地图标记",
                japanese: "詳細を確認するまで地図には直接追加されません",
                korean: "세부 정보를 확인하기 전에는 지도에 바로 추가되지 않아요"
            )
        ]
    }

    // MARK: - Place Preview (Unified Plan to review)

    private func placePreview(_ place: ParsedPlace) -> some View {
        let displayName = editablePlaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ShareDisplayHost.sanitizeDisplayLine(place.name)
            : editablePlaceName
        let handoffActions = ShareHandoffResolver.secondaryHandoffActions(
            suggestedActions: responseSuggestedActions,
            quickFacts: responseQuickFacts,
            isSourceOnly: false,
            language: shareLanguage
        )

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    planHeaderBar(
                        headline: shareText(
                            english: "Save \(displayName)",
                            traditionalChinese: "儲存「\(displayName)」到地圖",
                            simplifiedChinese: "保存“\(displayName)”到地图",
                            japanese: "「\(displayName)」をマップに保存",
                            korean: "'\(displayName)' 지도에 저장"
                        ),
                        sourceURL: sharedURL,
                        isScreenshot: false,
                        statusBadgeText: shareText(
                            english: "Map ready",
                            traditionalChinese: "座標已就緒",
                            simplifiedChinese: "坐标已就绪",
                            japanese: "地図に追加可能",
                            korean: "지도 준비됨"
                        )
                    )

                    planSummaryStrip(
                        steps: [
                            shareText(
                                english: "Check place name, category, and visit status",
                                traditionalChinese: "核對地點名稱、分類與想去的狀態",
                                simplifiedChinese: "核对地点名称、分类与想去状态",
                                japanese: "店名・カテゴリ・訪問ステータスを確認",
                                korean: "장소 이름, 카테고리, 방문 상태를 확인하세요"
                            ),
                            shareText(
                                english: "Confirm to save straight into your Savvy map",
                                traditionalChinese: "確認後直接加入你的 Savvy 地圖收藏",
                                simplifiedChinese: "确认后直接加入你的 Savvy 地图收藏",
                                japanese: "確定するとそのまま Savvy マップに保存されます",
                                korean: "확인하면 Savvy 지도에 바로 저장됩니다"
                            )
                        ],
                        thumbnail: nil
                    )

                    planQuickControlsBar

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 11) {
                            ShareCategoryGlyph(systemImage: iconForCategory(selectedCategory))

                            VStack(alignment: .leading, spacing: 4) {
                                if isEditingPlan {
                                    TextField(
                                        shareText(
                                            english: "Place name",
                                            traditionalChinese: "地點名稱",
                                            simplifiedChinese: "地点名称",
                                            japanese: "場所名",
                                            korean: "장소 이름"
                                        ),
                                        text: Binding(
                                            get: { editablePlaceName.isEmpty ? place.name : editablePlaceName },
                                            set: { editablePlaceName = $0 }
                                        )
                                    )
                                    .font(ShareAtlasType.strong(16))
                                    .foregroundStyle(SaveTheme.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else {
                                    Text(displayName)
                                        .font(ShareAtlasType.strong(16))
                                        .foregroundStyle(SaveTheme.ink)
                                        .lineLimit(2)
                                }

                                Text(place.address.isEmpty
                                     ? shareText(
                                         english: "Address confirmed from source",
                                         traditionalChinese: "已從地圖來源確認地址",
                                         simplifiedChinese: "已从地图来源确认地址",
                                         japanese: "共有元から住所を確認済み",
                                         korean: "출처에서 주소를 확인했어요"
                                     )
                                     : ShareDisplayHost.sanitizeDisplayLine(place.address))
                                    .font(ShareAtlasType.body(12.5))
                                    .foregroundStyle(SaveTheme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }

                        ShareQuickFactsStrip(facts: responseQuickFacts)

                        if !place.dishes.isEmpty {
                            planDetailChips(extras: SharePlanPlaceExtras(mustOrderDishes: place.dishes))
                        }

                        if isEditingPlan {
                            categoryEditorRow(selected: selectedCategory) { selectedCategory = $0 }
                        }
                    }
                    .padding(14)
                    .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(SaveTheme.hairline, lineWidth: 0.5)
                    )
                }
                .padding(16)
                .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 14)
            }

            VStack(spacing: 8) {
                planActionBar(
                    editTitle: isEditingPlan
                        ? shareText(
                            english: "Done",
                            traditionalChinese: "完成",
                            simplifiedChinese: "完成",
                            japanese: "完了",
                            korean: "완료"
                        )
                        : shareText(
                            english: "Edit",
                            traditionalChinese: "編輯",
                            simplifiedChinese: "编辑",
                            japanese: "編集",
                            korean: "편집"
                        ),
                    confirmTitle: shareText(
                        english: "Confirm & Save",
                        traditionalChinese: "確認儲存",
                        simplifiedChinese: "确认保存",
                        japanese: "確認して保存",
                        korean: "확인 후 저장"
                    ),
                    confirmIdentifier: "share.capture.saveMapStamp",
                    onEdit: { isEditingPlan.toggle() },
                    onConfirm: savePlace
                )
                ShareSmartHandoffRow(actions: handoffActions, onSelect: handleHandoffAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background(SaveTheme.canvas)
            .overlay(alignment: .top) {
                Rectangle().fill(SaveTheme.hairline).frame(height: 0.5)
            }
        }
        .background(SaveTheme.surface.ignoresSafeArea())
    }

    // MARK: - Review Candidates Preview (Unified Plan to review)

    private func reviewCandidatesPreview(_ candidates: [PendingReviewCandidate]) -> some View {
        let activeSelection = resolvedSelectedCandidateIndices(for: candidates)
        let selectedCount = activeSelection.count
        let isScreenshot = sharedScreenshotThumbnail != nil || screenshotPromptPlan != nil
        let firstSourceURL = candidates.first?.sourceURL ?? (sharedURL.isEmpty ? nil : sharedURL)
        let singleFacts = candidates.count == 1 ? (candidateQuickFactsByIndex[0] ?? responseQuickFacts) : responseQuickFacts
        let singleHandoffActions = candidates.count == 1
            ? ShareHandoffResolver.secondaryHandoffActions(
                suggestedActions: responseSuggestedActions,
                quickFacts: singleFacts,
                isSourceOnly: candidates.first?.isSourceOnly ?? false,
                language: shareLanguage
            )
            : []
        let confirmLabel: String = {
            if isMovieReview {
                return shareText(
                    english: "Add to Review (\(selectedCount))", traditionalChinese: "加入待確認清單（\(selectedCount)）",
                    simplifiedChinese: "加入待确认列表（\(selectedCount)）", japanese: "確認リストに追加（\(selectedCount)）",
                    korean: "확인 목록에 추가 (\(selectedCount))"
                )
            }
            if candidates.count == 1, candidates.first?.isSourceOnly == true {
                return shareText(
                    english: "Keep Source Clue",
                    traditionalChinese: "確認保留來源",
                    simplifiedChinese: "确认保留来源",
                    japanese: "手がかりを保存",
                    korean: "출처 단서 보관"
                )
            }
            if candidates.count > 1 {
                return shareText(
                    english: "Confirm & Save (\(selectedCount))",
                    traditionalChinese: "確認儲存 (\(selectedCount))",
                    simplifiedChinese: "确认保存 (\(selectedCount))",
                    japanese: "確認して保存 (\(selectedCount))",
                    korean: "확인 후 저장 (\(selectedCount))"
                )
            }
            return shareText(
                english: "Confirm & Save",
                traditionalChinese: "確認儲存",
                simplifiedChinese: "确认保存",
                japanese: "確認して保存",
                korean: "확인 후 저장"
            )
        }()

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    planHeaderBar(
                        headline: inferredPlanHeadline(for: candidates),
                        sourceURL: firstSourceURL,
                        isScreenshot: isScreenshot,
                        statusBadgeText: screenshotPromptPlan?.mode == "gemini"
                            ? shareText(
                                english: "AI parsed",
                                traditionalChinese: "AI 辨識",
                                simplifiedChinese: "AI 识别",
                                japanese: "AI 解析",
                                korean: "AI 인식"
                            )
                            : (candidates.first?.isSourceOnly == true
                                ? shareText(
                                    english: "Source clue",
                                    traditionalChinese: "來源線索",
                                    simplifiedChinese: "来源线索",
                                    japanese: "元の手がかり",
                                    korean: "출처 단서"
                                )
                                : nil)
                    )

                    planSummaryStrip(
                        steps: inferredPlanSteps(for: candidates),
                        thumbnail: sharedScreenshotThumbnail
                    )

                    ShareQuickFactsStrip(facts: responseQuickFacts, compact: candidates.count > 1)

                    planQuickControlsBar

                    VStack(spacing: 8) {
                        ForEach(Array(candidates.enumerated()), id: \.offset) { index, candidate in
                            let isSelected = activeSelection.contains(index)
                            let currentCategory = editableCandidateCategories[index] ?? candidate.category
                            let currentName = editableCandidateNames[index] ?? ShareDisplayHost.sanitizeDisplayLine(candidate.candidateName)
                            let extras = planPlaceExtrasByIndex[index]

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    if candidates.count > 1 {
                                        Button {
                                            toggleCandidateSelection(index, totalCount: candidates.count)
                                        } label: {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(isSelected ? SaveTheme.ink : SaveTheme.muted)
                                                .frame(width: 24, height: 24)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("share.plan.row.\(index).toggle")
                                    } else {
                                        ShareCategoryGlyph(systemImage: iconForCategory(currentCategory))
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        if isEditingPlan {
                                            TextField(
                                                shareText(
                                                    english: "Place name",
                                                    traditionalChinese: "地點名稱",
                                                    simplifiedChinese: "地点名称",
                                                    japanese: "場所名",
                                                    korean: "장소 이름"
                                                ),
                                                text: Binding(
                                                    get: { editableCandidateNames[index] ?? candidate.candidateName },
                                                    set: { editableCandidateNames[index] = $0 }
                                                )
                                            )
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(SaveTheme.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(SaveTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        } else {
                                            Text(currentName)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(SaveTheme.ink)
                                                .lineLimit(2)
                                        }

                                        let location = candidatePlanSubtitle(candidate, extras: extras)
                                        let subtitle = isMovieReview && movieFrameTimes.indices.contains(index)
                                            ? "\(movieFrameTimes[index]) · \(location)" : location
                                        if !subtitle.isEmpty {
                                            Text(ShareDisplayHost.sanitizeDisplayLine(subtitle))
                                                .font(.system(size: 12.5, weight: .regular))
                                                .foregroundStyle(SaveTheme.muted)
                                                .lineLimit(2)
                                        }

                                        planDetailChips(extras: extras)

                                        if let note = extras?.note?.trimmingCharacters(in: .whitespacesAndNewlines),
                                           !note.isEmpty {
                                            Text(note)
                                                .font(.system(size: 12, weight: .regular))
                                                .foregroundStyle(SaveTheme.muted)
                                                .lineLimit(2)
                                        }

                                        ShareQuickFactsStrip(facts: candidateQuickFactsByIndex[index], compact: true)
                                    }

                                    Spacer(minLength: 4)

                                    if candidates.count > 1 {
                                        Image(systemName: iconForCategory(currentCategory))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(SaveTheme.muted)
                                            .frame(width: 26, height: 26)
                                            .background(SaveTheme.surface, in: Circle())
                                    }
                                }

                                if isEditingPlan {
                                    categoryEditorRow(selected: currentCategory) { newCat in
                                        editableCandidateCategories[index] = newCat
                                    }
                                }
                            }
                            .padding(12)
                            .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(isSelected ? SaveTheme.ink.opacity(0.28) : SaveTheme.hairline, lineWidth: isSelected && candidates.count > 1 ? 1 : 0.5)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if candidates.count > 1 && !isEditingPlan {
                                    toggleCandidateSelection(index, totalCount: candidates.count)
                                }
                            }
                        }
                    }

                    Text(shareText(
                        english: "Nothing becomes a Map Stamp until you confirm it in Savvy.",
                        traditionalChinese: "確認前不會直接變成地圖標記，會在 Savvy 待確認清單等你核對。",
                        simplifiedChinese: "确认前不会直接添加为地图标记，会在 Savvy 待确认列表等你核对。",
                        japanese: "Savvy で確認するまでマップスタンプにはなりません。",
                        korean: "Savvy에서 확인하기 전에는 맵 스탬프가 되지 않습니다."
                    ))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(SaveTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 14)
            }

            VStack(spacing: 8) {
                planActionBar(
                    editTitle: isEditingPlan
                        ? shareText(
                            english: "Done",
                            traditionalChinese: "完成",
                            simplifiedChinese: "完成",
                            japanese: "完了",
                            korean: "완료"
                        )
                        : shareText(
                            english: "Edit",
                            traditionalChinese: "編輯",
                            simplifiedChinese: "编辑",
                            japanese: "編集",
                            korean: "편집"
                        ),
                    confirmTitle: confirmLabel,
                    confirmDisabled: selectedCount == 0,
                    confirmIdentifier: "share.capture.addToReview",
                    onEdit: { isEditingPlan.toggle() },
                    onConfirm: { saveSelectedReviewCandidates(from: candidates) }
                )

                ShareSmartHandoffRow(actions: singleHandoffActions, onSelect: handleHandoffAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background(SaveTheme.canvas)
            .overlay(alignment: .top) {
                Rectangle().fill(SaveTheme.hairline).frame(height: 0.5)
            }
        }
        .background(SaveTheme.surface.ignoresSafeArea())
    }

    // MARK: - Social Analysis Preview (Unified Plan to review)

    private func socialPlanToReviewSheet(selection: Binding<SharePlaceSelection>) -> some View {
        let current = selection.wrappedValue
        let readyCount = current.pendingSelection.filter { $0.destination == .saved }.count
        let pendingCount = current.pendingSelection.count - readyCount
        let confirmDisabled = isSavingSelection || current.pendingSelection.isEmpty
        let singleRowHandoffs: [ShareHandoffAction] = {
            guard current.rows.count == 1, let row = current.rows.first else { return [] }
            return ShareHandoffResolver.secondaryHandoffActions(
                suggestedActions: row.candidate.suggestedActions ?? current.suggestedActions,
                quickFacts: row.candidate.quickFacts ?? current.quickFacts,
                isSourceOnly: false,
                language: shareLanguage
            )
        }()

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    planHeaderBar(
                        headline: current.rows.count == 1
                            ? shareText(
                                english: "Save \(current.rows[0].candidate.name)",
                                traditionalChinese: "儲存「\(current.rows[0].candidate.name)」",
                                simplifiedChinese: "保存“\(current.rows[0].candidate.name)”",
                                japanese: "「\(current.rows[0].candidate.name)」を保存",
                                korean: "'\(current.rows[0].candidate.name)' 저장"
                            )
                            : shareText(
                                english: "Found \(current.rows.count) places",
                                traditionalChinese: "找到 \(current.rows.count) 間推薦地點",
                                simplifiedChinese: "找到 \(current.rows.count) 家推荐地点",
                                japanese: "\(current.rows.count) 件の場所が見つかりました",
                                korean: "\(current.rows.count)곳의 장소를 찾았어요"
                            ),
                        sourceURL: current.sourceURL,
                        isScreenshot: false
                    )

                    planSummaryStrip(
                        steps: [
                            shareText(
                                english: "Select the places you want to keep together",
                                traditionalChinese: "勾選想收進 Savvy 的地點，一次儲存",
                                simplifiedChinese: "勾选想收进 Savvy 的地点，一并保存",
                                japanese: "Savvy に残したい場所を選んでまとめて保存",
                                korean: "Savvy에 보관할 장소를 선택해 한 번에 저장하세요"
                            ),
                            shareText(
                                english: "Matched places save directly; others stay in Review",
                                traditionalChinese: "已核對的店直接進收藏，其餘先放待確認",
                                simplifiedChinese: "已核对的店直接进收藏，其余先放待确认",
                                japanese: "確認済みの場所はそのまま保存、その他は確認待ちへ",
                                korean: "확인된 장소는 바로 저장되고, 나머지는 확인 대기에 남아요"
                            )
                        ],
                        thumbnail: nil
                    )

                    planQuickControlsBar

                    if isEditingPlan {
                        Button {
                            let allSelected = current.rows
                                .filter { current.completed[$0.id] == nil }
                                .allSatisfy { current.selectedIDs.contains($0.id) }
                            selection.wrappedValue.selectAll(!allSelected)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(shareText(
                                    english: "Select / deselect all",
                                    traditionalChinese: "全選／取消全選",
                                    simplifiedChinese: "全选 / 取消全选",
                                    japanese: "すべて選択 / 解除",
                                    korean: "전체 선택 / 해제"
                                ))
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(SaveTheme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(SaveTheme.surface, in: Capsule())
                            .overlay(Capsule().stroke(SaveTheme.hairline, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("share.selection.all")
                    }

                    VStack(spacing: 8) {
                        ForEach(current.rows) { row in
                            let done = current.completed[row.id] != nil
                            let selected = current.selectedIDs.contains(row.id)
                            let facts = row.candidate.quickFacts ?? (current.rows.count == 1 ? current.quickFacts : nil)
                            let isAmbiguousBranch = row.candidate.evidence.contains("Map identity: ambiguous")
                                || row.candidate.missingInfo.contains("Choose the correct map candidate")

                            Button {
                                selection.wrappedValue.toggle(row.id)
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: done ? "checkmark.circle.fill" : (selected ? "checkmark.circle.fill" : "circle"))
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle((done || selected) ? SaveTheme.ink : SaveTheme.muted)
                                        .frame(width: 24, height: 24)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.candidate.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(SaveTheme.ink)
                                            .multilineTextAlignment(.leading)

                                        if !row.candidate.address.isEmpty {
                                            Text(row.candidate.address)
                                                .font(.system(size: 12.5, weight: .regular))
                                                .foregroundStyle(SaveTheme.muted)
                                                .multilineTextAlignment(.leading)
                                        }

                                        ShareQuickFactsStrip(facts: facts, compact: true)

                                        Text(done
                                             ? shareText(
                                                 english: "Added",
                                                 traditionalChinese: "已加入",
                                                 simplifiedChinese: "已加入",
                                                 japanese: "追加済み",
                                                 korean: "추가됨"
                                             )
                                             : row.destination == .saved
                                                ? shareText(
                                                    english: "Matched · add to Saved",
                                                    traditionalChinese: "已找到 · 加入收藏",
                                                    simplifiedChinese: "已匹配 · 加入收藏",
                                                    japanese: "一致 · 保存済みに追加",
                                                    korean: "확인됨 · 저장됨에 추가"
                                                )
                                                : isAmbiguousBranch
                                                    ? shareText(
                                                        english: "Multiple branches · choose branch",
                                                        traditionalChinese: "有多家分店 · 選擇分店",
                                                        simplifiedChinese: "有多家分店 · 选择分店",
                                                        japanese: "複数店舗あり · 店舗を選択",
                                                        korean: "여러 지점 있음 · 지점 선택"
                                                    )
                                                    : shareText(
                                                        english: "Location unclear · keep in Review",
                                                        traditionalChinese: "待補精確地址 · 先存待確認",
                                                        simplifiedChinese: "待补精确地址 · 先存待确认",
                                                        japanese: "住所が不明 · 確認待ちに保存",
                                                        korean: "위치 불명확 · 확인 대기에 보관"
                                                    ))
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(SaveTheme.muted)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(12)
                                .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(selected ? SaveTheme.ink.opacity(0.28) : SaveTheme.hairline, lineWidth: selected ? 1 : 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(done || isSavingSelection)
                            .accessibilityIdentifier("share.selection.row.\(row.id)")
                            .accessibilityValue(done ? "added" : selected ? "selected" : "not selected")
                        }
                    }

                    if let url = ShareHandoffResolver.sanitizedHTTPSURL(current.sourceURL) {
                        Button {
                            presentSafariURL(url)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(shareText(
                                    english: "View original post",
                                    traditionalChinese: "查看原文",
                                    simplifiedChinese: "查看原文",
                                    japanese: "元の投稿を見る",
                                    korean: "원본 게시물 보기"
                                ))
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(SaveTheme.ink)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("share.selection.source")
                    }
                }
                .padding(16)
                .background(SaveTheme.canvas, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(SaveTheme.hairline, lineWidth: 0.5)
                )
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 14)
            }

            VStack(alignment: .leading, spacing: 8) {
                if !current.completed.isEmpty {
                    Text(shareText(
                        english: "Added: \(current.savedCount) saved, \(current.reviewCount) to review",
                        traditionalChinese: "已加入：\(current.savedCount) 家收藏、\(current.reviewCount) 家待確認",
                        simplifiedChinese: "已加入：\(current.savedCount) 家收藏、\(current.reviewCount) 家待确认",
                        japanese: "追加済み：保存済み \(current.savedCount) 件、確認待ち \(current.reviewCount) 件",
                        korean: "추가됨: 저장됨 \(current.savedCount)곳, 확인 대기 \(current.reviewCount)곳"
                    ))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SaveTheme.ink)
                    .accessibilityIdentifier("share.selection.completed")
                }
                if let selectionError {
                    Text(selectionError)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(SaveTheme.muted)
                        .accessibilityIdentifier("share.selection.error")
                }
                Text(shareText(
                    english: "Selection: \(readyCount) saved · \(pendingCount) to review",
                    traditionalChinese: "本次：\(readyCount) 家收藏 · \(pendingCount) 家待確認",
                    simplifiedChinese: "本次：\(readyCount) 家收藏 · \(pendingCount) 家待确认",
                    japanese: "選択中：保存済み \(readyCount) 件 · 確認待ち \(pendingCount) 件",
                    korean: "선택: 저장됨 \(readyCount)곳 · 확인 대기 \(pendingCount)곳"
                ))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(SaveTheme.muted)

                planActionBar(
                    editTitle: isEditingPlan
                        ? shareText(
                            english: "Done",
                            traditionalChinese: "完成",
                            simplifiedChinese: "完成",
                            japanese: "完了",
                            korean: "완료"
                        )
                        : shareText(
                            english: "Edit",
                            traditionalChinese: "編輯",
                            simplifiedChinese: "编辑",
                            japanese: "編集",
                            korean: "편집"
                        ),
                    confirmTitle: isSavingSelection
                        ? shareText(
                            english: "Saving…",
                            traditionalChinese: "儲存中…",
                            simplifiedChinese: "保存中…",
                            japanese: "保存中…",
                            korean: "저장 중…"
                        )
                        : shareText(
                            english: "Confirm & Save (\(current.pendingSelection.count))",
                            traditionalChinese: "確認儲存 (\(current.pendingSelection.count))",
                            simplifiedChinese: "确认保存 (\(current.pendingSelection.count))",
                            japanese: "確認して保存 (\(current.pendingSelection.count))",
                            korean: "확인 후 저장 (\(current.pendingSelection.count))"
                        ),
                    confirmDisabled: confirmDisabled,
                    confirmIdentifier: "share.selection.confirm",
                    onEdit: { isEditingPlan.toggle() },
                    onConfirm: saveSocialSelection
                )

                ShareSmartHandoffRow(actions: singleRowHandoffs, onSelect: handleHandoffAction)

                if !current.completed.isEmpty, canShareWithPartner {
                    ShareScrapbookButton(
                        title: partnerShareButtonTitle,
                        systemImage: "paperplane",
                        isPrimary: false,
                        action: presentPartnerShareSheet
                    )
                    .accessibilityIdentifier("share.partner.handoff")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background(SaveTheme.canvas)
            .overlay(alignment: .top) {
                Rectangle().fill(SaveTheme.hairline).frame(height: 0.5)
            }
        }
        .background(SaveTheme.surface.ignoresSafeArea())
    }

    private func resolvedSelectedCandidateIndices(for candidates: [PendingReviewCandidate]) -> Set<Int> {
        let validIndices = Set(0..<candidates.count)
        return (selectedCandidateIndices ?? validIndices).intersection(validIndices)
    }

    private func toggleCandidateSelection(_ index: Int, totalCount: Int) {
        var current = selectedCandidateIndices ?? Set(0..<totalCount)
        if current.contains(index) {
            current.remove(index)
        } else {
            current.insert(index)
        }
        selectedCandidateIndices = current
    }

    private func candidatePlanSubtitle(_ candidate: PendingReviewCandidate, extras: SharePlanPlaceExtras?) -> String {
        if !candidate.address.isEmpty { return candidate.address }
        if let city = extras?.city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
            return city
        }
        return candidateLocationSubtitle(candidate)
    }

    private func saveSelectedReviewCandidates(from candidates: [PendingReviewCandidate]) {
        let activeSelection = resolvedSelectedCandidateIndices(for: candidates)
        let trimmedNote = planQuickNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let intentTag = "Intent: \(planVisitIntent.rawValue)"

        let prepared: [PendingReviewCandidate] = candidates.enumerated().compactMap { index, candidate in
            guard activeSelection.contains(index) else { return nil }
            var updated = candidate
            if let editedName = editableCandidateNames[index]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !editedName.isEmpty {
                updated.candidateName = editedName
            }
            if let editedCategory = editableCandidateCategories[index], !editedCategory.isEmpty {
                updated.category = editedCategory
            }
            if !updated.evidence.contains(intentTag) {
                updated.evidence.append(intentTag)
            }
            if !trimmedNote.isEmpty {
                let noteLine = "User note: \(trimmedNote)"
                if !updated.evidence.contains(noteLine) {
                    updated.evidence.append(noteLine)
                }
                let existingSource = updated.sourceText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                updated.sourceText = existingSource.isEmpty ? trimmedNote : "\(existingSource)\n\(trimmedNote)"
            }
            return updated
        }
        guard !prepared.isEmpty else { return }
        saveReviewCandidates(prepared)
    }

    private func candidateLocationSubtitle(_ candidate: PendingReviewCandidate) -> String {
        if !candidate.address.isEmpty { return candidate.address }
        let cityHint = candidate.evidence
            .compactMap { evidenceCityHint(from: $0) }
            .first
        if candidate.reviewState == "analysis_pending" { return semanticPendingLabel }
        return cityHint ?? shareText(
            english: "Needs exact address",
            traditionalChinese: "待確認精確地址",
            simplifiedChinese: "待确认精确地址",
            japanese: "正確な住所が必要です",
            korean: "정확한 주소 필요"
        )
    }

    private func evidenceCityHint(from text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("shilin") || text.contains("士林") {
            return shareText(
                english: "Taipei · near Shilin Station",
                traditionalChinese: "台北 · 士林站周邊",
                simplifiedChinese: "台北 · 士林站附近",
                japanese: "台北・士林駅周辺",
                korean: "타이베이 · 스린역 인근"
            )
        }
        if lower.contains("taipei") || text.contains("台北") {
            return shareText(
                english: "Taipei",
                traditionalChinese: "台北",
                simplifiedChinese: "台北",
                japanese: "台北",
                korean: "타이베이"
            )
        }
        return nil
    }

    private var semanticPendingLabel: String {
        shareText(
            english: "Analysis pending",
            traditionalChinese: "分析待完成",
            simplifiedChinese: "分析待完成",
            japanese: "解析待ち",
            korean: "분석 대기 중"
        )
    }

    // MARK: - Extract & Parse

    private func extractAndParse() async {
        bindShareSessionOwnerIfNeeded()
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            parseError = shareText(
                english: "No content to parse",
                traditionalChinese: "沒有可解析的分享內容",
                simplifiedChinese: "没有可解析的分享内容",
                japanese: "解析できる内容がありません",
                korean: "분석할 내용이 없습니다"
            )
            isParsing = false
            return
        }

        // A movie may advertise a file URL, text or a poster too. Never
        // send any of those to a remote fallback for a local movie share.
        let movies = items.flatMap { $0.attachments ?? [] }.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        }
        if let movie = movies.first {
            isMovieInput = true
            await analyzeSharedMovie(movie, single: movies.count == 1)
            return
        }

        var extractedImageData: Data?

        // Extract URL, text, or screenshot image.
        for item in items {
            if let title = item.attributedTitle?.string, !title.isEmpty {
                sharedTitle = title
            }
            if let text = item.attributedContentText?.string, !text.isEmpty, sharedText.isEmpty {
                sharedText = text
            }

            guard let attachments = item.attachments else { continue }
            for attachment in attachments {
                if attachment.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await attachment.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                        sharedURL = url.absoluteString
                    }
                } else if attachment.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                    if let text = try? await attachment.loadItem(forTypeIdentifier: UTType.text.identifier) as? String {
                        sharedText = text
                    }
                }
                if extractedImageData == nil,
                   attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                   let imageData = await sharedImageData(from: attachment) {
                    extractedImageData = imageData
                }
            }
        }

        // Mainland app shares often paste boilerplate text with an embedded
        // short URL instead of a URL item; recover the link so the social
        // pipeline runs instead of falling through to the AI text path.
        let shareBundle = sharedURL.isEmpty && !sharedText.isEmpty
            ? SocialShareTextNormalizer.normalize(sharedText)
            : nil
        let resolvedShareURLString = sharedURL.isEmpty ? (shareBundle?.primaryURLString ?? "") : sharedURL
        let content = resolvedShareURLString.isEmpty ? sharedText : resolvedShareURLString
        if let imageData = extractedImageData, resolvedShareURLString.isEmpty {
            sharedScreenshotThumbnail = ShareScreenshotCaptureHelper.thumbnailImage(from: imageData)
            if let planCandidates = await screenshotPromptCandidates(
                from: imageData,
                sharedTitle: sharedTitle,
                sharedText: sharedText
            ), !planCandidates.isEmpty {
                reviewCandidates = planCandidates
                selectedCandidateIndices = Set(0..<planCandidates.count)
                selectedCategory = planCandidates.first?.category ?? "food"
                isParsing = false
                return
            }
            let candidates = await sharedImageReviewCandidates(
                from: imageData,
                sharedTitle: sharedTitle,
                sharedText: sharedText
            )
            if !candidates.isEmpty {
                reviewCandidates = candidates
                selectedCandidateIndices = Set(0..<candidates.count)
                selectedCategory = reviewCandidates.first?.category ?? "food"
                isParsing = false
                return
            }
            parseError = shareText(
                english: "Savvy could not read enough place text from this screenshot. Try sharing a clearer screenshot, caption, or map link.",
                traditionalChinese: "Savvy 無法從這張截圖讀出足夠的地點文字。請改分享更清晰的截圖、貼文內容或地圖連結。",
                simplifiedChinese: "Savvy 无法从这张截图读出足够的地点文字。请改分享更清晰的截图、帖子内容或地图链接。",
                japanese: "このスクリーンショットからは場所の情報を十分に読み取れませんでした。より鮮明なスクリーンショット、本文、または地図リンクを共有してください。",
                korean: "이 스크린샷에서 장소 정보를 충분히 읽지 못했어요. 더 선명한 스크린샷이나 본문, 지도 링크를 공유해 주세요."
            )
            isParsing = false
            return
        }

        guard !content.isEmpty else {
            parseError = shareText(
                english: "No URL or text found in shared content",
                traditionalChinese: "分享內容中找不到網址或文字",
                simplifiedChinese: "分享内容中找不到网址或文字",
                japanese: "共有内容に URL またはテキストが見つかりませんでした",
                korean: "공유된 내용에서 URL이나 텍스트를 찾지 못했어요"
            )
            isParsing = false
            return
        }

        let shareEvidence = [sharedTitle, sharedText].filter { !$0.isEmpty }.joined(separator: "\n")
        let shareURL = resolvedShareURLString.isEmpty ? content : resolvedShareURLString
        if !resolvedShareURLString.isEmpty {
            sharedURL = resolvedShareURLString
        }
        let knownPlaceNames = SavePlaceLinkGate.knownPlaceNames()
        if SavePlaceLinkGate.rejects(
            urlString: shareURL,
            evidence: shareEvidence,
            knownPlaceNames: knownPlaceNames,
            allowUnresolvedWebSources: true
        ) {
            parseError = SavePlaceLinkGate.notAPlaceMessage
            reviewCandidates = []
            parsedPlace = nil
            isParsing = false
            return
        }

        if let sourceURL = URL(string: resolvedShareURLString),
           isSocialURL(sourceURL) {
            sharedURL = resolvedShareURLString
            isSocialAnalysis = true
            await analyzeSharedSocialURL(resolvedShareURLString)
            isParsing = false
            return
        }

        var metadata = await shareMetadata(from: resolvedShareURLString)
        let parseContent = metadata.resolvedURL.flatMap { $0.isEmpty ? nil : $0 } ?? content
        if !resolvedShareURLString.isEmpty,
           let resolvedURL = URL(string: parseContent),
           resolvedURL.scheme == "http" || resolvedURL.scheme == "https" {
            sharedURL = parseContent
            if isSocialURL(resolvedURL) {
                isSocialAnalysis = true
                await analyzeSharedSocialURL(parseContent)
                isParsing = false
                return
            }
        }
        if metadata.publicListAnalysis == nil {
            metadata.publicListAnalysis = await GoogleMapsPublicListLoader.load(sourceURL: parseContent)
        }

        if GoogleMapsListPlaceExtractor.looksLikeGoogleMapsList(
            sourceURL: parseContent,
            title: sharedTitle,
            text: sharedText,
            metadataTitle: metadata.title,
            metadataDescription: metadata.description
        ) {
            let listCandidates = googleMapsListReviewCandidates(
                from: metadata,
                sourceURLString: parseContent,
                sharedTitle: sharedTitle,
                sharedText: sharedText
            )
            if !listCandidates.isEmpty {
                reviewCandidates = listCandidates
                selectedCategory = reviewCandidates.first?.category ?? "food"
                isParsing = false
                return
            }
            let sourceOnly = googleMapsListSourceOnlyReviewCandidate(
                from: metadata,
                sourceURLString: parseContent,
                sharedTitle: sharedTitle,
                sharedText: sharedText
            )
            reviewCandidates = [sourceOnly]
            selectedCategory = sourceOnly.category
            isParsing = false
            return
        }

        if let chinaMapCandidate = deterministicChinaMapReviewCandidate(
            from: parseContent,
            title: sharedTitle,
            text: sharedText
        ) {
            reviewCandidates = [chinaMapCandidate]
            selectedCategory = chinaMapCandidate.category
            isParsing = false
            return
        }

        if let mapPlace = deterministicMapPlace(from: parseContent, title: sharedTitle, text: sharedText) {
            parsedPlace = mapPlace
            selectedCategory = mapPlace.category
            isParsing = false
            return
        }

        if let mapCandidate = deterministicMapReviewCandidate(from: parseContent, title: sharedTitle, text: sharedText) {
            reviewCandidates = [mapCandidate]
            selectedCategory = mapCandidate.category
            isParsing = false
            return
        }

        if SocialShareTextNormalizer.isGenericTaobaoProductURL(parseContent) {
            let sourceOnly = sourceOnlyReviewCandidate(
                sourceURLString: parseContent,
                evidenceText: publicMetadataEvidence(from: metadata, sharedTitle: sharedTitle, sharedText: sharedText)
            )
            reviewCandidates = [sourceOnly]
            selectedCategory = sourceOnly.category
            isParsing = false
            return
        }

        let aiContent = [sharedTitle, sharedText, metadata.title, metadata.description, parseContent]
            .compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        // Parse with Gemini only when the shared URL does not contain usable map coordinates.
        do {
            guard hasMeaningfulPlaceContext(aiContent, sourceURLString: parseContent) else {
                throw NSError(domain: "save", code: 4, userInfo: [NSLocalizedDescriptionKey: shareText(
                    english: "Share a map link or a post with a visible place name so Savvy does not guess the wrong city.",
                    traditionalChinese: "請分享地圖連結或包含清楚店名的貼文，避免 Savvy 猜錯城市。",
                    simplifiedChinese: "请分享地图链接或包含清晰店名的帖子，避免 Savvy 猜错城市。",
                    japanese: "別の都市と誤認しないよう、地図リンクまたは店名が分かる投稿を共有してください。",
                    korean: "Savvy가 다른 도시로 오인하지 않도록 지도 링크나 장소 이름이 보이는 게시물을 공유해 주세요."
                )])
            }
            let aiPlace = try await parseWithGemini(content: aiContent, sourceURLString: parseContent)
            if hasReliableCoordinates(aiPlace) {
                parsedPlace = aiPlace
                selectedCategory = aiPlace.category
            } else if let candidate = reviewCandidate(from: aiPlace, sourceURLString: parseContent, sourceText: aiContent) {
                reviewCandidate = candidate
                selectedCategory = candidate.category
            } else {
                throw NSError(domain: "save", code: 5, userInfo: [NSLocalizedDescriptionKey: shareText(
                    english: "Savvy could not identify one exact place from this post. Share the map link or include the place name.",
                    traditionalChinese: "Savvy 無法從這則貼文辨識出確切地點。請分享地圖連結或附上店名。",
                    simplifiedChinese: "Savvy 无法从这条帖子识别出确切地点。请分享地图链接或附上店名。",
                    japanese: "この投稿から特定の場所を判別できませんでした。地図リンクを共有するか店名を含めてください。",
                    korean: "이 게시물에서 정확한 장소를 찾지 못했어요. 지도 링크를 공유하거나 장소 이름을 함께 넣어 주세요."
                )])
            }
        } catch {
            if case ShareAnalysisError.aiConsentRequired = error {
                requiresAIConsent = true
                offersAnalysisRetry = false
                parseError = error.localizedDescription
            } else if let linkedName = SavePlaceLinkGate.linkedPlaceName(
                in: aiContent,
                knownPlaceNames: knownPlaceNames
            ) {
                reviewCandidates = [linkedShareCandidate(name: linkedName, sourceURL: parseContent, text: shareEvidence)]
                selectedCategory = reviewCandidates.first?.category ?? "food"
            } else if canKeepSharedWebSource {
                parseError = userFacingParseError(from: error)
            } else if saveSourceOnlyMemory(parseContent, reason: error.localizedDescription) || parseError == nil {
                parseError = parseError ?? userFacingParseError(from: error)
            }
        }
        isParsing = false
    }

    private func linkedShareCandidate(name: String, sourceURL: String, text: String) -> PendingReviewCandidate {
        PendingReviewCandidate(
            candidateName: name,
            address: "",
            category: "food",
            sourceURL: sourceURL.isEmpty ? nil : sourceURL,
            sourceText: text.isEmpty ? nil : text,
            evidence: [
                "Linked to saved place: \(name)",
                sourceURL.isEmpty ? nil : "Source URL: \(sourceURL)"
            ].compactMap { $0 },
            confidence: 0.8,
            missingInfo: [],
            savedAt: Date()
        )
    }

    private func shareText(
        english: String,
        traditionalChinese: String,
        simplifiedChinese: String,
        japanese: String,
        korean: String
    ) -> String {
        ShareExtensionLanguage.current().localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private static func isShareSheetBoilerplateTitle(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lowered = trimmed.lowercased()
        let exactBoilerplate: Set<String> = [
            "instagram", "instagram reel", "instagram post",
            "threads", "tiktok", "tiktok - make your day",
            "youtube", "youtube shorts", "x", "twitter",
            "xiaohongshu", "rednote", "小红书", "小紅書",
            "douyin", "抖音", "大众点评", "大眾點評",
            "美团", "美團", "饿了么", "餓了麼",
        ]
        if exactBoilerplate.contains(lowered) { return true }
        let boilerplatePatterns = [
            #"^(?:check out|see|watch|view)\s+(?:this\s+)?(?:reel|post|video|photo|thread|tweet)\s+(?:by\s+\S+\s+)?on\s+(?:instagram|threads|tiktok|youtube|x|twitter)[.!]?$"#,
            #"^@[a-z0-9._]{1,40}\s+on\s+(?:instagram|threads|tiktok|x|twitter)$"#,
        ]
        return boilerplatePatterns.contains {
            lowered.range(of: $0, options: .regularExpression) != nil
        }
    }

    private var socialCaption: String {
        let cleanedTitle = Self.isShareSheetBoilerplateTitle(sharedTitle) ? "" : sharedTitle
        let normalized = SocialShareTextNormalizer.normalize([cleanedTitle, sharedText, sharedURL]
            .filter { !$0.isEmpty }.joined(separator: "\n")).captionEvidence
        return Self.isShareSheetBoilerplateTitle(normalized) ? "" : normalized
    }

    private func analyzeSharedSocialURL(_ sourceURL: String) async {
        do {
            guard SaveSharedAIConsent.isGranted() else {
                throw ShareAnalysisError.aiConsentRequired
            }
            guard shareSessionStillMatches(requireAnalysisCredential: false) else {
                throw ShareAnalysisError.sessionChanged
            }
            guard let snapshot = shareOwnerSnapshot else { throw ShareAnalysisError.sessionChanged }
            let credential = try snapshot.validatedAnalysisCredential(
                cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
                credential: ShareAnalysisKeychain.read())
            let inputKey = sourceURL + "\n" + socialCaption
            if analysisInputKey != inputKey || analysisCredential != credential {
                analysisID = UUID()
                analysisInputKey = inputKey
                rotateAnalysisIDOnRetry = false
            } else if rotateAnalysisIDOnRetry {
                analysisID = UUID()
                rotateAnalysisIDOnRetry = false
            }
            analysisCredential = credential
            let shareClient = ShareAnalysisClient(aiConsentCheck: { SaveSharedAIConsent.isGranted() })
            let result: ShareAnalysisResponse
            do {
                result = try await shareClient.analyze(sourceURL: sourceURL, caption: socialCaption,
                    credential: credential, analysisID: analysisID)
            } catch ShareAnalysisError.analysisFailed {
                // Only a server-confirmed terminal failure starts a fresh run.
                // Lost responses reuse the ID and replay without another charge.
                try Task.checkCancellation()
                guard !isSaved else { return }
                guard shareSessionStillMatches(), ShareAnalysisKeychain.read() == credential else { throw ShareAnalysisError.sessionChanged }
                analysisID = UUID()
                result = try await shareClient.analyze(sourceURL: sourceURL, caption: socialCaption,
                    credential: credential, analysisID: analysisID)
            }
            try Task.checkCancellation()
            guard !isSaved else { return }
            guard shareSessionStillMatches(), ShareAnalysisKeychain.read() == credential else { throw ShareAnalysisError.sessionChanged }
            guard result.semanticStatus != "analysis_pending" else {
                // Completed pending results are stored against this ID; reuse
                // would replay forever. Rotate so Retry starts a new claim.
                rotateAnalysisIDOnRetry = true
                analysisID = UUID()
                throw result.pendingError
            }
            guard !result.candidates.isEmpty else { throw ShareAnalysisError.noPlaceEvidence }
            responseQuickFacts = result.quickFacts ?? result.candidates.first?.quickFacts
            responseSuggestedActions = result.suggestedActions ?? result.candidates.first?.suggestedActions
            candidateQuickFactsByIndex = Dictionary(
                uniqueKeysWithValues: result.candidates.enumerated().compactMap { index, item in
                    item.quickFacts.map { (index, $0) }
                }
            )
            socialSelection = SharePlaceSelection(
                candidates: result.candidates,
                sourceURL: sourceURL,
                quickFacts: result.quickFacts,
                suggestedActions: result.suggestedActions
            )
            selectionError = nil

        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            let failure = (error as? ShareAnalysisError) ?? .serviceUnavailable
            if case .aiConsentRequired = failure {
                requiresAIConsent = true
                offersAnalysisRetry = false
                parseError = failure.errorDescription
                return
            }
            offersAnalysisRetry = failure.offersImmediateRetry
            parseError = failure.errorDescription
        }
    }

    private func saveSocialSelection() {
        guard !isSaved, !isSavingSelection, var selection = socialSelection,
              !selection.pendingSelection.isEmpty, shareSessionStillMatches() else { return }
        isSavingSelection = true
        selectionError = nil
        defer { socialSelection = selection; isSavingSelection = false }
        do {
            let trimmedNote = planQuickNote.trimmingCharacters(in: .whitespacesAndNewlines)
            let intentTag = "Intent: \(planVisitIntent.rawValue)"
            let enrichedCaption: String = {
                let parts = [socialCaption, trimmedNote].filter { !$0.isEmpty }
                return parts.joined(separator: "\n")
            }()
            let singleRowFallbackQuickFacts = selection.rows.count == 1 ? selection.quickFacts : nil
            try selection.addSelected { row, sourceURL in
                guard shareSessionStillMatches() else { throw ShareAnalysisError.sessionChanged }
                let candidate = row.candidate
                let quickFacts = candidate.quickFacts ?? singleRowFallbackQuickFacts
                let joinedHours = quickFacts?.weekdayHours?.isEmpty == false
                    ? quickFacts?.weekdayHours?.joined(separator: "\n")
                    : quickFacts?.hoursSummary
                let refreshedAt = (quickFacts?.openingPeriods?.isEmpty == false) ? Date() : nil
                let candidateDishes = candidate.sanitizedDishes
                if row.destination == .saved {
                    // Reuse the canonical handoff: the app deduplicates and
                    // enforces its current account's quota when importing.
                    let place = PendingSharedPlace(ownerSubject: shareOwnerSubject,
                        googlePlaceId: candidate.placeId, name: candidate.name,
                        address: candidate.address, category: candidate.category,
                        latitude: candidate.latitude!, longitude: candidate.longitude!,
                        dishes: candidateDishes, priceRange: quickFacts?.priceSummary, sourceURL: sourceURL,
                        sourceText: enrichedCaption.isEmpty ? nil : enrichedCaption, savedAt: Date(),
                        coordinateSystem: candidate.coordinateSystem,
                        locationProvider: candidate.locationProvider,
                        providerPlaceId: candidate.providerPlaceId,
                        providerMapUrl: candidate.providerMapUrl,
                        visitStatus: planVisitIntent.rawValue,
                        openingHours: joinedHours,
                        weekdayHours: quickFacts?.weekdayHours,
                        openingPeriods: quickFacts?.openingPeriods,
                        reservable: quickFacts?.reservable,
                        bookingUrl: quickFacts?.bookingUrl,
                        bookingProvider: quickFacts?.bookingProvider,
                        hoursRefreshedAt: refreshedAt)
                    guard let url = appGroupFileURL(named: SAVEProductionConfig.pendingPlacesFileName),
                          appendPendingItems([place], to: url, as: PendingSharedPlace.self) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                } else {
                    var enrichedEvidence = candidate.evidence
                    if !candidateDishes.isEmpty {
                        let dishLine = "Must-order dishes: \(candidateDishes.joined(separator: ", "))"
                        if !enrichedEvidence.contains(dishLine) { enrichedEvidence.append(dishLine) }
                    }
                    if !enrichedEvidence.contains(intentTag) { enrichedEvidence.append(intentTag) }
                    if !trimmedNote.isEmpty { enrichedEvidence.append("User note: \(trimmedNote)") }
                    let review = PendingReviewCandidate(ownerSubject: shareOwnerSubject,
                        candidateName: candidate.name, address: candidate.address, category: candidate.category,
                        latitude: candidate.isVerified ? candidate.latitude : nil,
                        longitude: candidate.isVerified ? candidate.longitude : nil,
                        sourceURL: sourceURL, sourceText: enrichedCaption,
                        evidence: enrichedEvidence, confidence: candidate.confidence,
                        missingInfo: candidate.missingInfo + ["User confirmation before saving as Map Stamp"],
                        savedAt: Date(), googlePlaceId: candidate.placeId, reviewState: "unresolved_place_candidate",
                        openingHours: joinedHours,
                        weekdayHours: quickFacts?.weekdayHours,
                        openingPeriods: quickFacts?.openingPeriods,
                        reservable: quickFacts?.reservable,
                        bookingUrl: quickFacts?.bookingUrl,
                        bookingProvider: quickFacts?.bookingProvider,
                        hoursRefreshedAt: refreshedAt)
                    guard let url = appGroupFileURL(named: SAVEProductionConfig.pendingReviewCandidatesFileName),
                          appendPendingItems([review], to: url, as: PendingReviewCandidate.self) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }
            // Keep the per-row outcome visible until the user dismisses. Do not
            // claim a cloud save: these are durable, owner-scoped app handoffs.
            selectionError = shareText(
                english: "Saved to the share queue. Open Savvy to view Saved and To review.",
                traditionalChinese: "已保存到分享佇列，開啟 Savvy 查看收藏與待確認。",
                simplifiedChinese: "已保存到分享队列，打开 Savvy 查看收藏与待确认。",
                japanese: "共有キューに保存しました。Savvy を開いて保存済みと確認待ちを見てください。",
                korean: "공유 대기열에 저장했어요. Savvy를 열어 저장됨과 확인 대기를 확인하세요."
            )
        } catch {
            // Successful writes remain disabled; retry acts on unfinished rows.
            // Keep the picker rather than replacing it with an empty error page.
            selectionError = parseError ?? shareText(
                english: "Some places were not added. Completed items are kept; retry the remaining selection.",
                traditionalChinese: "部分地點尚未加入。已加入的會保留，請重試剩餘項目。",
                simplifiedChinese: "部分地点尚未加入。已加入的会保留，请重试剩余项目。",
                japanese: "一部の場所を追加できませんでした。追加済みの項目は保持されるため、残りを再試行してください。",
                korean: "일부 장소가 추가되지 않았습니다. 완료된 항목은 유지되니 남은 항목을 다시 시도해 주세요."
            )
            parseError = nil
        }
    }

    /// The app's active owner is authoritative even before an analysis-only
    /// credential has been provisioned, or after that credential expires.
    private var shareOwnerSubject: String? { shareOwnerSnapshot?.ownerSubject }

    private func bindShareSessionOwnerIfNeeded() {
        if shareOwnerSnapshot == nil {
            shareOwnerSnapshot = ShareOwnerSnapshot(
                cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner())
        }
    }

    private func shareSessionStillMatches(requireAnalysisCredential: Bool = true) -> Bool {
        bindShareSessionOwnerIfNeeded()
        guard let snapshot = shareOwnerSnapshot else {
            parseError = ShareAnalysisError.sessionChanged.errorDescription
            return false
        }
        do {
            try snapshot.validate(
                cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
                credential: ShareAnalysisKeychain.read())
        } catch {
            parseError = ShareAnalysisError.sessionChanged.errorDescription
            return false
        }
        guard requireAnalysisCredential, isSocialAnalysis,
              let credential = analysisCredential else { return true }
        guard ShareAnalysisKeychain.read() == credential, credential.isUsable() else {
            parseError = ShareAnalysisError.sessionChanged.errorDescription
            return false
        }
        return true
    }

    private var canKeepSharedWebSource: Bool {
        guard let url = URL(string: sharedURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }

    private func keepSharedWebSource() {
        guard !isSaved, canKeepSharedWebSource else { return }
        guard shareSessionStillMatches(requireAnalysisCredential: false) else { return }
        let evidenceText = [sharedTitle, sharedText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        var candidate = sourceOnlyReviewCandidate(sourceURLString: sharedURL, evidenceText: evidenceText)
        candidate.ownerSubject = shareOwnerSubject
        candidate.isSourceOnly = true
        reviewCandidates = [candidate]
        saveReviewCandidates([candidate], sourceFallback: true)
        isParsing = false
    }

    private func keepSocialSource() {
        guard !isSaved else { return }
        // Failed analysis never creates a map pin; this button is an explicit
        // local source save. Preserve the originating account when available.
        guard shareSessionStillMatches(requireAnalysisCredential: false) else { return }
        let candidate = PendingReviewCandidate(ownerSubject: shareOwnerSubject,
            candidateName: "Source clue", address: "", category: "other", sourceURL: sharedURL,
            sourceText: socialCaption, evidence: ["Source preserved; semantic analysis pending"],
            confidence: 0, missingInfo: ["Analysis pending", "User confirmation"], savedAt: Date(),
            isSourceOnly: true, reviewState: "analysis_pending")
        reviewCandidates = [candidate]
        saveReviewCandidates([candidate], sourceFallback: true)
        if isSaved {
            isParsing = false
            // Persist first, then cancel the waiting client task. Server-side work may
            // already have started; this does not promise a refund or background execution.
            analysisAttempt += 1
        } else {
            // Surface a disk-write failure instead of leaving it behind the loading panel.
            isParsing = false
        }
    }

    /// Enqueues a 202 Accepted background job (`POST /v0/share-extension/async-jobs`)
    /// and dismisses the Share Extension immediately. Never auto-confirms to `places`.
    @MainActor
    private func enqueueAsyncSocialAnalysis() async {
        guard !isSaved, !asyncJobEnqueued, !isEnqueueingAsyncJob else { return }
        guard !sharedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isEnqueueingAsyncJob = true
        asyncJobNotice = nil
        defer { isEnqueueingAsyncJob = false }

        do {
            guard SaveSharedAIConsent.isGranted() else {
                throw ShareAnalysisError.aiConsentRequired
            }
            bindShareSessionOwnerIfNeeded()
            guard let snapshot = shareOwnerSnapshot else {
                throw ShareAnalysisError.sessionChanged
            }
            let credential = try snapshot.validatedAnalysisCredential(
                cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
                credential: ShareAnalysisKeychain.read()
            )
            let shareClient = ShareAnalysisClient(aiConsentCheck: { SaveSharedAIConsent.isGranted() })
            _ = try await shareClient.enqueueAsyncJob(
                sourceURL: sharedURL,
                caption: socialCaption.isEmpty ? nil : socialCaption,
                ocrText: nil,
                idempotencyKey: analysisID.uuidString.lowercased(),
                foregroundAnalysisID: analysisID,
                credential: credential
            )
            asyncJobEnqueued = true
            isParsing = false
            analysisAttempt += 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let delayNs: UInt64 = reduceMotion ? 100_000_000 : 450_000_000
            pendingAutoDismissTask?.cancel()
            pendingAutoDismissTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled else { return }
                extensionContext?.completeRequest(returningItems: nil)
            }
        } catch is CancellationError {
            return
        } catch {
            let failure = (error as? ShareAnalysisError) ?? .serviceUnavailable
            if case .aiConsentRequired = failure {
                requiresAIConsent = true
                isParsing = false
                offersAnalysisRetry = false
                parseError = failure.errorDescription
                return
            }
            asyncJobNotice = failure.errorDescription
        }
    }

    private var partnerShareSummary: SharePartnerListSummary? {
        guard let liveOwner = SavePlaceLimitHandoff.cachedActiveOwner() else {
            return nil
        }
        if let boundOwner = shareOwnerSubject, boundOwner != liveOwner {
            return nil
        }
        return SharePartnerHandoffCache.load(forOwner: liveOwner)
    }

    private var canShareWithPartner: Bool {
        if partnerShareSummary != nil { return true }
        if ShareHandoffResolver.sanitizedHTTPSURL(sharedURL) != nil { return true }
        if let selectionURL = socialSelection?.sourceURL,
           ShareHandoffResolver.sanitizedHTTPSURL(selectionURL) != nil {
            return true
        }
        return false
    }

    private var partnerShareButtonTitle: String {
        if let listTitle = partnerShareSummary?.listTitle, !listTitle.isEmpty {
            return shareText(
                english: "Share with partner · \(listTitle)",
                traditionalChinese: "同時傳給旅伴 · \(listTitle)",
                simplifiedChinese: "同时传给旅伴 · \(listTitle)",
                japanese: "パートナーに共有 · \(listTitle)",
                korean: "동행에게 공유 · \(listTitle)"
            )
        }
        return shareText(
            english: "Share with partner",
            traditionalChinese: "同時傳給旅伴",
            simplifiedChinese: "同时传给旅伴",
            japanese: "パートナーに共有",
            korean: "동행에게 공유"
        )
    }

    @MainActor
    private func presentPartnerShareSheet() {
        guard let presenter = hostViewController else { return }
        pendingAutoDismissTask?.cancel()
        pendingAutoDismissTask = nil
        isPresentingPartnerShare = true

        var items: [Any] = []
        let placeLabel: String? = {
            if let selection = socialSelection, !selection.rows.isEmpty {
                let names = selection.rows.prefix(3).map(\.candidate.name).joined(separator: "、")
                return names.isEmpty ? nil : names
            }
            if let place = parsedPlace, !place.name.isEmpty {
                return place.name
            }
            let names = reviewCandidates.prefix(3).map(\.candidateName).filter { !$0.isEmpty && $0 != "Source clue" }
            return names.isEmpty ? nil : names.joined(separator: "、")
        }()

        if let partnerList = partnerShareSummary,
           let listURL = ShareHandoffResolver.sanitizedHTTPSURL(partnerList.shareURL) {
            let text = placeLabel.map { "\($0) — \(partnerList.listTitle)" } ?? partnerList.listTitle
            items.append(text)
            items.append(listURL)
        } else if let url = ShareHandoffResolver.sanitizedHTTPSURL(socialSelection?.sourceURL ?? sharedURL) {
            if let placeLabel { items.append(placeLabel) }
            items.append(url)
        } else if let placeLabel {
            items.append(placeLabel)
        }

        guard !items.isEmpty else {
            isPresentingPartnerShare = false
            return
        }

        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activity.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in
                isPresentingPartnerShare = false
                if isSaved {
                    extensionContext?.completeRequest(returningItems: nil)
                }
            }
        }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        }
        presenter.present(activity, animated: !reduceMotion)
    }

    private func scheduleAutoDismiss() {
        pendingAutoDismissTask?.cancel()
        pendingAutoDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, !isPresentingPartnerShare else { return }
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    // MARK: - Gemini Parsing

    private func parseWithGemini(content: String, sourceURLString: String) async throws -> ParsedPlace {
        guard SaveSharedAIConsent.isGranted() else {
            throw ShareAnalysisError.aiConsentRequired
        }
        let prompt = """
        Extract place information from this shared content. Respond ONLY with a valid JSON object, no markdown.

        Content: \(content)

        Response schema:
        {
          "name": "Place Name",
          "address": "Full address",
          "category": "food" | "cafe" | "bar" | "attraction" | "stay" | "shopping",
          "latitude": null,
          "longitude": null,
          "dishes": ["dish1", "dish2"],
          "priceRange": "$$",
          "needsReview": false
        }

        Rules:
        - Extract the place name, address, and category only from explicit text, metadata, or map URL data
        - If it's a restaurant/food URL, extract recommended dishes
        - Use null for latitude and longitude unless exact coordinates are explicitly present in the source or map URL
        - Do not guess a city, address, or coordinates from a social URL alone
        - If the source says Beijing/北京, do not return a Shanghai/上海 place, and vice versa
        - If you can identify a likely place but exact coordinates are missing, keep the place fields and set latitude/longitude to null with needsReview true
        - If you cannot identify one exact place, set needsReview to true and use null for missing fields
        - Never use a popular default city or a plausible replacement place
        - category must be one of: food, cafe, bar, attraction, stay, shopping
        """

        let text = try await generateGeminiText(prompt: prompt, temperature: 0.2, maxOutputTokens: 1024)

        // Parse JSON from response
        var jsonString = text
        if let start = text.range(of: "{"),
           let end = text.range(of: "}", options: .backwards),
           start.lowerBound < end.upperBound {
            jsonString = String(text[start.lowerBound..<end.upperBound])
        }
        guard let jsonData = jsonString.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw NSError(domain: "save", code: 3, userInfo: [NSLocalizedDescriptionKey: "Couldn't parse AI response"])
        }

        let place = ParsedPlace(
            name: dict["name"] as? String ?? "Unknown Place",
            address: dict["address"] as? String ?? "",
            category: dict["category"] as? String ?? "food",
            iconName: iconForCategory(dict["category"] as? String ?? "food"),
            latitude: dict["latitude"] as? Double,
            longitude: dict["longitude"] as? Double,
            dishes: dict["dishes"] as? [String] ?? [],
            priceRange: dict["priceRange"] as? String
        )
        try validateAIPlace(place, against: content, sourceURLString: sourceURLString)
        return place
    }

    private func generateGeminiText(prompt: String, temperature: Double, maxOutputTokens: Int) async throws -> String {
        guard let apiKey = geminiAPIKey(), !apiKey.isEmpty else {
            throw NSError(domain: "save", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gemini direct fallback is disabled"])
        }

        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["temperature": temperature, "maxOutputTokens": maxOutputTokens]
        ]

        var responseData: Data?
        var lastStatusCode = 0

        for model in SAVEProductionConfig.defaultGeminiModelFallbacks {
            let endpoint = SAVEProductionConfig.geminiGenerateContentURL(apiKey: apiKey, model: model)
            let normalizedBody = SAVEProductionConfig.normalizedGeminiRequestBody(body, for: model)
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: normalizedBody)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { continue }
            lastStatusCode = http.statusCode
            if http.statusCode == 200 {
                responseData = data
                break
            }
            if http.statusCode != 404 && http.statusCode != 429 {
                break
            }
        }

        guard let data = responseData else {
            throw NSError(domain: "save", code: lastStatusCode, userInfo: [NSLocalizedDescriptionKey: "Gemini API error \(lastStatusCode)"])
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let candidates = json?["candidates"] as? [[String: Any]],
              let responseContent = candidates.first?["content"] as? [String: Any],
              let parts = responseContent["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw NSError(domain: "save", code: 2, userInfo: [NSLocalizedDescriptionKey: "Empty AI response"])
        }
        return text
    }

    private func shareMetadata(from urlString: String) async -> ShareMetadata {
        if let list = await GoogleMapsPublicListLoader.load(sourceURL: urlString) {
            return ShareMetadata(resolvedURL: urlString, publicListAnalysis: list)
        }
        guard let url = URL(string: urlString), url.scheme?.hasPrefix("http") == true else {
            return ShareMetadata()
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let canonicalURL = SocialShareURLCanonicalizer.analysisURL(
                originalURL: url,
                resolvedURL: response.url
            )
            let shouldUseResponseMetadata = response.url == nil || canonicalURL == response.url
            let html = shouldUseResponseMetadata
                ? String(data: data.prefix(shareMetadataHTMLByteLimit), encoding: .utf8) ?? ""
                : ""
            return ShareMetadata(
                resolvedURL: canonicalURL.absoluteString,
                title: metadataValue(in: html, keys: ["og:title", "twitter:title", "title"]),
                description: metadataValue(in: html, keys: ["og:description", "twitter:description", "description"]),
                imageURL: metadataImageURL(in: html, baseURL: canonicalURL),
                htmlText: html
            )
        } catch {
            return ShareMetadata(resolvedURL: url.absoluteString, title: nil, description: nil)
        }
    }

    private func metadataImageURL(in html: String, baseURL: URL) -> URL? {
        guard let imageValue = metadataValue(in: html, keys: ["og:image", "twitter:image", "image"]),
              let imageURL = URL(string: imageValue, relativeTo: baseURL)?.absoluteURL,
              imageURL.scheme?.hasPrefix("http") == true else {
            return nil
        }
        return imageURL
    }

    private func analyzeSharedMovie(_ provider: NSItemProvider, single: Bool) async {
        defer { isParsing = false }
        do {
            guard single else { throw SocialMovieAnalysis.Failure.unsupported }
            let file = try await SavvyAsyncTimeout.run(nanoseconds: Self.sharedImageLoadTimeoutNanoseconds) {
                try await SocialMovieAnalysis.load(provider)
            }
            let frames = try await SavvyAsyncTimeout.runDetached(nanoseconds: 25_000_000_000) {
                try await SocialMovieAnalysis.frames(in: file)
            }
            try Task.checkCancellation()
            guard shareSessionStillMatches(requireAnalysisCredential: false) else { return }
            let hits = SocialMovieAnalysis.candidates(in: frames)
            guard !hits.isEmpty else {
                parseError = shareText(
                    english: "No venue name was visible in the sampled frames. Share a caption or a screenshot showing the name.",
                    traditionalChinese: "抽到的畫面沒讀到店名。請分享貼文文字，或截下店名出現的畫面。",
                    simplifiedChinese: "抽取的画面里没读到店名。请分享帖子文字，或截下店名出现的画面。",
                    japanese: "動画から店名を読み取れませんでした。本文か店名が見える画像を共有してください。",
                    korean: "영상에서 장소 이름을 찾지 못했어요. 본문이나 이름이 보이는 화면을 공유하세요."
                )
                return
            }
            movieFrameTimes = hits.map { hit in
                let time = Int(hit.seconds)
                return String(format: "%d:%02d", time / 60, time % 60)
            }
            reviewCandidates = hits.map { hit in
                visualReviewCandidate(hit.place, seconds: hit.seconds)
            }
            selectedCandidateIndices = Set(reviewCandidates.indices)
            selectedCategory = reviewCandidates.first?.category ?? "food"
        } catch is CancellationError {
            return
        } catch {
            parseError = shareText(
                english: "Couldn’t read this video. Share one MP4, MOV or M4V up to 90 seconds and 96 MB, or a screenshot.",
                traditionalChinese: "無法讀取影片。請分享單支 90 秒、96 MB 以內的 MP4、MOV 或 M4V，或改傳截圖。",
                simplifiedChinese: "无法读取视频。请分享单个 90 秒、96 MB 以内的 MP4、MOV 或 M4V，也可以改传截图。",
                japanese: "動画を読み取れませんでした。90 秒・96 MB 以内の MP4、MOV、M4V を 1 本、または画像を共有してください。",
                korean: "동영상을 읽지 못했어요. 90초, 96 MB 이하 MP4, MOV, M4V 한 개 또는 스크린샷을 공유하세요."
            )
        }
    }

    private func visualReviewCandidate(_ match: SocialOCRCandidateResult, seconds: Double? = nil) -> PendingReviewCandidate {
        let input = seconds.map { "Input: shared video frame (\(Int($0))s)" } ?? "Input: shared screenshot"
        let category = match.reviewCategory(fallback: fallbackCategory(from: match.categoryContext))
        return PendingReviewCandidate(
            ownerSubject: shareOwnerSubject, candidateName: match.name, address: match.address,
            category: category, sourceURL: nil, sourceText: nil,
            evidence: [input, "OCR-derived candidate: \(match.name)"], confidence: match.confidence,
            missingInfo: ["Confirm exact address / coordinates before saving as a Map Stamp"],
            savedAt: Date(), reviewState: seconds == nil ? "screenshot_ocr_candidate" : "movie_ocr_candidate"
        )
    }

    private nonisolated static let sharedImageLoadTimeoutNanoseconds: UInt64 = 15_000_000_000

    private func sharedImageData(from provider: NSItemProvider) async -> Data? {
        (try? await SavvyAsyncTimeout.run(nanoseconds: Self.sharedImageLoadTimeoutNanoseconds) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) {
                if let data = item as? Data {
                    return boundedSharedImageData(data)
                }
                if let image = item as? UIImage,
                   let data = image.jpegData(compressionQuality: 0.88) {
                    return boundedSharedImageData(data)
                }
                if let url = (item as? URL) ?? (item as? NSURL).map({ $0 as URL }) {
                    let loaded = await Task.detached(priority: .userInitiated) {
                        (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(boundedSharedImageData)
                    }.value
                    if let loaded { return loaded }
                }
            }

            try Task.checkCancellation()
            return await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    continuation.resume(returning: data.flatMap(boundedSharedImageData))
                }
            }
        }) ?? nil
    }

    private func metadataValue(in html: String, keys: [String]) -> String? {
        guard !html.isEmpty else { return nil }

        for key in keys {
            if key == "title",
               let start = html.range(of: "<title", options: [.caseInsensitive]),
               let openEnd = html[start.upperBound...].range(of: ">"),
               let close = html[openEnd.upperBound...].range(of: "</title>", options: [.caseInsensitive]) {
                return cleanHTMLText(String(html[openEnd.upperBound..<close.lowerBound]))
            }

            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let patterns: [(pattern: String, valueCaptureIndex: Int)] = [
                (#"<meta[^>]+(?:property|name)=["']\#(escapedKey)["'][^>]+content=(["'])(.*?)\1[^>]*>"#, 2),
                (#"<meta[^>]+content=(["'])(.*?)\1[^>]+(?:property|name)=["']\#(escapedKey)["'][^>]*>"#, 2)
            ]

            for (pattern, valueCaptureIndex) in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { continue }
                let range = NSRange(html.startIndex..<html.endIndex, in: html)
                guard let match = regex.firstMatch(in: html, range: range),
                      match.numberOfRanges > valueCaptureIndex,
                      let valueRange = Range(match.range(at: valueCaptureIndex), in: html) else {
                    continue
                }
                let value = cleanHTMLText(String(html[valueRange]))
                if !value.isEmpty { return value }
            }
        }

        return nil
    }

    private func cleanHTMLText(_ value: String) -> String {
        decodeNumericHTMLEntities(in: value)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#034;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"[ \t\f]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s+"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodeNumericHTMLEntities(in value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"&#(x[0-9A-Fa-f]+|\d+);"#) else {
            return value
        }

        let nsValue = value as NSString
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: nsValue.length))
        var decoded = value

        for match in matches.reversed() {
            guard match.numberOfRanges > 1,
                  let entityRange = Range(match.range(at: 1), in: value),
                  let fullRange = Range(match.range, in: decoded) else {
                continue
            }

            let entity = String(value[entityRange])
            let codePoint: UInt32?
            if entity.lowercased().hasPrefix("x") {
                codePoint = UInt32(entity.dropFirst(), radix: 16)
            } else {
                codePoint = UInt32(entity)
            }

            guard let codePoint,
                  let scalar = UnicodeScalar(codePoint) else {
                continue
            }

            decoded.replaceSubrange(fullRange, with: String(Character(scalar)))
        }

        return decoded
    }

    private func googleMapsListReviewCandidates(
        from metadata: ShareMetadata,
        sourceURLString: String,
        sharedTitle: String,
        sharedText: String
    ) -> [PendingReviewCandidate] {
        let extracted = metadata.publicListAnalysis?.candidates ?? GoogleMapsListPlaceExtractor.extractCandidates(
            sourceURL: sourceURLString,
            title: sharedTitle,
            text: sharedText,
            metadataTitle: metadata.title,
            metadataDescription: metadata.description,
            htmlText: metadata.htmlText
        )
        guard !extracted.isEmpty else { return [] }

        let listTitle = [metadata.publicListAnalysis?.title, sharedTitle, metadata.title]
            .compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Google Maps saved list"
        let listEvidence = "Google Maps saved list: \(listTitle)"

        return extracted.map { place in
            let hasCoordinates = place.latitude != nil && place.longitude != nil
            let hasAddress = !place.address.isEmpty
            var evidence = [
                "Source URL: \(sourceURLString)",
                listEvidence,
                "Extracted from Google Maps list share"
            ]
            evidence.append(contentsOf: place.evidence)
            if hasCoordinates { evidence.append("Coordinates found in shared list entry") }
            if hasAddress { evidence.append("List place address: \(place.address)") }

            return PendingReviewCandidate(
                candidateName: place.name,
                address: place.address,
                category: fallbackCategory(from: [place.name, place.address, sharedText, metadata.description ?? ""].joined(separator: " ")),
                latitude: place.latitude,
                longitude: place.longitude,
                sourceURL: sourceURLString,
                sourceText: metadata.publicListAnalysis.map { "Google Maps saved list: \($0.title)" }
                    ?? publicMetadataEvidence(from: metadata, sharedTitle: sharedTitle, sharedText: sharedText),
                evidence: evidence,
                confidence: hasCoordinates ? 0.78 : (hasAddress ? 0.68 : 0.56),
                missingInfo: hasCoordinates ? [] : ["Confirm exact address / coordinates before saving as a Map Stamp"],
                savedAt: Date(),
                evidenceDiagnostic: SocialPlaceEvidenceDiagnostic(
                    found: evidence,
                    attempts: [metadata.publicListAnalysis == nil
                        ? "Scanned Google Maps saved-list share metadata/HTML for embedded place links"
                        : "Read public Google Maps list entries and checked the total count"],
                    missingFields: hasCoordinates ? [] : ["coordinates", hasAddress ? "" : "address"].filter { !$0.isEmpty },
                    nextBestClue: hasCoordinates ? "Ready to confirm as a Map Stamp." : "Open the candidate or run Google Places match before saving this as a Map Stamp."
                ),
                isSourceOnly: false,
                reviewState: hasCoordinates ? "map_match_ready" : "google_maps_list_candidate"
            )
        }
    }

    private func googleMapsListSourceOnlyReviewCandidate(
        from metadata: ShareMetadata,
        sourceURLString: String,
        sharedTitle: String,
        sharedText: String
    ) -> PendingReviewCandidate {
        let listTitle = metadata.publicListAnalysis?.title ?? googleMapsListTitle(sharedTitle: sharedTitle, metadataTitle: metadata.title)
        let evidenceText = metadata.publicListAnalysis.map { ["Google Maps saved list: \($0.title)", $0.notice ?? ""].joined(separator: "\n") }
            ?? publicMetadataEvidence(from: metadata, sharedTitle: sharedTitle, sharedText: sharedText)
        let evidence = [
            "Source URL: \(sourceURLString)",
            "Google Maps saved list: \(listTitle)",
            metadata.publicListAnalysis?.notice ?? "No public place links were exposed in the shared list metadata/HTML"
        ]
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: evidence,
            attempts: [
                "Scanned Google Maps saved-list metadata/HTML for /maps/place, /maps/search, and /maps?cid links",
                "Kept this as a source clue instead of inventing places from a private or short-link shell"
            ],
            missingFields: ["Public list entries", "Verified place name", "Verified address", "Verified coordinates"],
            nextBestClue: metadata.publicListAnalysis?.notice ?? "Make the Google Maps list public/shared-readable, share an individual place, or share a screenshot/copied list text."
        )
        return PendingReviewCandidate(
            candidateName: listTitle,
            address: "",
            category: "attraction",
            sourceURL: sourceURLString,
            sourceText: evidenceText.isEmpty ? nil : evidenceText,
            evidence: diagnostic.found + diagnostic.attempts + ["Next best clue: \(diagnostic.nextBestClue)"],
            confidence: 0,
            missingInfo: diagnostic.missingFields,
            savedAt: Date(),
            evidenceDiagnostic: diagnostic,
            isSourceOnly: true,
            reviewState: "google_maps_list_source_only"
        )
    }

    private func googleMapsListTitle(sharedTitle: String, metadataTitle: String?) -> String {
        let rawTitle = [sharedTitle, metadataTitle]
            .map { $0?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            .first(where: { !$0.isEmpty }) ?? "Google Maps saved list"
        let cleaned = rawTitle
            .replacingOccurrences(of: " - Google Maps", with: "")
            .replacingOccurrences(of: "| Google Maps", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Google Maps saved list" : cleaned
    }

    private func recognizedTextLines(from imageData: Data) async -> [String] {
        (try? await SavvyAsyncTimeout.runDetached(
            nanoseconds: Self.sharedImageLoadTimeoutNanoseconds,
            priority: .userInitiated
        ) {
            Self.performOfflineOCR(imageData: imageData)
        }) ?? []
    }

    private nonisolated static func performOfflineOCR(
        imageData: Data,
        maxPixelSize: CGFloat = 2_048
    ) -> [String] {
        guard let cgImage = downsampledCGImage(from: imageData, maxPixelSize: maxPixelSize) else {
            return []
        }

        return SocialMovieAnalysis.recognize(cgImage) ?? []
    }

    private nonisolated static func downsampledCGImage(from imageData: Data, maxPixelSize: CGFloat = 1_024) -> CGImage? {
        let sourceOptions = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, sourceOptions) else {
            return nil
        }

        let downsampleOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions)
    }

    private func screenshotPromptCandidates(
        from imageData: Data,
        sharedTitle: String,
        sharedText: String
    ) async -> [PendingReviewCandidate]? {
        guard let snapshot = shareOwnerSnapshot,
              let credential = try? snapshot.validatedAnalysisCredential(
                cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
                credential: ShareAnalysisKeychain.read()
              ) else {
            return nil
        }

        let caption = [sharedTitle, sharedText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let locale = shareLanguage.rawValue

        guard let plan = await ShareScreenshotCaptureHelper.capturePlan(
            imageData: imageData,
            caption: caption.isEmpty ? nil : caption,
            credential: credential,
            locale: locale
        ) else {
            return nil
        }

        guard shareSessionStillMatches(requireAnalysisCredential: false) else {
            return nil
        }

        screenshotPromptPlan = plan
        var extrasMap: [Int: SharePlanPlaceExtras] = [:]
        var candidates: [PendingReviewCandidate] = []

        for (index, place) in plan.places.enumerated() {
            let trimmedName = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { continue }
            let trimmedAddress = place.address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedCity = place.city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedAddress = trimmedAddress.isEmpty ? trimmedCity : trimmedAddress
            let dishes = (place.mustOrderDishes ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let scheduledTime = place.scheduledTimeText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = place.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let category = ShareScreenshotCaptureHelper.normalizedSavvyCategory(from: place.category)
            let confidence = ShareScreenshotCaptureHelper.confidenceScore(from: place.confidence)

            var evidence: [String] = [
                "Input: shared screenshot (Gemini Vision)",
                "Plan intent: \(plan.intent)",
                "Plan headline: \(plan.headline)"
            ]
            if !resolvedAddress.isEmpty {
                evidence.append("Location clue: \(resolvedAddress)")
            }
            if !dishes.isEmpty {
                evidence.append("Must-order dishes: \(dishes.joined(separator: ", "))")
            }
            if let scheduledTime, !scheduledTime.isEmpty {
                evidence.append("Scheduled time: \(scheduledTime)")
            }
            if let partySize = place.partySize, partySize > 0 {
                evidence.append("Party size: \(partySize)")
            }
            if let note, !note.isEmpty {
                evidence.append("Note: \(note)")
            }

            let sourceSummary = [
                plan.headline,
                scheduledTime.flatMap { $0.isEmpty ? nil : $0 },
                note.flatMap { $0.isEmpty ? nil : $0 },
                caption.isEmpty ? nil : caption
            ]
            .compactMap { $0 }
            .joined(separator: "\n")

            let missing: [String] = resolvedAddress.isEmpty
                ? ["Confirm exact address / coordinates before saving as a Map Stamp"]
                : ["User confirmation before saving as Map Stamp"]

            let candidate = PendingReviewCandidate(
                ownerSubject: shareOwnerSubject,
                candidateName: trimmedName,
                address: resolvedAddress,
                category: category,
                sourceURL: nil,
                sourceText: sourceSummary.isEmpty ? nil : sourceSummary,
                evidence: evidence,
                confidence: confidence,
                missingInfo: missing,
                savedAt: Date(),
                isSourceOnly: false,
                reviewState: "screenshot_prompt_candidate"
            )
            extrasMap[candidates.count] = SharePlanPlaceExtras(
                mustOrderDishes: dishes,
                scheduledTimeText: scheduledTime,
                partySize: place.partySize,
                note: note,
                city: trimmedCity.isEmpty ? nil : trimmedCity,
                confidenceLabel: place.confidence
            )
            candidates.append(candidate)
            _ = index
        }

        planPlaceExtrasByIndex = extrasMap
        return candidates.isEmpty ? nil : candidates
    }

    private func sharedImageReviewCandidates(
        from imageData: Data,
        sharedTitle: String,
        sharedText: String
    ) async -> [PendingReviewCandidate] {
        let ocrLines = Array(await recognizedTextLines(from: imageData).prefix(sharedImageOCRLineLimit))
        guard !ocrLines.isEmpty else { return [] }
        if let screenshotFacts = ShareQuickFactsPresenter.screenshotQuickFacts(fromOCRLines: ocrLines) {
            responseQuickFacts = screenshotFacts
        }

        let ocrText = ocrLines.joined(separator: "\n")
        let evidenceText = [sharedTitle, sharedText, "Shared screenshot OCR:", ocrText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        // Do not feed social controls through the free-form caption
        // parser when the user shared only an image.
        if sharedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           sharedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let matches = SocialOCRCandidateHeuristics.editableVisualCandidates(from: ocrLines)
            guard !matches.isEmpty else {
                return [sharedImageSourceOnlyReviewCandidate(ocrText: ocrText, evidenceText: evidenceText)]
            }
            return matches.map { visualReviewCandidate($0) }
        }

        let parser = SocialPlaceParser()
        let analysis = parser.analyze(
            evidence: SocialPlaceSourceEvidence(
                sourceURL: "",
                resolvedURL: nil,
                sharedTitle: sharedTitle,
                sharedText: sharedText,
                metadataTitle: nil,
                metadataDescription: nil,
                ocrLines: ocrLines
            )
        )

        let candidates = analysis.placesFound.map { draft in
            var candidate = pendingReviewCandidate(
                from: draft,
                sourceURLString: "",
                sourceText: evidenceText,
                ocrLines: ocrLines
            )
            candidate.sourceURL = nil
            candidate.evidence = appendUniqueEvidence(
                candidate.evidence,
                [
                    "Input: shared screenshot",
                    "OCR text: \(String(ocrText.prefix(300)))"
                ]
            )
            return candidate
        }
        if !candidates.isEmpty {
            return rankedSocialAnalysisCandidates(candidates.map(markAsSocialAnalysisCandidate))
        }

        if let ocrCandidate = sharedImageOCRCandidate(from: ocrLines, evidenceText: evidenceText) {
            return [ocrCandidate]
        }

        if analysis.isPlaceBearing {
            var candidate = placeBearingSourceReviewCandidate(
                from: analysis,
                sourceURLString: "",
                evidenceText: evidenceText
            )
            candidate.sourceURL = nil
            candidate.evidence = appendUniqueEvidence(candidate.evidence, ["Input: shared screenshot"])
            return [candidate]
        }

        return [sharedImageSourceOnlyReviewCandidate(ocrText: ocrText, evidenceText: evidenceText)]
    }

    private func sharedImageOCRCandidate(
        from ocrLines: [String],
        evidenceText: String
    ) -> PendingReviewCandidate? {
        guard let result = SocialOCRCandidateHeuristics.candidate(from: ocrLines) else { return nil }
        let ocrText = ocrLines.joined(separator: "\n")
        let tier: SocialPlaceEvidenceTier = .weakCandidate
        var evidence = [
            "Input: shared screenshot",
            "Evidence tier: \(tier.rawValue)",
            "OCR-derived candidate: \(result.name)",
            "OCR text: \(String(ocrText.prefix(300)))"
        ]
        if !result.supportingLines.isEmpty {
            evidence.append("OCR supporting lines: \(result.supportingLines.joined(separator: " | "))")
        }

        return PendingReviewCandidate(
            candidateName: result.name,
            address: "",
            category: fallbackCategory(from: "\(result.name)\n\(evidenceText)"),
            sourceURL: nil,
            sourceText: evidenceText.isEmpty ? nil : evidenceText,
            evidence: evidence,
            confidence: result.confidence,
            missingInfo: SocialPlaceEvidenceScorer.missingInfo(
                tier: tier,
                hasAddress: false,
                source: "OCR-derived screenshot candidate; verify venue identity"
            ),
            savedAt: Date()
        )
    }

    private func sharedImageSourceOnlyReviewCandidate(
        ocrText: String,
        evidenceText: String
    ) -> PendingReviewCandidate {
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: appendUniqueEvidence(
                ["Input: shared screenshot"],
                ocrText.isEmpty ? [] : ["OCR text: \(String(ocrText.prefix(300)))"]
            ),
            attempts: [
                "Read the shared screenshot with on-device OCR",
                "Checked OCR text for explicit place names",
                "Kept this as a source-only clue instead of inventing a place"
            ],
            missingFields: ["Verified place name", "Verified address", "Verified coordinates"],
            nextBestClue: "Share a clearer screenshot, caption, or map link before saving as a Map Stamp."
        )
        return PendingReviewCandidate(
            candidateName: "Screenshot clue",
            address: "",
            category: fallbackCategory(from: ocrText),
            sourceURL: nil,
            sourceText: evidenceText.isEmpty ? nil : evidenceText,
            evidence: diagnostic.found + diagnostic.attempts + ["Next best clue: \(diagnostic.nextBestClue)"],
            confidence: 0,
            missingInfo: diagnostic.missingFields,
            savedAt: Date(),
            evidenceDiagnostic: diagnostic,
            isSourceOnly: true
        )
    }

    private func placeBearingSourceReviewCandidate(
        from analysis: SocialPlaceAgentAnalysis,
        sourceURLString: String,
        evidenceText: String
    ) -> PendingReviewCandidate {
        let searchQueries = sourceRecoverySearchQueries(sourceURLString: sourceURLString, evidenceText: evidenceText, analysis: analysis)
        var found = ["Source URL: \(sourceURLString)", "Source intent: \(analysis.sourceIntent.rawValue)"]
        if let reason = analysis.placeBearingReason {
            found.append("Place-bearing source: \(reason)")
        }
        if let topic = analysis.topic {
            found.append("Topic clue: \(topic)")
        }
        found.append(contentsOf: analysis.regionClues.map { "Region clue: \($0)" })
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: appendUniqueEvidence([], found),
            attempts: [
                "Checked public metadata/caption text for explicit place names",
                "Classified the source as place-bearing even though no exact venue was verified",
                "Kept this in Review instead of inventing a map pin",
                "Prepared public source-recovery search queries",
                "Did not use logged-in Instagram scraping"
            ],
            missingFields: appendUniqueEvidence([], [
                exactVenueMissingField(for: analysis.sourceIntent),
                "Verified address",
                "Verified coordinates"
            ]),
            nextBestClue: "Run source recovery search or add the exact place name/map link before saving as a Map Stamp.",
            suggestedSearchQueries: searchQueries.isEmpty ? nil : searchQueries
        )
        let candidateName = unresolvedPlaceCandidateName(from: searchQueries, analysis: analysis)
        let displayDiagnostic = candidateName.map {
            unresolvedPlaceDiagnostic(from: diagnostic, candidateName: $0)
        } ?? diagnostic
        return PendingReviewCandidate(
            candidateName: candidateName ?? placeBearingCandidateName(from: analysis),
            address: "",
            category: category(for: analysis.sourceIntent),
            sourceURL: sourceURLString,
            sourceText: evidenceText.isEmpty ? nil : evidenceText,
            evidence: displayDiagnostic.found + displayDiagnostic.attempts + diagnosticSearchEvidence(displayDiagnostic) + ["Next best clue: \(displayDiagnostic.nextBestClue)"],
            confidence: confidence(for: analysis.sourceIntent),
            missingInfo: displayDiagnostic.missingFields,
            savedAt: Date(),
            evidenceDiagnostic: displayDiagnostic,
            reviewState: candidateName == nil ? "place_bearing_source" : "unresolved_place_candidate"
        )
    }

    private func sourceOnlyReviewCandidate(sourceURLString: String, evidenceText: String) -> PendingReviewCandidate {
        let searchQueries = sourceRecoverySearchQueries(sourceURLString: sourceURLString, evidenceText: evidenceText)
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: ["Source URL: \(sourceURLString)"],
            attempts: [
                "Checked public metadata/caption text for explicit place names",
                "Checked social handles without treating creator handles as places",
                "Prepared public web search fallback queries for source-only recovery",
                "Did not use logged-in Instagram scraping"
            ],
            missingFields: ["Verified place name", "Verified address", "Verified coordinates"],
            nextBestClue: "Run the suggested public searches, or share a caption, screenshot/OCR frame, map link, or visible venue handle.",
            suggestedSearchQueries: searchQueries.isEmpty ? nil : searchQueries
        )
        let sourcePlatform = SocialShareTextNormalizer.platform(forURLString: sourceURLString)
        if sourcePlatform != .meituan,
           sourcePlatform != .taobaoInstantCommerce,
           !SocialShareTextNormalizer.isGenericTaobaoProductURL(sourceURLString),
           let candidateName = unresolvedPlaceCandidateName(from: searchQueries) {
            let upgradedDiagnostic = unresolvedPlaceDiagnostic(from: diagnostic, candidateName: candidateName)
            return PendingReviewCandidate(
                candidateName: candidateName,
                address: "",
                category: "attraction",
                sourceURL: sourceURLString,
                sourceText: evidenceText.isEmpty ? nil : evidenceText,
                evidence: upgradedDiagnostic.found + upgradedDiagnostic.attempts + diagnosticSearchEvidence(upgradedDiagnostic) + ["Next best clue: \(upgradedDiagnostic.nextBestClue)"],
                confidence: 0.32,
                missingInfo: upgradedDiagnostic.missingFields,
                savedAt: Date(),
                evidenceDiagnostic: upgradedDiagnostic,
                reviewState: "unresolved_place_candidate"
            )
        }
        return PendingReviewCandidate(
            candidateName: sourceOnlyDisplayName(for: sourceURLString),
            address: "",
            category: "attraction",
            sourceURL: sourceURLString,
            sourceText: evidenceText.isEmpty ? nil : evidenceText,
            evidence: diagnostic.found + diagnostic.attempts + diagnosticSearchEvidence(diagnostic) + ["Next best clue: \(diagnostic.nextBestClue)"],
            confidence: 0,
            missingInfo: diagnostic.missingFields,
            savedAt: Date(),
            evidenceDiagnostic: diagnostic,
            isSourceOnly: true
        )
    }

    private func diagnosticSearchEvidence(_ diagnostic: SocialPlaceEvidenceDiagnostic) -> [String] {
        (diagnostic.suggestedSearchQueries ?? []).map { "Suggested public search: \($0)" }
    }

    private func sourceOnlyDisplayName(for sourceURLString: String) -> String {
        guard let url = URL(string: sourceURLString) else { return "Social link" }
        let path = url.path.lowercased()
        let host = url.host?.lowercased() ?? ""
        if path.contains("/reel/") || path.contains("/reels/") { return "Instagram reel" }
        if host.contains("instagram") { return "Instagram link" }
        if host == "xhslink.com" || host.hasSuffix(".xiaohongshu.com") || host == "xiaohongshu.com" { return "Xiaohongshu link" }
        if host.hasSuffix(".douyin.com") || host == "douyin.com" || host.hasSuffix(".iesdouyin.com") || host == "iesdouyin.com" { return "Douyin link" }
        if host == "dpurl.cn" || host.hasSuffix(".dianping.com") || host == "dianping.com" { return "Dianping link" }
        if host.hasSuffix(".meituan.com") || host == "meituan.com" { return "Meituan link" }
        if host.hasSuffix(".ele.me") || host == "ele.me" { return "Taobao Instant Commerce link" }
        if SocialShareTextNormalizer.isGenericTaobaoProductURL(sourceURLString) { return "Taobao product link" }
        return "Social link"
    }

    private func unresolvedPlaceDiagnostic(
        from diagnostic: SocialPlaceEvidenceDiagnostic,
        candidateName: String
    ) -> SocialPlaceEvidenceDiagnostic {
        var upgraded = diagnostic
        upgraded.found = appendUniqueEvidence(upgraded.found, ["Candidate place name: \(candidateName)"])
        upgraded.attempts = appendUniqueEvidence(upgraded.attempts, ["Promoted source clue to unresolved place candidate instead of showing the source as the title"])
        upgraded.missingFields = appendUniqueEvidence(
            upgraded.missingFields.filter { missing in
                let lowered = missing.lowercased()
                return !lowered.contains("place name") &&
                    !lowered.contains("exact restaurant name") &&
                    !lowered.contains("exact venue")
            },
            ["Verified address", "Verified coordinates"]
        )
        upgraded.nextBestClue = "Confirm the address or Google Places match before saving this as a Map Stamp."
        return upgraded
    }

    private func unresolvedPlaceCandidateName(
        from searchQueries: [String],
        analysis: SocialPlaceAgentAnalysis? = nil
    ) -> String? {
        let analysisHints = analysis.map { current in
            ([current.topic].compactMap { $0 } + current.recoveryHints
                .filter { $0.label != "region" && $0.label != "category" }
                .map(\.queryFragment))
        } ?? []

        for rawValue in analysisHints + searchQueries {
            guard let candidate = unresolvedPlaceCandidateName(fromRawSearchText: rawValue) else { continue }
            return candidate
        }
        return nil
    }

    private func unresolvedPlaceCandidateName(fromRawSearchText rawValue: String) -> String? {
        var candidate = cleanHTMLText(rawValue)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"site:\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\bD[A-Za-z0-9_-]{6,}\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\binstagram\s+reel\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:restaurant|venue|place|address|cafe|coffee|hotel|map)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'“”"))

        if candidate.range(of: #"[\u4e00-\u9fff]"#, options: .regularExpression) != nil {
            for marker in [" 台北", " 臺北", " Taipei", " Taiwan", " 士林站", " Shilin Station"] {
                if let range = candidate.range(of: marker, options: [.caseInsensitive]) {
                    candidate = String(candidate[..<range.lowerBound])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        candidate = candidate
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.。!！?？,，\"'“”"))

        guard candidate.count >= 2, candidate.count <= 80 else { return nil }
        let hasCJK = candidate.range(of: #"[\u4e00-\u9fff]"#, options: .regularExpression) != nil
        if !hasCJK && candidate.count <= 3 { return nil }
        guard isUsablePlaceName(candidate) else { return nil }
        guard !looksLikeMarketingLine(candidate) else { return nil }

        let lowered = candidate.lowercased()
        if ["la", "oc", "nyc", "sf", "taipei", "tokyo"].contains(lowered) { return nil }
        if ["士林", "西門", "大安", "信義", "萬華", "中山", "松山", "內湖", "板橋", "新莊", "蘆洲", "台北", "臺北"].contains(candidate) {
            return nil
        }
        let genericValues = [
            "instagram",
            "social link",
            "restaurant recommendation",
            "restaurants in",
            "restaurant in",
            "coffee shops in",
            "coffee shop in",
            "cafes in",
            "cafe in",
            "where to eat",
            "favorite restaurants",
            "best restaurants",
            "top restaurants",
            "hidden gems",
            "coffee shop clue",
            "place clue",
            "source clue"
        ]
        if genericValues.contains(where: { lowered.contains($0) }) { return nil }
        if lowered.range(of: #"^(favorite|favourite|best|top|must-try|must try|iconic)\b"#, options: .regularExpression) != nil {
            return nil
        }
        return candidate
    }

    private func sourceRecoverySearchQueries(
        sourceURLString: String,
        evidenceText: String,
        analysis: SocialPlaceAgentAnalysis? = nil
    ) -> [String] {
        var queries: [String] = []
        let url = URL(string: sourceURLString)
        let host = url?.host?.lowercased() ?? ""
        let cleanedEvidence = cleanHTMLText(evidenceText)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let analysis, analysis.isPlaceBearing {
            let keyword = searchKeyword(for: analysis.sourceIntent)
            let region = primaryRegion(from: analysis.regionClues)
            let phrase = meaningfulPlacePhrase(from: evidenceText)
            if let reelID = instagramReelID(in: url) {
                if let region {
                    queries.append("\"\(reelID)\" \(keyword) \(region)")
                }
                if let phrase {
                    queries.append("\"\(reelID)\" \"\(phrase)\"")
                }
                if let topic = analysis.topic {
                    queries.append("\"\(reelID)\" \"\(topic)\"")
                }
                queries.append("site:instagram.com/reel/\(reelID) \(keyword)")
            } else if let url, !host.isEmpty {
                queries.append("\(host) \(url.lastPathComponent) \(keyword)")
            }
            if let region, let phrase {
                queries.append("\"\(phrase)\" \(region) \(keyword)")
            }
            if let canonicalURL = canonicalSearchURL(from: url) {
                queries.append("\"\(canonicalURL)\"")
            }
            return Array(appendUniqueEvidence([], queries).prefix(4))
        }

        if let reelID = instagramReelID(in: url) {
            queries.append("instagram reel \(reelID) place")
            queries.append("\(reelID) restaurant venue")
        } else if let url, !host.isEmpty {
            queries.append("\(host) \(url.lastPathComponent) place")
        }

        if let handle = firstSocialHandle(in: evidenceText) {
            queries.append("@\(handle) address")
        }

        if !cleanedEvidence.isEmpty {
            queries.append("\"\(String(cleanedEvidence.prefix(80)))\" place")
        }

        if let canonicalURL = canonicalSearchURL(from: url) {
            queries.append("\"\(canonicalURL)\"")
        }

        return Array(appendUniqueEvidence([], queries).prefix(4))
    }

    private func placeBearingCandidateName(from analysis: SocialPlaceAgentAnalysis) -> String {
        let region = primaryRegion(from: analysis.regionClues)
        switch analysis.sourceIntent {
        case .restaurantRecommendation:
            return region.map { "\($0) restaurant recommendation clue" } ?? "Restaurant recommendation clue"
        case .cafeRecommendation:
            return region.map { "\($0) coffee shop clue" } ?? "Coffee shop clue"
        case .stayRecommendation:
            return region.map { "\($0) stay recommendation clue" } ?? "Stay recommendation clue"
        case .travelRecommendation:
            return region.map { "\($0) travel place clue" } ?? "Travel place clue"
        case .multiPlaceList:
            return analysis.topic ?? "Place list clue"
        case .singleVenuePost:
            return "Venue clue"
        case .unknownPlaceBearing:
            return region.map { "\($0) place clue" } ?? "Place clue"
        case .nonPlace, .creatorOnly:
            return "Social link"
        }
    }

    private func category(for intent: SocialPlaceSourceIntent) -> String {
        switch intent {
        case .restaurantRecommendation:
            return "food"
        case .cafeRecommendation:
            return "cafe"
        case .stayRecommendation:
            return "stay"
        case .travelRecommendation, .multiPlaceList, .singleVenuePost, .unknownPlaceBearing, .nonPlace, .creatorOnly:
            return "attraction"
        }
    }

    private func confidence(for intent: SocialPlaceSourceIntent) -> Double {
        switch intent {
        case .restaurantRecommendation, .cafeRecommendation, .stayRecommendation, .travelRecommendation:
            return 0.35
        case .multiPlaceList, .singleVenuePost:
            return 0.4
        case .unknownPlaceBearing:
            return 0.25
        case .nonPlace, .creatorOnly:
            return 0
        }
    }

    private func exactVenueMissingField(for intent: SocialPlaceSourceIntent) -> String {
        switch intent {
        case .restaurantRecommendation:
            return "Exact restaurant name"
        case .cafeRecommendation:
            return "Exact cafe name"
        case .stayRecommendation:
            return "Exact hotel/stay name"
        default:
            return "Exact place name"
        }
    }

    private func searchKeyword(for intent: SocialPlaceSourceIntent) -> String {
        switch intent {
        case .restaurantRecommendation:
            return "restaurant"
        case .cafeRecommendation:
            return "cafe"
        case .stayRecommendation:
            return "hotel resort"
        case .travelRecommendation, .multiPlaceList, .singleVenuePost, .unknownPlaceBearing, .nonPlace, .creatorOnly:
            return "place"
        }
    }

    private func primaryRegion(from regionClues: [String]) -> String? {
        guard let clue = regionClues.first else { return nil }
        let lowered = clue.lowercased()
        if lowered == "losangeles" || lowered == "la" || lowered == "lacoffee" { return "LA" }
        if lowered == "orangecounty" || lowered == "oc" || lowered == "ocfood" { return "Orange County" }
        if lowered == "newyork" { return "New York" }
        return clue
    }

    private func meaningfulPlacePhrase(from evidenceText: String) -> String? {
        let patterns = [
            #"(?i)\b((?:favorite|favourite|best|top|must-try|must try|iconic|hidden gems?|where to eat)[^.\n\r]{0,90})"#,
            #"(?i)\b((?:restaurants?|cafes?|coffee shops?|hotels?|resorts?|things to do|places to visit)\s+in\s+(?:LA|Los Angeles|OC|Orange County|Tokyo|Taipei|Seoul|Paris|London|New York|[A-Z][A-Za-z .'-]{2,60}))\b"#,
            #"((?:士林|西門|大安|信義|萬華|中山|松山|內湖|板橋|新莊|蘆洲)[^\n\r]{0,60}(?:壽喜燒|寿喜烧|漢堡排|日本料理|日式料理|餐廳|餐厅|美食))"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(evidenceText.startIndex..<evidenceText.endIndex, in: evidenceText)
            guard let match = regex.firstMatch(in: evidenceText, range: range),
                  match.numberOfRanges > 1,
                  let captureRange = Range(match.range(at: 1), in: evidenceText) else { continue }
            let cleaned = cleanHTMLText(String(evidenceText[captureRange]))
                .replacingOccurrences(of: #"[📍👣🗺]+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.。!！?？,，\"'“”"))
            if cleaned.count >= 8, cleaned.count <= 120 {
                return cleaned
            }
        }
        return nil
    }

    private func instagramReelID(in url: URL?) -> String? {
        guard let url,
              url.host?.lowercased().contains("instagram") == true else { return nil }
        let components = url.pathComponents
        guard let markerIndex = components.firstIndex(where: { $0.lowercased() == "reel" || $0.lowercased() == "reels" }),
              components.indices.contains(markerIndex + 1) else { return nil }
        let id = components[markerIndex + 1].trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return id.isEmpty ? nil : id
    }

    private func canonicalSearchURL(from url: URL?) -> String? {
        guard let url else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        components?.fragment = nil
        let value = components?.url?.absoluteString ?? url.absoluteString
        return value.isEmpty ? nil : value
    }

    private func pendingReviewCandidate(
        from draft: SocialPlaceCandidateDraft,
        sourceURLString: String,
        sourceText: String,
        ocrLines: [String]
    ) -> PendingReviewCandidate {
        let combinedSourceText = [sourceText, ocrLines.joined(separator: "\n")]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return PendingReviewCandidate(
            candidateName: draft.displayName,
            address: draft.locationClues.first ?? "",
            category: draft.category,
            sourceURL: sourceURLString,
            sourceText: combinedSourceText.isEmpty ? nil : combinedSourceText,
            evidence: evidenceStrings(from: draft, sourceURLString: sourceURLString),
            confidence: draft.confidence,
            missingInfo: draft.missingInfo,
            savedAt: Date()
        )
    }

    private func evidenceStrings(from draft: SocialPlaceCandidateDraft, sourceURLString: String) -> [String] {
        var values = sourceURLString.isEmpty ? [] : ["Source URL: \(sourceURLString)"]
        values.append(contentsOf: draft.evidenceChips)
        values.append(contentsOf: draft.evidence.compactMap { atom in
            atom.line.contains("Resolved public profile") ? atom.line : nil
        })
        if !draft.locationClues.isEmpty {
            values.append(contentsOf: draft.locationClues.map { "Location clue: \($0)" })
        }
        if !draft.venueHandles.isEmpty {
            values.append(contentsOf: draft.venueHandles.map { "Venue handle: @\($0)" })
        }
        if !draft.creatorHandles.isEmpty {
            values.append(contentsOf: draft.creatorHandles.map { "Creator handle: @\($0)" })
        }
        if !draft.bookingLinks.isEmpty {
            values.append(contentsOf: draft.bookingLinks.map { "Booking link: \($0)" })
        }
        return appendUniqueEvidence([], values)
    }

    private func rankedSocialAnalysisCandidates(_ candidates: [PendingReviewCandidate]) -> [PendingReviewCandidate] {
        var seenKeys = Set<String>()
        return candidates
            .sorted { lhs, rhs in
                socialAnalysisScore(lhs) > socialAnalysisScore(rhs)
            }
            .filter { candidate in
                let key = "\(SocialPlaceParser.canonicalPlaceName(candidate.candidateName))|\(SocialPlaceParser.canonicalPlaceName(candidate.address))"
                guard !seenKeys.contains(key) else { return false }
                seenKeys.insert(key)
                return true
            }
    }

    private func socialAnalysisScore(_ candidate: PendingReviewCandidate) -> Double {
        var score = candidate.confidence
        let evidence = candidate.evidence.joined(separator: " ").lowercased()
        if !candidate.address.isEmpty { score += 0.18 }
        if evidence.contains("ocr-derived candidate") { score += 0.08 }
        if evidence.contains("named place") || evidence.contains("named venue") || evidence.contains("place line") || evidence.contains("venue name") { score += 0.16 }
        if evidence.contains("venue handle") { score += 0.08 }
        if evidence.contains("resolved public profile") { score += 0.12 }
        if evidence.contains("instagram handle") || evidence.contains("social handle") { score += 0.04 }
        if SocialPlaceEvidenceScorer.isRejectedTitle(candidate.candidateName) { score -= 1.0 }
        return score
    }

    private func markAsSocialAnalysisCandidate(_ candidate: PendingReviewCandidate) -> PendingReviewCandidate {
        var analyzed = candidate
        analyzed.evidence = appendUniqueEvidence(
            analyzed.evidence,
            ["Analysis pipeline: collected metadata/caption/OCR anchors, scored candidate evidence, and kept unresolved fields for review"]
        )
        return analyzed
    }

    private func appendUniqueEvidence(_ values: [String], _ newValues: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values + newValues {
            guard !value.isEmpty, !seen.contains(value) else { continue }
            seen.insert(value)
            result.append(value)
        }
        return result
    }

    private func looksLikeMarketingLine(_ value: String) -> Bool {
        SocialPlaceEvidenceScorer.looksLikeMarketingLine(value)
    }

    private func publicMetadataEvidence(from metadata: ShareMetadata, sharedTitle: String, sharedText: String) -> String {
        [sharedTitle, sharedText, metadata.title, metadata.description]
            .compactMap { $0 }
            .map(cleanHTMLText)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private func firstSocialHandle(in content: String) -> String? {
        let ignoredHandles: Set<String> = [
            "instagram", "reels", "reel", "explore", "threads", "tiktok", "xiaohongshu", "save"
        ]
        guard let regex = try? NSRegularExpression(pattern: #"@([A-Za-z0-9._]{3,30})"#) else { return nil }
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        let matches = regex.matches(in: content, range: range)

        for match in matches {
            guard match.numberOfRanges > 1,
                  let handleRange = Range(match.range(at: 1), in: content) else { continue }
            let handle = String(content[handleRange]).lowercased()
            guard !ignoredHandles.contains(handle),
                  !handle.contains("instagram"),
                  handle.range(of: #"\d{5,}"#, options: .regularExpression) == nil else {
                continue
            }
            return handle
        }
        return nil
    }

    private func cleanPlaceName(_ value: String) -> String {
        SocialPlaceEvidenceScorer.cleanCandidateName(value)
            .replacingOccurrences(of: #"\s*\(@[A-Za-z0-9._]{3,30}\)\s*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+@[A-Za-z0-9._]{3,30}\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .,:;!。！"))
    }

    private func isUsablePlaceName(_ value: String) -> Bool {
        SocialPlaceEvidenceScorer.isUsableCandidateName(value)
    }

    private func hasMeaningfulPlaceContext(_ content: String, sourceURLString: String) -> Bool {
        guard let url = URL(string: sourceURLString),
              isSocialURL(url) else {
            return true
        }

        let withoutURLs = content
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\b[a-z0-9.-]+\.(com|net|cn|link)\S*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let hasCityOrAddress = withoutURLs.range(of: #"(北京|上海|广州|深圳|成都|杭州|Tokyo|Beijing|Shanghai|Los Angeles|New York|San Francisco|\d{1,5}\s+\S+)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let hasEnoughText = withoutURLs.count >= 8
        return hasCityOrAddress || hasEnoughText
    }

    private func validateAIPlace(_ place: ParsedPlace, against content: String, sourceURLString: String) throws {
        let combinedPlace = "\(place.name) \(place.address)".lowercased()
        let source = content.lowercased()
        let conflicts = [
            ("北京", "beijing", "上海", "shanghai"),
            ("上海", "shanghai", "北京", "beijing")
        ]

        for (sourceChinese, sourceEnglish, wrongChinese, wrongEnglish) in conflicts {
            let sourceMentionsCity = source.contains(sourceChinese) || source.contains(sourceEnglish)
            let placeMentionsWrongCity = combinedPlace.contains(wrongChinese) || combinedPlace.contains(wrongEnglish)
            if sourceMentionsCity && placeMentionsWrongCity {
                throw NSError(domain: "save", code: 7, userInfo: [NSLocalizedDescriptionKey: "The parsed place conflicts with the city in the post. Share the exact map link to avoid saving the wrong place."])
            }
        }

        if let url = URL(string: sourceURLString), isSocialURL(url), place.name == "Unknown Place" {
            throw NSError(domain: "save", code: 8, userInfo: [NSLocalizedDescriptionKey: "Savvy could not identify one exact place from this social post."])
        }
    }

    private func hasReliableCoordinates(_ place: ParsedPlace) -> Bool {
        guard let latitude = place.latitude,
              let longitude = place.longitude else {
            return false
        }
        return isValidCoordinate(latitude: latitude, longitude: longitude)
    }

    private func unplacedReviewCandidate(
        from place: ParsedPlace,
        sourceURLString: String,
        sourceText: String,
        latitude: Double,
        longitude: Double
    ) -> PendingReviewCandidate {
        PendingReviewCandidate(
            ownerSubject: shareOwnerSubject,
            candidateName: cleanPlaceName(place.name),
            address: place.address,
            category: selectedCategory,
            latitude: latitude,
            longitude: longitude,
            sourceURL: sourceURLString.isEmpty ? nil : sourceURLString,
            sourceText: sourceText.isEmpty ? nil : sourceText,
            evidence: [
                "Held in Review: Free: 50 places",
                sourceURLString.isEmpty ? nil : "Source URL: \(sourceURLString)",
                sourceText.isEmpty ? nil : String(sourceText.prefix(300)),
                place.googlePlaceId.map { "Google Place ID: \($0)" }
            ].compactMap { $0 },
            confidence: 0.9,
            missingInfo: [SAVEProAccessPolicy.unplacedInboxMarker],
            savedAt: Date(),
            googlePlaceId: place.googlePlaceId
        )
    }

    private func reviewCandidate(from place: ParsedPlace, sourceURLString: String, sourceText: String) -> PendingReviewCandidate? {
        let name = cleanPlaceName(place.name)
        guard isUsablePlaceName(name), name != "Unknown Place" else { return nil }

        let hasAddress = !place.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let tier = SocialPlaceEvidenceScorer.tier(hasAddress: hasAddress)
        var evidence = [
            "Source URL: \(sourceURLString)",
            "Evidence tier: \(tier.rawValue)",
            "AI extracted review candidate: \(name)",
            "No reliable coordinates in source; kept out of Map Stamp"
        ]
        if hasAddress {
            evidence.append("Location clue: \(place.address)")
        }
        if !sourceText.isEmpty {
            evidence.append(String(sourceText.prefix(300)))
        }

        return PendingReviewCandidate(
            candidateName: name,
            address: place.address,
            category: place.category,
            sourceURL: sourceURLString,
            sourceText: sourceText.isEmpty ? nil : sourceText,
            evidence: evidence,
            confidence: hasAddress ? 0.62 : 0.52,
            missingInfo: SocialPlaceEvidenceScorer.missingInfo(
                tier: tier,
                hasAddress: hasAddress,
                source: "Gemini extracted a likely place but did not provide verified coordinates"
            ),
            savedAt: Date()
        )
    }

    private func isSocialURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let domains = [
            "instagram.com", "threads.net", "threads.com", "x.com", "twitter.com",
            "tiktok.com", "youtube.com", "youtu.be", "xiaohongshu.com", "xhslink.com",
            "douyin.com", "iesdouyin.com", "dpurl.cn", "dianping.com",
            "meituan.com", "ele.me"
        ]
        return domains.contains { domain in
            host == domain || host.hasSuffix(".\(domain)")
        }
    }

    private func deterministicMapPlace(from content: String, title: String, text: String) -> ParsedPlace? {
        guard let url = URL(string: content),
              isMapURL(url),
              let coordinates = mapCoordinates(from: url) else {
            return nil
        }

        let name = bestMapName(from: url, title: title, text: text)
        guard !name.isEmpty else { return nil }

        let address = mapAddress(from: url, text: text)
        let category = fallbackCategory(from: [name, address, text].joined(separator: " "))

        return ParsedPlace(
            name: name,
            address: address,
            category: category,
            iconName: iconForCategory(category),
            latitude: coordinates.latitude,
            longitude: coordinates.longitude,
            dishes: [],
            priceRange: nil
        )
    }

    private func deterministicChinaMapReviewCandidate(
        from content: String,
        title: String,
        text: String
    ) -> PendingReviewCandidate? {
        guard let match = SharedChinaMapLinkParser.match(from: content) else { return nil }
        let providerName = match.provider == .amap ? "Amap" : "Baidu Maps"
        let hasAppleCompatibleCoordinates = match.coordinateSystem == .wgs84
        let coordinateEvidence = hasAppleCompatibleCoordinates
            ? "Verified \(providerName) coordinates (WGS84): \(match.latitude), \(match.longitude)"
            : "\(providerName) reference coordinates (\(match.coordinateSystem.rawValue)): \(match.latitude), \(match.longitude)"
        let evidence = appendUniqueEvidence([], [
            "Source URL: \(content)",
            "Direct \(providerName) map link: \(match.name)",
            match.address.isEmpty ? nil : "Address clue: \(match.address)",
            coordinateEvidence,
            hasAppleCompatibleCoordinates
                ? "Kept explicit WGS84 coordinates for user confirmation"
                : "Kept provider coordinates as reference evidence; Apple Maps confirmation is required before saving"
        ].compactMap { $0 })
        let missingFields = hasAppleCompatibleCoordinates
            ? ["User confirmation required"]
            : ["Apple Maps match", "WGS84 coordinates", "User confirmation required"]
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: evidence,
            attempts: ["Parsed the shared China map link with the same parser used by the Savvy app"],
            missingFields: missingFields,
            nextBestClue: hasAppleCompatibleCoordinates
                ? "Open Savvy Review and confirm this map match before saving it as a Map Stamp."
                : "Open Savvy Review and confirm the Apple Maps match before saving this as a Map Stamp."
        )
        let sourceText = [title, text]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let category = fallbackCategory(from: [match.name, match.address, sourceText].joined(separator: " "))

        return PendingReviewCandidate(
            candidateName: match.name,
            address: match.address,
            category: category,
            latitude: hasAppleCompatibleCoordinates ? match.latitude : nil,
            longitude: hasAppleCompatibleCoordinates ? match.longitude : nil,
            sourceURL: content,
            sourceText: sourceText.isEmpty ? nil : sourceText,
            evidence: evidence,
            confidence: 0.72,
            missingInfo: missingFields,
            savedAt: Date(),
            evidenceDiagnostic: diagnostic,
            reviewState: hasAppleCompatibleCoordinates ? "map_match_ready" : "review_candidate"
        )
    }

    private func deterministicMapReviewCandidate(from content: String, title: String, text: String) -> PendingReviewCandidate? {
        guard let url = URL(string: content), isMapURL(url), mapCoordinates(from: url) == nil else {
            return nil
        }

        let match = mapQueryPlaceMatch(from: url, title: title, text: text)
        let name = match.name
        guard !name.isEmpty else { return nil }
        let address = match.address
        let evidence = appendUniqueEvidence([], [
            "Source URL: \(content)",
            "Map share query: \(name)",
            address.isEmpty ? nil : "Address clue: \(address)",
            "Saved as a Review Candidate because this map share did not include verified coordinates"
        ].compactMap { $0 })
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: evidence,
            attempts: ["Parsed map q/search text without Gemini direct fallback"],
            missingFields: ["Verified coordinates", "User confirmation required"],
            nextBestClue: "Open Savvy Review to confirm the address or match Google Places before saving this as a Map Stamp."
        )
        let category = fallbackCategory(from: [name, address, text].joined(separator: " "))

        return PendingReviewCandidate(
            candidateName: name,
            address: address,
            category: category,
            sourceURL: content,
            sourceText: text.isEmpty ? nil : text,
            evidence: evidence,
            confidence: address.isEmpty ? 0.68 : 0.78,
            missingInfo: ["Verified coordinates", "User confirmation required"],
            savedAt: Date(),
            evidenceDiagnostic: diagnostic,
            reviewState: "map_query_ready"
        )
    }

    private func mapQueryPlaceMatch(from url: URL, title: String, text: String) -> (name: String, address: String) {
        let rawQuery = queryName(from: url.absoluteString)
        let query = cleanMapQuery(rawQuery)
        let titleName = cleanFallbackName(title)
        let textName = cleanFallbackName(text)
        let candidate = [query, titleName, textName]
            .map(cleanFallbackName)
            .first { !$0.isEmpty && !$0.hasPrefix("http://") && !$0.hasPrefix("https://") && !$0.contains("@") } ?? ""

        let parts = candidate
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = parts.first else { return (candidate, "") }
        return (first, parts.dropFirst().joined(separator: ", "))
    }

    private func cleanMapQuery(_ value: String) -> String {
        cleanFallbackName(value)
            .replacingOccurrences(of: #"\s*(?:美國|美国|United States|USA)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,，").union(.whitespacesAndNewlines))
    }

    private func isMapURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "maps.apple.com" { return true }
        if host == "maps.app.goo.gl" || host == "goo.gl" || host == "g.co" { return true }
        if host == "maps.google.com" { return true }
        return (host == "google.com" || host.hasSuffix(".google.com")) && url.path.lowercased().hasPrefix("/maps")
    }

    private func mapCoordinates(from url: URL) -> (latitude: Double, longitude: Double)? {
        let full = [url.path, url.query ?? "", url.fragment ?? ""].joined(separator: "?")

        if let match = full.firstMatch(of: #/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/#),
           let lat = Double(match.1),
           let lng = Double(match.2),
           isValidCoordinate(latitude: lat, longitude: lng) {
            return (lat, lng)
        }

        if let match = full.firstMatch(of: #/@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/#),
           let lat = Double(match.1),
           let lng = Double(match.2),
           isValidCoordinate(latitude: lat, longitude: lng) {
            return (lat, lng)
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        for key in ["ll", "sll", "center"] {
            if let value = components?.queryItems?.first(where: { $0.name == key })?.value,
               let coordinate = coordinatePair(from: value) {
                return coordinate
            }
        }

        if let q = components?.queryItems?.first(where: { $0.name == "q" })?.value,
           let coordinate = coordinatePair(from: q) {
            return coordinate
        }

        return nil
    }

    private func coordinatePair(from value: String) -> (latitude: Double, longitude: Double)? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: ",", maxSplits: 1).map { String($0) }
        guard parts.count == 2,
              let lat = Double(parts[0]),
              let lng = Double(parts[1]),
              isValidCoordinate(latitude: lat, longitude: lng) else {
            return nil
        }
        return (lat, lng)
    }

    private func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180 && !(latitude == 0 && longitude == 0)
    }

    private func bestMapName(from url: URL, title: String, text: String) -> String {
        for candidate in [cleanFallbackName(title), queryName(from: url.absoluteString), cleanFallbackName(text)] {
            let cleaned = cleanFallbackName(candidate)
            if !cleaned.isEmpty,
               !cleaned.hasPrefix("http://"),
               !cleaned.hasPrefix("https://"),
               !cleaned.contains("@") {
                return cleaned
            }
        }
        return ""
    }

    private func mapAddress(from url: URL, text: String) -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        for key in ["address", "daddr", "destination"] {
            if let value = components?.queryItems?.first(where: { $0.name == key })?.value,
               coordinatePair(from: value) == nil,
               !value.isEmpty {
                return value
            }
        }
        return fallbackAddress(from: text)
    }

    private func queryName(from content: String) -> String {
        guard let url = URL(string: content),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return ""
        }

        for key in ["q", "query", "search", "destination", "daddr"] {
            if let value = components.queryItems?.first(where: { $0.name == key })?.value, !value.isEmpty {
                return value
            }
        }

        let decodedPath = url.path.removingPercentEncoding ?? url.path
        for prefix in ["/maps/place/", "/maps/search/"] {
            if decodedPath.hasPrefix(prefix) {
                let value = decodedPath
                    .dropFirst(prefix.count)
                    .split(separator: "/")
                    .first
                    .map(String.init) ?? ""
                return value.replacingOccurrences(of: "+", with: " ")
            }
        }

        return decodedPath
            .replacingOccurrences(of: "+", with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func cleanFallbackName(_ value: String) -> String {
        value
            .replacingOccurrences(of: " - Google Maps", with: "")
            .replacingOccurrences(of: "| Google Maps", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fallbackAddress(from text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return lines.first(where: { line in
            line.range(of: #"\d+ .+"#, options: .regularExpression) != nil
        }) ?? ""
    }

    private func fallbackCategory(from content: String) -> String {
        let value = content.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        let stayCategoryPattern = #"\b(inn|guest ?house|ryokan|motel)\b|酒店|飯店|饭店|旅館|旅馆|旅店|旅宿|民宿|客棧|客栈|度假村|ホテル|ゲストハウス|료칸|호텔|리조트|모텔|여관|여인숙|게스트하우스"#
        if value.contains("cafe") || value.contains("coffee") || value.contains("tea") || value.contains("roastery") { return "cafe" }
        if value.contains("bar") || value.contains("cocktail") { return "bar" }
        if value.contains("hotel") || value.contains("stay") || value.contains("resort") || content.range(of: stayCategoryPattern, options: [.regularExpression, .caseInsensitive]) != nil { return "stay" }
        if value.contains("shop") || value.contains("store") { return "shopping" }
        if value.contains("bakery") || value.contains("restaurant") || value.contains("bistro") || value.contains("brunch") || value.contains("basque") || value.contains("food") || value.contains("dessert") || value.contains("cake") { return "food" }
        if content.range(of: #"晚餐|餐廳|餐厅|美食|咖啡|茶|酒吧|料理|餐|燒肉|烧肉|火鍋|火锅|牛舌|巴斯克|蛋糕|甜點|甜点"#, options: .regularExpression) != nil { return "food" }
        return "attraction"
    }

    private func userFacingParseError(from error: Error) -> String {
        let nsError = error as NSError
        if nsError.code == 429 {
            return shareText(
                english: "AI is busy right now. Try again in a minute.",
                traditionalChinese: "AI 目前忙碌中，請稍候再試。",
                simplifiedChinese: "AI 当前正忙，请稍后再试。",
                japanese: "AI が混み合っています。少し待ってからもう一度お試しください。",
                korean: "지금 AI 요청이 많아요. 잠시 후 다시 시도해 주세요."
            )
        }
        if nsError.code == 401 || nsError.code == 403 {
            return shareText(
                english: "AI access needs attention.",
                traditionalChinese: "AI 存取權限需要重新確認。",
                simplifiedChinese: "AI 访问权限需要重新确认。",
                japanese: "AI へのアクセス設定を確認してください。",
                korean: "AI 접근 권한을 확인해 주세요."
            )
        }
        return error.localizedDescription
    }

    private func geminiAPIKey() -> String? {
        SAVEProductionConfig.clientGeminiAPIKeyIfAllowed()
    }

    // MARK: - Save

    private func savePlace() {
        guard !isSaved else { return }
        if !shareSessionStillMatches() { return }
        guard let place = parsedPlace else { return }
        guard let latitude = place.latitude,
              let longitude = place.longitude,
              isValidCoordinate(latitude: latitude, longitude: longitude) else {
            if let candidate = reviewCandidate(
                from: place,
                sourceURLString: sharedURL.isEmpty ? sharedText : sharedURL,
                sourceText: sharedText
            ) {
                reviewCandidate = candidate
                parsedPlace = nil
                return
            }
            parseError = shareText(
                english: "Savvy needs reliable coordinates before saving a Map Stamp.",
                traditionalChinese: "儲存地圖章前，Savvy 需要可靠的地圖座標。",
                simplifiedChinese: "保存地图章前，Savvy 需要可靠的地图坐标。",
                japanese: "マップスタンプを保存するには正確な位置情報が必要です。",
                korean: "맵 스탬프를 저장하려면 정확한 좌표가 필요합니다."
            )
            return
        }

        if SaveShareExtensionPlaceDestination.resolve(
            cached: SavePlaceLimitHandoff.cachedDecision()
        ) == .unplacedInbox {
            let candidate = unplacedReviewCandidate(
                from: place,
                sourceURLString: sharedURL.isEmpty ? sharedText : sharedURL,
                sourceText: sharedText,
                latitude: latitude,
                longitude: longitude
            )
            saveReviewCandidates([candidate], markSavedPlaceLimitPaywall: true)
            return
        }

        let chinaFallbackMatch: SharedMapLinkMatch? = place.coordinateSystem == nil
            ? SharedChinaMapLinkParser.match(from: sharedURL.isEmpty ? sharedText : sharedURL)
            : nil
        let resolvedPlaceName = editablePlaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? place.name
            : editablePlaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = planQuickNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let enrichedSourceText: String? = {
            let parts = [sharedText, trimmedNote].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }()
        let pendingPlace = PendingSharedPlace(
            ownerSubject: shareOwnerSubject,
            googlePlaceId: place.googlePlaceId,
            name: resolvedPlaceName,
            address: place.address,
            category: selectedCategory,
            latitude: latitude,
            longitude: longitude,
            dishes: place.dishes,
            priceRange: place.priceRange,
            sourceURL: sharedURL.isEmpty ? nil : sharedURL,
            sourceText: enrichedSourceText,
            savedAt: Date(),
            coordinateSystem: place.coordinateSystem ?? chinaFallbackMatch?.coordinateSystem.rawValue,
            locationProvider: place.locationProvider ?? chinaFallbackMatch?.provider.rawValue,
            providerPlaceId: place.providerPlaceId ?? (chinaFallbackMatch?.id.isEmpty == false ? chinaFallbackMatch?.id : nil),
            providerMapUrl: place.providerMapUrl ?? (chinaFallbackMatch != nil && !sharedURL.isEmpty ? sharedURL : nil),
            visitStatus: planVisitIntent.rawValue
        )

        guard let fileURL = appGroupFileURL(named: SAVEProductionConfig.pendingPlacesFileName) else {
            parseError = shareText(
                english: "Shared app storage is unavailable",
                traditionalChinese: "暫時無法存取共用儲存空間",
                simplifiedChinese: "暂时无法访问共享存储空间",
                japanese: "共有アプリストレージを利用できません",
                korean: "공유 앱 저장소를 사용할 수 없습니다"
            )
            return
        }
        guard appendPendingItems([pendingPlace], to: fileURL, as: PendingSharedPlace.self) else { return }

        savedReviewCandidateCount = nil
        isSaved = true
        scheduleAutoDismiss()
    }

    private func saveReviewCandidates() {
        let candidates = reviewCandidates.isEmpty ? reviewCandidate.map { [$0] } ?? [] : reviewCandidates
        saveReviewCandidates(candidates)
    }

    private func saveReviewCandidates(
        _ candidates: [PendingReviewCandidate],
        sourceFallback: Bool = false,
        markSavedPlaceLimitPaywall: Bool = false
    ) {
        guard !isSaved else { return }
        bindShareSessionOwnerIfNeeded()
        guard shareSessionStillMatches(requireAnalysisCredential: !sourceFallback) else { return }
        guard !candidates.isEmpty else { return }
        guard let fileURL = appGroupFileURL(named: SAVEProductionConfig.pendingReviewCandidatesFileName) else {
            parseError = shareText(
                english: "Shared app storage is unavailable",
                traditionalChinese: "暫時無法存取共用儲存空間",
                simplifiedChinese: "暂时无法访问共享存储空间",
                japanese: "共有アプリストレージを利用できません",
                korean: "공유 앱 저장소를 사용할 수 없습니다"
            )
            return
        }

        guard let snapshot = shareOwnerSnapshot else { return }
        let stamped: [PendingReviewCandidate]
        do {
            stamped = try candidates.map { candidate in
                var next = candidate
                next.ownerSubject = try snapshot.ownerForNewItem(existingOwner: candidate.ownerSubject)
                return next
            }
        } catch {
            parseError = ShareAnalysisError.sessionChanged.errorDescription
            return
        }
        guard appendPendingItems(stamped, to: fileURL, as: PendingReviewCandidate.self) else { return }
        if markSavedPlaceLimitPaywall {
            SavePlaceLimitHandoff.markPaywallPending()
        }

        savedReviewCandidateCount = candidates.count
        isSaved = true
        scheduleAutoDismiss()
    }

    @discardableResult
    private func saveSourceOnlyMemory(_ source: String, reason: String) -> Bool {
        guard shareSessionStillMatches(requireAnalysisCredential: false) else { return false }
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SAVEProductionConfig.appGroupSuiteName) else {
            parseError = shareText(
                english: "Shared app storage is unavailable",
                traditionalChinese: "暫時無法存取共用儲存空間",
                simplifiedChinese: "暂时无法访问共享存储空间",
                japanese: "共有アプリストレージを利用できません",
                korean: "공유 앱 저장소를 사용할 수 없습니다"
            )
            return false
        }

        let fileURL = containerURL.appendingPathComponent("save-memory-records.json")
        let searchQueries = sourceRecoverySearchQueries(sourceURLString: source, evidenceText: sharedText)
        let diagnostic = SocialPlaceEvidenceDiagnostic(
            found: ["Source URL: \(source)"],
            attempts: [reason, "Kept this as a source-only clue instead of inventing a place", "Prepared public web search fallback queries for source-only recovery"].filter { !$0.isEmpty },
            missingFields: ["Verified place name", "Verified address", "Verified coordinates"],
            nextBestClue: "Run the suggested public searches, or share a caption, screenshot/OCR frame, map link, or visible venue handle.",
            suggestedSearchQueries: searchQueries.isEmpty ? nil : searchQueries
        )
        let record = ShareMemoryRecord(
            id: UUID(),
            state: "source_only",
            sourceURL: URL(string: source)?.absoluteString ?? (sharedURL.isEmpty ? nil : sharedURL),
            sourceText: sharedText.isEmpty ? reason : sharedText,
            title: sharedTitle.isEmpty ? (URL(string: source)?.host() ?? "Shared source") : sharedTitle,
            placeName: nil,
            address: nil,
            evidence: diagnostic.found + diagnostic.attempts + diagnosticSearchEvidence(diagnostic),
            evidenceDiagnostic: diagnostic,
            createdAt: Date(),
            ownerSubject: shareOwnerSubject
        )
        var saved = false
        let coordinated = coordinate(fileURL, purpose: "append source-only memory") { coordinatedURL in
            guard shareSessionStillMatches(requireAnalysisCredential: false) else { return }
            do {
                let existingData = FileManager.default.fileExists(atPath: coordinatedURL.path)
                    ? try Data(contentsOf: coordinatedURL)
                    : nil
                let data = try SaveMemoryVaultAppender.appending(record, to: existingData)
                saved = write(data, to: coordinatedURL)
            } catch {
                // Fail closed: an unreadable or unexpected vault must never be
                // replaced with only the new source-only record.
                parseError = shareText(
                    english: "Couldn't read shared app storage",
                    traditionalChinese: "無法讀取共用儲存空間",
                    simplifiedChinese: "无法读取共享存储空间",
                    japanese: "共有アプリストレージを読み込めませんでした",
                    korean: "공유 앱 저장소를 읽을 수 없습니다"
                )
                saved = false
            }
        }
        return coordinated && saved
    }

    private func appGroupFileURL(named fileName: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SAVEProductionConfig.appGroupSuiteName)?
            .appendingPathComponent(fileName)
    }

    private func appendPendingItems<Element: Codable>(_ items: [Element], to fileURL: URL, as elementType: Element.Type) -> Bool {
        guard !items.isEmpty else { return true }

        var success = false
        let coordinated = coordinate(fileURL, purpose: "append pending queue") { coordinatedURL in
            guard shareSessionStillMatches(requireAnalysisCredential: false) else { return }
            do {
                let existing = try loadArray([Element].self, from: coordinatedURL)
                let data = try JSONEncoder().encode(existing + items)
                success = write(data, to: coordinatedURL)
            } catch {
                parseError = shareText(
                    english: "Couldn't read shared app storage",
                    traditionalChinese: "無法讀取共用儲存空間",
                    simplifiedChinese: "无法读取共享存储空间",
                    japanese: "共有アプリストレージを読み込めませんでした",
                    korean: "공유 앱 저장소를 읽을 수 없습니다"
                )
                success = false
            }
        }
        return coordinated && success
    }

    private func loadArray<Element: Decodable>(_ type: [Element].Type, from fileURL: URL) throws -> [Element] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(type, from: data)
    }

    private func coordinate(_ fileURL: URL, purpose: String, _ work: (URL) -> Void) -> Bool {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            parseError = shareText(
                english: "Couldn't prepare shared app storage",
                traditionalChinese: "無法準備共用儲存空間",
                simplifiedChinese: "无法准备共享存储空间",
                japanese: "共有アプリストレージを準備できませんでした",
                korean: "공유 앱 저장소를 준비할 수 없습니다"
            )
            return false
        }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        coordinator.coordinate(writingItemAt: fileURL, options: [], error: &coordinationError) { coordinatedURL in
            work(coordinatedURL)
        }
        if coordinationError != nil {
            parseError = shareText(
                english: "Couldn't coordinate shared app storage",
                traditionalChinese: "無法協調共用儲存空間讀寫",
                simplifiedChinese: "无法协调共享存储空间读写",
                japanese: "共有アプリストレージを調整できませんでした",
                korean: "공유 앱 저장소 동기화에 실패했습니다"
            )
            return false
        }
        return true
    }

    private func write(_ data: Data, to fileURL: URL) -> Bool {
        guard shareSessionStillMatches(requireAnalysisCredential: false) else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            parseError = shareText(
                english: "Couldn't write shared app storage",
                traditionalChinese: "無法寫入共用儲存空間",
                simplifiedChinese: "无法写入共享存储空间",
                japanese: "共有アプリストレージに書き込めませんでした",
                korean: "공유 앱 저장소에 저장할 수 없습니다"
            )
            return false
        }
    }

    // MARK: - Smart Handoff

    private func handleHandoffAction(_ handoff: ShareHandoffAction) {
        switch handoff.payload {
        case .openSafari(let url):
            presentSafariURL(url)
        case .callPhone(let url, let displayNumber):
            callOrCopyPhone(url: url, displayNumber: displayNumber)
        case .openDelivery(let links):
            if links.count == 1, let first = links.first,
               let url = ShareHandoffResolver.sanitizedHTTPSURL(first.url) {
                presentSafariURL(url)
            } else if !links.isEmpty {
                pendingDeliveryLinks = links
                showingDeliveryPicker = true
            }
        }
    }

    private func presentSafariURL(_ url: URL) {
        guard let sanitized = ShareHandoffResolver.sanitizedHTTPSURL(url.absoluteString) else { return }
        activeSafariURL = ShareIdentifiableURL(url: sanitized)
    }

    private func callOrCopyPhone(url: URL, displayNumber: String) {
        guard let sanitizedTel = ShareHandoffResolver.sanitizedTelURL(displayNumber),
              sanitizedTel.scheme?.lowercased() == "tel" else {
            return
        }
        ShareExtensionURLOpener.openTelURL(sanitizedTel, from: hostViewController) { accepted in
            if !accepted {
                UIPasteboard.general.string = displayNumber
                showHandoffToast(shareText(
                    english: "Phone copied: \(displayNumber)",
                    traditionalChinese: "已複製電話：\(displayNumber)",
                    simplifiedChinese: "已复制电话：\(displayNumber)",
                    japanese: "電話番号をコピーしました：\(displayNumber)",
                    korean: "전화번호가 복사되었습니다: \(displayNumber)"
                ))
            }
        }
    }

    private func showHandoffToast(_ message: String) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2)) {
            handoffToastMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            guard handoffToastMessage == message else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.16)) {
                handoffToastMessage = nil
            }
        }
    }

    // MARK: - Helpers

    private func iconForCategory(_ category: String) -> String {
        switch category {
        case "food": return "fork.knife"
        case "cafe": return "cup.and.saucer.fill"
        case "bar": return "wineglass.fill"
        case "attraction": return "star.fill"
        case "stay": return "bed.double.fill"
        case "shopping": return "bag.fill"
        default: return "mappin"
        }
    }
}

// MARK: - Hex Color (standalone for extension target)

extension Color {
    init(hex: String) {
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
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
