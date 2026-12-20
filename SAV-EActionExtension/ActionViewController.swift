import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

final class ActionViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        preferredContentSize = CGSize(width: 0, height: 204)
        if let sheet = sheetPresentationController {
            let compactID = UISheetPresentationController.Detent.Identifier("savvy.quickSave.compact")
            sheet.detents = [
                .custom(identifier: compactID) { _ in 204 }
            ]
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 28
        }

        let hostingController = UIHostingController(
            rootView: QuickSaveActionView(extensionContext: extensionContext)
        )
        view.backgroundColor = .white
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

private enum QuickSavePalette {
    static let canvas = Color(red: 1, green: 1, blue: 1)
    static let surface = Color(red: 0.949, green: 0.949, blue: 0.961)
    static let hairline = Color(red: 0.898, green: 0.898, blue: 0.918)
    static let ink = Color(red: 0.067, green: 0.067, blue: 0.067)
    static let muted = Color(red: 0.431, green: 0.431, blue: 0.451)
}

private enum QuickSaveUIState: Equatable {
    case saving
    case saved(title: String, isScreenshot: Bool)
    case failed(message: String)
}

private struct QuickSaveActionView: View {
    weak var extensionContext: NSExtensionContext?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: QuickSaveUIState = .saving
    @State private var successHapticTrigger = 0
    @State private var errorHapticTrigger = 0

    private let language = ShareExtensionLanguage.current()

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                statusBadge
                VStack(alignment: .leading, spacing: 4) {
                    Text(headlineText)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(QuickSavePalette.ink)
                        .lineLimit(1)

                    Text(subtitleText)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(QuickSavePalette.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Text(actionButtonTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(QuickSavePalette.canvas)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(QuickSavePalette.ink)
                        .clipShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("action.quickSave.done")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(QuickSavePalette.canvas)
        .sensoryFeedback(.success, trigger: successHapticTrigger)
        .sensoryFeedback(.error, trigger: errorHapticTrigger)
        .task {
            await performQuickSave()
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(badgeBackground)
                .frame(width: 44, height: 44)

            switch state {
            case .saving:
                ProgressView()
                    .tint(QuickSavePalette.ink)
            case .saved:
                Image(systemName: "checkmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(QuickSavePalette.canvas)
            case .failed:
                Image(systemName: "exclamationmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(QuickSavePalette.ink)
            }
        }
        .overlay {
            if case .failed = state {
                Circle()
                    .stroke(QuickSavePalette.hairline, lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private var badgeBackground: Color {
        switch state {
        case .saving, .failed:
            return QuickSavePalette.surface
        case .saved:
            return QuickSavePalette.ink
        }
    }

    private var headlineText: String {
        switch state {
        case .saving:
            return language.localized(
                english: "Saving to Savvy…",
                traditionalChinese: "正在存入 Savvy…",
                simplifiedChinese: "正在存入 Savvy…",
                japanese: "Savvy に保存中…",
                korean: "Savvy에 저장 중…"
            )
        case .saved:
            return language.localized(
                english: "Saved to Savvy",
                traditionalChinese: "已存入 Savvy 待確認",
                simplifiedChinese: "已存入 Savvy 待确认",
                japanese: "Savvy の確認リストに保存しました",
                korean: "Savvy 확인 목록에 저장했어요"
            )
        case .failed:
            return language.localized(
                english: "Couldn't save",
                traditionalChinese: "無法快速存入",
                simplifiedChinese: "无法快速存入",
                japanese: "保存できませんでした",
                korean: "저장할 수 없어요"
            )
        }
    }

    private var subtitleText: String {
        switch state {
        case .saving:
            return language.localized(
                english: "Keeping this source in your inbox for later review.",
                traditionalChinese: "正在收進待確認清單，稍後開啟 Savvy 就能整理。",
                simplifiedChinese: "正在收进待确认清单，稍后打开 Savvy 就能整理。",
                japanese: "あとで確認できるよう Savvy に取り込んでいます。",
                korean: "나중에 확인할 수 있도록 Savvy에 담고 있어요."
            )
        case .saved(let title, let isScreenshot):
            if isScreenshot {
                return language.localized(
                    english: "Screenshot clue saved: \(title)",
                    traditionalChinese: "已收進截圖線索：\(title)",
                    simplifiedChinese: "已收进截图线索：\(title)",
                    japanese: "スクリーンショットの手がかりを保存：\(title)",
                    korean: "스크린샷 단서 저장됨: \(title)"
                )
            }
            return language.localized(
                english: "\(title) · Open Savvy anytime to review",
                traditionalChinese: "\(title) · 隨時打開 Savvy 整理",
                simplifiedChinese: "\(title) · 随时打开 Savvy 整理",
                japanese: "\(title) ・ いつでも Savvy で確認できます",
                korean: "\(title) · 언제든 Savvy에서 확인하세요"
            )
        case .failed(let message):
            return message
        }
    }

    private var actionButtonTitle: String {
        switch state {
        case .saving:
            return language.localized(
                english: "Cancel",
                traditionalChinese: "取消",
                simplifiedChinese: "取消",
                japanese: "キャンセル",
                korean: "취소"
            )
        case .saved, .failed:
            return language.localized(
                english: "Done",
                traditionalChinese: "完成",
                simplifiedChinese: "完成",
                japanese: "完了",
                korean: "완료"
            )
        }
    }

    private func dismiss() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func performQuickSave() async {
        let ownerSnapshot = ShareOwnerSnapshot(
            cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner()
        )
        let input = await QuickSaveAttachmentExtractor.extract(from: extensionContext)

        guard !Task.isCancelled else { return }

        do {
            let item = try QuickSaveActionQueue.buildItem(
                from: input,
                ownerSubject: ownerSnapshot.ownerSubject
            )
            guard let queueURL = QuickSaveActionQueue.pendingReviewQueueURL() else {
                throw QuickSaveError.storageUnavailable
            }
            try QuickSaveActionQueue.enqueue(item, to: queueURL) {
                try ownerSnapshot.validate(
                    cachedActiveOwner: SavePlaceLimitHandoff.cachedActiveOwner(),
                    credential: ShareAnalysisKeychain.read()
                )
            }
            state = .saved(
                title: item.candidateName,
                isScreenshot: item.reviewState == "screenshot_source_only"
            )
            successHapticTrigger += 1

            let delayNs: UInt64 = reduceMotion ? 300_000_000 : 900_000_000
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            dismiss()
        } catch let error as QuickSaveError {
            state = .failed(message: localizedErrorMessage(for: error))
            errorHapticTrigger += 1
        } catch {
            state = .failed(message: localizedErrorMessage(for: .writeFailed))
            errorHapticTrigger += 1
        }
    }

    private func localizedErrorMessage(for error: QuickSaveError) -> String {
        switch error {
        case .emptyContent:
            return language.localized(
                english: "No link, text, or readable screenshot text was found.",
                traditionalChinese: "找不到可保存的連結、文字或可辨識的截圖文字。",
                simplifiedChinese: "找不到可保存的链接、文字或可识别的截图文字。",
                japanese: "保存できるリンク、テキスト、または読み取れる画像テキストが見つかりませんでした。",
                korean: "저장할 링크, 텍스트 또는 읽을 수 있는 스크린샷 텍스트를 찾지 못했어요."
            )
        case .sessionChanged:
            return ShareAnalysisError.sessionChanged.errorDescription ?? language.localized(
                english: "Your account changed. Try again to save to the current account.",
                traditionalChinese: "帳號已變更，請再試一次以存入目前帳號。",
                simplifiedChinese: "账号已变更，请再试一次以存入当前账号。",
                japanese: "アカウントが切り替わりました。もう一度お試しください。",
                korean: "계정이 변경되었습니다. 다시 시도해 주세요."
            )
        case .storageUnavailable, .corruptedQueue, .coordinationFailed, .writeFailed:
            return language.localized(
                english: "Shared Savvy storage is temporarily unavailable. Open Savvy and try again.",
                traditionalChinese: "暫時無法寫入 Savvy 共用空間，請開啟 Savvy 後再試。",
                simplifiedChinese: "暂时无法写入 Savvy 共享空间，请打开 Savvy 后再试。",
                japanese: "Savvy の共有ストレージに書き込めませんでした。Savvy を開いてもう一度お試しください。",
                korean: "Savvy 공유 저장소에 저장할 수 없어요. Savvy를 연 뒤 다시 시도해 주세요."
            )
        }
    }
}

private enum QuickSaveAttachmentExtractor {
    private static let maxImageBytes = 12_000_000

    static func extract(from context: NSExtensionContext?) async -> QuickSaveCapturedInput {
        guard let items = context?.inputItems as? [NSExtensionItem] else {
            return QuickSaveCapturedInput()
        }

        var urlString: String?
        var title: String?
        var textParts: [String] = []
        var imageData: Data?

        for item in items {
            if title == nil, let rawTitle = item.attributedTitle?.string.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
                title = rawTitle
            }
            if let body = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                textParts.append(body)
            }
            guard let attachments = item.attachments else { continue }
            for attachment in attachments {
                if urlString == nil,
                   attachment.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let loadedURL = await loadURLString(from: attachment) {
                    urlString = loadedURL
                }
                if attachment.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let loadedText = await loadText(from: attachment, typeIdentifier: UTType.plainText.identifier) {
                    textParts.append(loadedText)
                } else if attachment.hasItemConformingToTypeIdentifier(UTType.text.identifier),
                          let loadedText = await loadText(from: attachment, typeIdentifier: UTType.text.identifier) {
                    textParts.append(loadedText)
                }
                if imageData == nil,
                   attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    imageData = await loadImageData(from: attachment)
                }
            }
        }

        let joinedText = deduplicatedLines(textParts).joined(separator: "\n")
        let hasURL = QuickSaveActionQueue.normalizedHTTPURL(from: urlString) != nil
            || QuickSaveActionQueue.firstHTTPURL(in: joinedText) != nil

        var ocrLines: [String] = []
        if !hasURL, let imageData {
            ocrLines = await recognizeTextLines(from: imageData)
        }

        return QuickSaveCapturedInput(
            urlString: urlString,
            title: title,
            text: joinedText.isEmpty ? nil : joinedText,
            ocrLines: ocrLines
        )
    }

    private static func deduplicatedLines(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func loadURLString(from attachment: NSItemProvider) async -> String? {
        guard let item = try? await attachment.loadItem(forTypeIdentifier: UTType.url.identifier) else {
            return nil
        }
        if let url = item as? URL {
            return url.absoluteString
        }
        if let string = item as? String {
            return string
        }
        if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
            return string
        }
        return nil
    }

    private static func loadText(from attachment: NSItemProvider, typeIdentifier: String) async -> String? {
        guard let item = try? await attachment.loadItem(forTypeIdentifier: typeIdentifier) else {
            return nil
        }
        if let string = item as? String {
            return string
        }
        if let attributed = item as? NSAttributedString {
            return attributed.string
        }
        if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
            return string
        }
        return nil
    }

    private static func loadImageData(from attachment: NSItemProvider) async -> Data? {
        guard let item = try? await attachment.loadItem(forTypeIdentifier: UTType.image.identifier) else {
            return nil
        }
        if let url = item as? URL,
           let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           (values.fileSize ?? 0) <= maxImageBytes,
           let data = try? Data(contentsOf: url),
           !data.isEmpty, data.count <= maxImageBytes {
            return data
        }
        if let data = item as? Data, !data.isEmpty, data.count <= maxImageBytes {
            return data
        }
        if let image = item as? UIImage,
           let data = image.jpegData(compressionQuality: 0.85),
           !data.isEmpty, data.count <= maxImageBytes {
            return data
        }
        return nil
    }

    private nonisolated static let maxOCRPixelDimension = 1600

    private nonisolated static func recognizeTextLines(from data: Data) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
                return []
            }
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxOCRPixelDimension,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                return []
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US", "ja-JP", "ko-KR"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return []
            }
            let observations = request.results ?? []
            return observations
                .prefix(QuickSaveActionQueue.maxOCRLines)
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }.value
    }
}
