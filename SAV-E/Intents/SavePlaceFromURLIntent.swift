import AppIntents
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

struct SavePlaceFromURLIntent: AppIntent {
    static let title: LocalizedStringResource = "Save URL to Savvy"
    static let description = IntentDescription("Save a place, event, or social URL into Savvy local memory for later review.")
    static let openAppWhenRun = false

    @Parameter(title: "URL")
    var url: URL

    @Parameter(title: "Note", default: "")
    var note: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let auth = PrivyAuthService.shared
        let snapshot = try await auth.resolvedActiveOwner()
        let startedBy = snapshot.ownerSubject
        let language = resolvedIntentLanguage()
        guard SaveAIConsentStore.shared.hasConsented else {
            try auth.revalidateActiveOwner(snapshot)
            try Self.ensureInitiatingSession(snapshot)
            let record = try SaveLocalVaultService.shared.saveSourceOnly(
                url: url,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                ownerSubject: startedBy
            )
            return .result(dialog: IntentDialog(stringLiteral: language.localized(
                english: "Saved \(record.displayTitle) as a Savvy source clue. Open Savvy to review it.",
                traditionalChinese: "已將「\(record.displayTitle)」存為 Savvy 來源線索，開啟 Savvy 即可確認。",
                simplifiedChinese: "已将“\(record.displayTitle)”存为 Savvy 来源线索，打开 Savvy 即可确认。",
                japanese: "「\(record.displayTitle)」を Savvy の手がかりとして保存しました。Savvy を開いて確認してください。",
                korean: "‘\(record.displayTitle)’을(를) Savvy 출처 단서로 저장했어요. Savvy를 열어 확인해 주세요."
            )))
        }
        let candidates: [PendingReviewCandidate]
        do {
            candidates = try await SocialLinkReviewCandidateService.shared.reviewCandidates(from: url)
        } catch {
            try auth.revalidateActiveOwner(snapshot)
            try Self.ensureInitiatingSession(snapshot)
            let record = try SaveLocalVaultService.shared.saveSourceOnly(
                url: url,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                ownerSubject: startedBy
            )
            return .result(dialog: IntentDialog(stringLiteral: language.localized(
                english: "Saved \(record.displayTitle) as a Savvy source clue. Open Savvy to review it.",
                traditionalChinese: "已將「\(record.displayTitle)」存為 Savvy 來源線索，開啟 Savvy 即可確認。",
                simplifiedChinese: "已将“\(record.displayTitle)”存为 Savvy 来源线索，打开 Savvy 即可确认。",
                japanese: "「\(record.displayTitle)」を Savvy の手がかりとして保存しました。Savvy を開いて確認してください。",
                korean: "‘\(record.displayTitle)’을(를) Savvy 출처 단서로 저장했어요. Savvy를 열어 확인해 주세요."
            )))
        }

        try auth.revalidateActiveOwner(snapshot)
        try Self.ensureInitiatingSession(snapshot)

        var savedCount = 0
        var failedCount = 0
        for var candidate in candidates {
            do {
                if candidate.ownerSubject == nil {
                    candidate.ownerSubject = startedBy
                }
                _ = try SaveLocalVaultService.shared.saveReviewCandidate(candidate)
                savedCount += 1
            } catch {
                failedCount += 1
            }
        }

        if failedCount == 0 {
            let countLabel = candidates.count == 1 ? "1 review candidate" : "\(candidates.count) review candidates"
            return .result(dialog: IntentDialog(stringLiteral: language.localized(
                english: "Saved \(countLabel) to Savvy Review.",
                traditionalChinese: "已將 \(candidates.count) 個待確認地點加入 Savvy 待確認清單。",
                simplifiedChinese: "已将 \(candidates.count) 个待确认地点加入 Savvy 待确认清单。",
                japanese: "確認待ちの場所 \(candidates.count) 件を Savvy の確認リストに保存しました。",
                korean: "확인 대기 장소 \(candidates.count)곳을 Savvy 확인 목록에 저장했어요."
            )))
        }

        if savedCount > 0 {
            return .result(dialog: IntentDialog(stringLiteral: language.localized(
                english: "Saved \(savedCount) review candidates to Savvy Review. \(failedCount) could not be saved.",
                traditionalChinese: "已將 \(savedCount) 個待確認地點加入 Savvy 待確認清單，另有 \(failedCount) 個無法儲存。",
                simplifiedChinese: "已将 \(savedCount) 个待确认地点加入 Savvy 待确认清单，另有 \(failedCount) 个无法保存。",
                japanese: "\(savedCount) 件を Savvy の確認リストに保存しました（\(failedCount) 件は保存できませんでした）。",
                korean: "\(savedCount)곳을 Savvy 확인 목록에 저장했어요. \(failedCount)곳은 저장하지 못했어요."
            )))
        }

        return .result(dialog: IntentDialog(stringLiteral: language.localized(
            english: "Savvy found review candidates but could not save them. Open Savvy and try again.",
            traditionalChinese: "Savvy 找到了待確認地點，但無法儲存。請開啟 Savvy 再試一次。",
            simplifiedChinese: "Savvy 找到了待确认地点，但无法保存。请打开 Savvy 再试一次。",
            japanese: "確認待ちの場所を見つけましたが保存できませんでした。Savvy を開いてもう一度お試しください。",
            korean: "Savvy가 확인 대기 장소를 찾았지만 저장하지 못했어요. Savvy를 열어 다시 시도해 주세요."
        )))
    }

    /// A late analysis result must not persist into a different signed-in account.
    /// Reuse the resolved snapshot; do not re-bind a pre-restore generation.
    @MainActor
    static func ensureInitiatingSession(_ snapshot: SaveActiveOwnerSnapshot) throws {
        do {
            try PrivyAuthService.shared.revalidateActiveOwner(snapshot)
        } catch {
            throw ReviewCandidateError.sessionChangedAfterCommit
        }
    }
}

// MARK: - Build 237 Screenshot-as-Prompt Models & Client

nonisolated struct ScreenshotPromptPlace: Codable, Equatable, Sendable {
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

nonisolated struct ScreenshotPromptPlan: Codable, Equatable, Sendable {
    var intent: String
    var headline: String
    var suggestedSteps: [String]
    var places: [ScreenshotPromptPlace]
    var mode: String
    var model: String?
}

private nonisolated final class ScreenshotCaptureNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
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

nonisolated enum ScreenshotPromptCaptureClient {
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
        let image = UIImage(cgImage: cgImage)
        for quality in [CGFloat(0.80), CGFloat(0.65), CGFloat(0.50), CGFloat(0.38)] {
            if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= maxByteCount {
                return jpeg
            }
        }
        return nil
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

    static func buildRequest(
        jpegData: Data,
        caption: String?,
        bearerToken: String,
        apiBaseURL: String,
        locale: String,
        sourceHint: String = "shortcut"
    ) -> URLRequest? {
        guard !bearerToken.isEmpty,
              jpegData.count <= maxJPEGBytes,
              let origin = URL(string: apiBaseURL),
              origin.scheme == "https",
              origin.host != nil,
              origin.user == nil,
              origin.password == nil,
              origin.query == nil,
              origin.fragment == nil,
              let endpoint = URL(
                  string: apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                      + "/v0/capture/screenshot"
              ) else {
            return nil
        }

        var payload: [String: Any] = [
            "imageBase64": jpegData.base64EncodedString(),
            "mimeType": "image/jpeg",
            "locale": locale,
            "sourceHint": sourceHint
        ]
        if let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            payload["caption"] = String(trimmed.prefix(1_000))
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return nil
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 22
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }

    static func capturePlan(
        jpegData: Data,
        caption: String?,
        bearerToken: String,
        apiBaseURL: String,
        locale: String,
        session: URLSession = .shared,
        aiConsentCheck: @Sendable () -> Bool = { SaveSharedAIConsent.isGranted() }
    ) async -> ScreenshotPromptPlan? {
        guard aiConsentCheck() else {
            return nil
        }
        guard let request = buildRequest(
            jpegData: jpegData,
            caption: caption,
            bearerToken: bearerToken,
            apiBaseURL: apiBaseURL,
            locale: locale
        ) else {
            return nil
        }

        do {
            let (data, response) = try await session.data(for: request, delegate: ScreenshotCaptureNoRedirect())
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= maxResponseBytes else {
                return nil
            }
            let plan = try JSONDecoder().decode(ScreenshotPromptPlan.self, from: data)
            guard plan.mode.lowercased() == "gemini", !plan.places.isEmpty else {
                return nil
            }
            return plan
        } catch {
            return nil
        }
    }

    static func recognizedTextLines(from jpegData: Data) async -> [String] {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(jpegData as CFData, sourceOptions) else {
            return []
        }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: 2_048
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else {
            return []
        }

        // perform is synchronous. Reading results after it returns also avoids
        // resuming a continuation twice if Vision calls back and then throws.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "ja-JP", "ko-KR", "en-US"]
        do {
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            return (request.results ?? []).prefix(80).compactMap { $0.topCandidates(1).first?.string }
        } catch {
            return []
        }
    }

    @MainActor
    private static func boundedOCRContext(from lines: [String], maxLines: Int = 8, maxChars: Int = 1_200) -> String {
        let cleaned = lines.prefix(80)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let trailingAddresses = cleaned.dropFirst(maxLines)
            .filter { SocialOCRCandidateHeuristics.containsAddress($0) }
            .prefix(4)
            .map { String($0.prefix(200)) }
        let reserved = trailingAddresses.reduce(0) { $0 + $1.count + 1 }
        let headBudget = max(0, maxChars - reserved)
        var selected: [String] = []
        var seen = Set<String>()
        var totalChars = 0
        func append(_ line: String, budget: Int) {
            let clipped = String(line.prefix(200))
            guard seen.insert(clipped).inserted else { return }
            let extra = selected.isEmpty ? clipped.count : clipped.count + 1
            guard totalChars + extra <= budget else { return }
            selected.append(clipped)
            totalChars += extra
        }
        for line in cleaned.prefix(maxLines) {
            append(line, budget: headBudget)
        }
        for line in trailingAddresses {
            append(line, budget: maxChars)
        }
        return selected.joined(separator: "\n")
    }

    @MainActor
    static func localCandidates(_ lines: [String], note: String, ownerSubject: String?) -> [PendingReviewCandidate] {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let ocrContext = boundedOCRContext(from: lines)
        let sourceText = [trimmedNote, ocrContext].filter { !$0.isEmpty }.joined(separator: "\n")
        return SocialOCRCandidateHeuristics.visualCandidates(from: lines).map { match in
            let category: PlaceCategory = match.isLandmark ? .attraction : .inferred(from: match.supportingLines.joined(separator: " "))
            var evidence = [
                "Input: screenshot shortcut (local OCR)",
                "OCR-derived candidate: \(match.name)"
            ]
            if !trimmedNote.isEmpty {
                evidence.append("User note: \(trimmedNote)")
            }
            return PendingReviewCandidate(
                ownerSubject: ownerSubject, candidateName: match.name,
                address: match.address, category: category.rawValue, sourceURL: nil,
                sourceText: sourceText.isEmpty ? nil : sourceText,
                evidence: evidence,
                confidence: match.confidence,
                missingInfo: ["Confirm exact address / coordinates before saving as a Map Stamp"],
                savedAt: Date(), reviewState: "screenshot_ocr_candidate"
            )
        }
    }

    @MainActor
    static func reviewCandidates(
        from plan: ScreenshotPromptPlan,
        note: String,
        ownerSubject: String?
    ) -> [PendingReviewCandidate] {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return plan.places.compactMap { place in
            let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let address = place.address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let city = place.city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedAddress = address.isEmpty ? city : address
            let dishes = (place.mustOrderDishes ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let scheduledTime = place.scheduledTimeText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let placeNote = place.note?.trimmingCharacters(in: .whitespacesAndNewlines)

            var evidence: [String] = [
                "Input: screenshot shortcut (Gemini Vision)",
                "Plan intent: \(plan.intent)",
                "Plan headline: \(plan.headline)"
            ]
            if !resolvedAddress.isEmpty { evidence.append("Location clue: \(resolvedAddress)") }
            if !dishes.isEmpty { evidence.append("Must-order dishes: \(dishes.joined(separator: ", "))") }
            if let scheduledTime, !scheduledTime.isEmpty { evidence.append("Scheduled time: \(scheduledTime)") }
            if let partySize = place.partySize, partySize > 0 { evidence.append("Party size: \(partySize)") }
            if let placeNote, !placeNote.isEmpty { evidence.append("Note: \(placeNote)") }
            if !trimmedNote.isEmpty { evidence.append("User note: \(trimmedNote)") }

            let sourceText = [
                plan.headline,
                scheduledTime.flatMap { $0.isEmpty ? nil : $0 },
                placeNote.flatMap { $0.isEmpty ? nil : $0 },
                trimmedNote.isEmpty ? nil : trimmedNote
            ]
            .compactMap { $0 }
            .joined(separator: "\n")

            let missingInfo: [String] = resolvedAddress.isEmpty
                ? ["Confirm exact address / coordinates before saving as a Map Stamp"]
                : ["User confirmation before saving as Map Stamp"]

            return PendingReviewCandidate(
                ownerSubject: ownerSubject,
                candidateName: name,
                address: resolvedAddress,
                category: normalizedSavvyCategory(from: place.category),
                sourceURL: nil,
                sourceText: sourceText.isEmpty ? nil : sourceText,
                evidence: evidence,
                confidence: confidenceScore(from: place.confidence),
                missingInfo: missingInfo,
                savedAt: Date(),
                isSourceOnly: false,
                reviewState: "screenshot_prompt_candidate"
            )
        }
    }
}

nonisolated func resolvedIntentLanguage(
    userDefaults: UserDefaults = .standard,
    preferredLanguages: [String] = Locale.preferredLanguages
) -> AppLanguage {
    if let stored = userDefaults.string(forKey: "save.appLanguage"),
       let explicit = AppLanguage(rawValue: stored) {
        return explicit
    }
    let supported = ["en", "zh-Hant", "zh-Hans", "ja", "ko"]
    let resolved = Bundle.preferredLocalizations(
        from: supported,
        forPreferences: preferredLanguages
    ).first
    return AppLanguage(rawValue: resolved ?? "") ?? .english
}

// MARK: - Build 237 Action Button / Shortcuts "Screenshot is the Prompt" Intent

struct SaveScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Screenshot to Savvy"
    static let description = IntentDescription("Review places in a screenshot and confirm a matching location on your map.")
    static let openAppWhenRun = false

    @Parameter(title: "Screenshot", supportedTypeIdentifiers: ["public.image"])
    var screenshot: IntentFile

    @Parameter(title: "Note", default: "")
    var note: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let auth = PrivyAuthService.shared
        let snapshot = try await auth.resolvedActiveOwner()
        let startedBy = snapshot.ownerSubject
        let language = resolvedIntentLanguage()
        let locale = language.rawValue
        let screenshotLabel = language.localized(
            english: "Screenshot",
            traditionalChinese: "截圖",
            simplifiedChinese: "截图",
            japanese: "スクリーンショット",
            korean: "스크린샷"
        )
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawData = screenshot.data
        guard let jpegData = ScreenshotPromptCaptureClient.compressedJPEGData(from: rawData) else {
            let emptyPlan = ScreenshotPromptPlan(
                intent: "save_place",
                headline: language.localized(
                    english: "Couldn't read screenshot",
                    traditionalChinese: "無法讀取這張截圖",
                    simplifiedChinese: "无法读取这张截图",
                    japanese: "スクリーンショットを読み取れませんでした",
                    korean: "스크린샷을 읽을 수 없어요"
                ),
                suggestedSteps: [language.localized(
                    english: "Try sharing a clearer screenshot",
                    traditionalChinese: "請改用較清晰的截圖再試一次",
                    simplifiedChinese: "请换一张更清晰的截图再试一次",
                    japanese: "より鮮明なスクリーンショットでもう一度お試しください",
                    korean: "더 선명한 스크린샷으로 다시 시도해 주세요"
                )],
                places: [],
                mode: "fallback",
                model: nil
            )
            return .result(
                dialog: IntentDialog(stringLiteral: language.localized(
                    english: "Savvy couldn't read that screenshot. Please try again.",
                    traditionalChinese: "Savvy 無法讀取這張截圖，請再試一次。",
                    simplifiedChinese: "Savvy 无法读取这张截图，请再试一次。",
                    japanese: "Savvy はこのスクリーンショットを読み取れませんでした。もう一度お試しください。",
                    korean: "Savvy가 이 스크린샷을 읽지 못했어요. 다시 시도해 주세요."
                )),
                view: SavvyPlanToReviewCard(
                    plan: emptyPlan,
                    sourceLabel: screenshotLabel,
                    language: language,
                    showQuickControls: false,
                    showActionBar: false
                )
            )
        }

        // 1. Try Railway Gemini Vision POST /v0/capture/screenshot first when signed in and AI consent is granted.
        var resolvedPlan: ScreenshotPromptPlan?
        let apiBaseURL = SAVEProductionConfig.URLConfigValue(for: ["SAVE_API_URL", "WANDERLY_API_URL"])
            ?? SAVEProductionConfig.defaultAPIBaseURL
        if SaveAIConsentStore.shared.hasConsented,
           let token = try? await auth.accessToken(),
           !token.isEmpty {
            resolvedPlan = await ScreenshotPromptCaptureClient.capturePlan(
                jpegData: jpegData,
                caption: trimmedNote.isEmpty ? nil : trimmedNote,
                bearerToken: token,
                apiBaseURL: apiBaseURL,
                locale: locale,
                aiConsentCheck: { SaveSharedAIConsent.isGranted() }
            )
        }

        var candidates: [PendingReviewCandidate] = []
        if let plan = resolvedPlan {
            candidates = ScreenshotPromptCaptureClient.reviewCandidates(
                from: plan,
                note: trimmedNote,
                ownerSubject: startedBy
            )
        }

        let lines = await ScreenshotPromptCaptureClient.recognizedTextLines(from: rawData)
        if candidates.isEmpty {
            candidates = ScreenshotPromptCaptureClient.localCandidates(lines, note: trimmedNote, ownerSubject: startedBy)
            resolvedPlan = nil
        }

        // 3. Revalidate initiating owner before persisting anything to App Group or vault.
        try auth.revalidateActiveOwner(snapshot)
        try SavePlaceFromURLIntent.ensureInitiatingSession(snapshot)

        if candidates.isEmpty {
            let clue = PendingReviewCandidate(
                ownerSubject: startedBy,
                candidateName: language.localized(
                    english: "Screenshot clue",
                    traditionalChinese: "截圖靈感線索",
                    simplifiedChinese: "截图灵感线索",
                    japanese: "スクリーンショットの手がかり",
                    korean: "스크린샷 단서"
                ),
                address: "",
                category: "food",
                sourceURL: nil,
                sourceText: trimmedNote.isEmpty ? nil : trimmedNote,
                evidence: [
                    "Input: screenshot shortcut",
                    "No venue name detected automatically; add the venue name or retry with a clearer screenshot in Savvy"
                ],
                confidence: 0.25,
                missingInfo: ["Verified place name", "Verified address", "User confirmation"],
                savedAt: Date(),
                isSourceOnly: true,
                reviewState: "screenshot_source_only"
            )
            _ = try SaveLocalVaultService.shared.saveReviewCandidate(clue)
            let fallbackPlan = ScreenshotPromptPlan(
                intent: "trip_inspiration",
                headline: language.localized(
                    english: "No venue name detected",
                    traditionalChinese: "未自動辨識到店名",
                    simplifiedChinese: "未自动识别到店名",
                    japanese: "店名を自動認識できませんでした",
                    korean: "장소 이름을 자동으로 찾지 못했어요"
                ),
                suggestedSteps: [
                    language.localized(
                        english: "Saved a placeholder clue in Savvy Review",
                        traditionalChinese: "已先記下一筆待補線索到 Savvy 待確認清單",
                        simplifiedChinese: "已先记下一条待补线索到 Savvy 待确认清单",
                        japanese: "仮の手がかりを Savvy の確認リストに保存しました",
                        korean: "임시 단서를 Savvy 확인 목록에 먼저 저장했어요"
                    ),
                    language.localized(
                        english: "For a Reel, share the original post or capture the venue name.",
                        traditionalChinese: "如果是 Reels，請分享原貼文，或截下店名出現的畫面。",
                        simplifiedChinese: "短视频请分享原帖，或截下店名出现的画面。",
                        japanese: "リールの元の投稿を共有するか、店名が映る場面を撮影してください。",
                        korean: "릴스 원본을 공유하거나 장소 이름이 나오는 장면을 캡처하세요."
                    )
                ],
                places: [],
                mode: "fallback",
                model: nil
            )
            return .result(
                dialog: IntentDialog(stringLiteral: language.localized(
                    english: "Savvy couldn't detect a venue name from this screenshot. Retry with a clearer screenshot or add the venue name in Savvy.",
                    traditionalChinese: "Savvy 尚未從這張截圖辨識到店名，已先記下一筆待補線索，可改用更清晰的截圖重試或在 Savvy 補上店名。",
                    simplifiedChinese: "Savvy 暂未从这张截图识别到店名，已先记下一条待补线索，可换一张更清晰的截图重试或在 Savvy 补上店名。",
                    japanese: "Savvy はこのスクリーンショットから店名を検出できませんでした。仮の手がかりを保存したので、より鮮明な画像で再試行するか Savvy で店名を追加してください。",
                    korean: "Savvy가 이 스크린샷에서 장소 이름을 찾지 못해 임시 단서로 저장했어요. 릴스 원본을 공유하거나 장소 이름이 나오는 장면을 캡처하세요."
                )),
                view: SavvyPlanToReviewCard(
                    plan: fallbackPlan,
                    sourceLabel: screenshotLabel,
                    language: language,
                    showQuickControls: false,
                    showActionBar: false
                )
            )
        }

        var singleRecord: SaveMemoryRecord?
        var savedCount = 0
        var failedCount = 0
        var firstSaveError: Error?
        var savedCandidateNames: [String] = []
        for var candidate in candidates {
            if candidate.ownerSubject == nil {
                candidate.ownerSubject = startedBy
            }
            do {
                let record = try SaveLocalVaultService.shared.saveReviewCandidate(candidate)
                if candidates.count == 1 { singleRecord = record }
                savedCount += 1
                savedCandidateNames.append(candidate.candidateName)
            } catch {
                failedCount += 1
                if firstSaveError == nil {
                    firstSaveError = error
                }
            }
        }

        if savedCount == 0, let firstSaveError {
            throw firstSaveError
        }

        var confirmed: Place?
        var reachedLimit = false
        if #available(iOS 18, *), let singleRecord,
           (resolvedPlan?.places.count ?? 1) == 1, (resolvedPlan?.intent ?? "save_place") == "save_place",
           ScreenshotMapConfirmation.supportsConfirmation(singleRecord, lines: lines) {
            do {
                confirmed = try await ScreenshotMapConfirmation.run(record: singleRecord, snapshot: snapshot) { pin in
                    try await askToSave(pin, language: language)
                }
                try auth.revalidateActiveOwner(snapshot)
            } catch SavePlaceLimitError.parkedInUnplacedInbox {
                reachedLimit = true
            }
        }

        let displayPlan = resolvedPlan ?? ScreenshotPromptPlan(
            intent: candidates.count > 1 ? "save_list" : "save_place",
            headline: language.localized(
                english: savedCount == 1 ? "Queued 1 place for review" : "Queued \(savedCount) places for review",
                traditionalChinese: "已加入 \(savedCount) 個待確認地點",
                simplifiedChinese: "已加入 \(savedCount) 个待确认地点",
                japanese: "\(savedCount) 件の場所を確認リストに追加しました",
                korean: "확인 대기 장소 \(savedCount)곳을 추가했어요"
            ),
            suggestedSteps: [language.localized(
                english: "Open Savvy to confirm and pin on your map",
                traditionalChinese: "開啟 Savvy 核對並釘上地圖",
                simplifiedChinese: "打开 Savvy 核对并钉在地图上",
                japanese: "Savvy を開いて確認し、地図にピン留めしてください",
                korean: "Savvy를 열어 확인하고 지도에 핀으로 고정하세요"
            )],
            places: candidates.map {
                ScreenshotPromptPlace(
                    name: $0.candidateName,
                    address: $0.address.isEmpty ? nil : $0.address,
                    city: nil,
                    category: $0.category,
                    mustOrderDishes: nil,
                    scheduledTimeText: nil,
                    partySize: nil,
                    note: nil,
                    confidence: "medium"
                )
            },
            mode: "fallback",
            model: nil
        )

        let dialogText: String
        if let confirmed {
            dialogText = language.localized(
                english: "Saved \(confirmed.name) to your map.",
                traditionalChinese: "已將「\(confirmed.name)」收藏到地圖。",
                simplifiedChinese: "已将“\(confirmed.name)”收藏到地图。",
                japanese: "「\(confirmed.name)」を地図に保存しました。",
                korean: "‘\(confirmed.name)’을(를) 지도에 저장했어요."
            )
        } else if reachedLimit {
            dialogText = language.localized(
                english: "Map limit reached. Kept in Review.",
                traditionalChinese: "地圖收藏已達上限，已保留在待確認清單。",
                simplifiedChinese: "地图收藏已达上限，已保留在待确认列表。",
                japanese: "保存上限に達したため、確認リストに残しました。",
                korean: "저장 한도에 도달해 확인 목록에 남겨두었어요."
            )
        } else if failedCount > 0 {
            dialogText = language.localized(
                english: "Added \(savedCount) places to Savvy Review. \(failedCount) could not be saved.",
                traditionalChinese: "已將 \(savedCount) 個地點加入 Savvy 待確認清單，另有 \(failedCount) 個無法儲存。",
                simplifiedChinese: "已将 \(savedCount) 个地点加入 Savvy 待确认清单，另有 \(failedCount) 个无法保存。",
                japanese: "\(savedCount) 件の場所を Savvy の確認リストに追加しました（\(failedCount) 件は保存できませんでした）。",
                korean: "\(savedCount)곳을 Savvy 확인 목록에 추가했어요. \(failedCount)곳은 저장하지 못했어요."
            )
        } else if savedCount == 1 {
            dialogText = language.localized(
                english: "Added \(savedCandidateNames[0]) to Savvy Review.",
                traditionalChinese: "已將「\(savedCandidateNames[0])」加入 Savvy 待確認清單。",
                simplifiedChinese: "已将“\(savedCandidateNames[0])”加入 Savvy 待确认清单。",
                japanese: "「\(savedCandidateNames[0])」を Savvy の確認リストに追加しました。",
                korean: "‘\(savedCandidateNames[0])’을(를) Savvy 확인 목록에 추가했어요."
            )
        } else {
            dialogText = language.localized(
                english: "Added \(savedCount) places to Savvy Review.",
                traditionalChinese: "已將 \(savedCount) 個地點加入 Savvy 待確認清單。",
                simplifiedChinese: "已将 \(savedCount) 个地点加入 Savvy 待确认清单。",
                japanese: "\(savedCount) 件の場所を Savvy の確認リストに追加しました。",
                korean: "\(savedCount)곳을 Savvy 확인 목록에 추가했어요."
            )
        }

        var card = SavvyPlanToReviewCard(
            plan: displayPlan,
            sourceLabel: screenshotLabel,
            language: language,
            showQuickControls: false,
            showActionBar: false
        )
        card.confirmedPlace = confirmed
        return .result(dialog: IntentDialog(stringLiteral: dialogText), view: card)
    }
}

// MARK: - Pure Edits Monochrome Light "Plan to review" Floating Sheet / Snippet View

struct SavvyPlanToReviewCard: View {
    let plan: ScreenshotPromptPlan
    var thumbnailImage: UIImage? = nil
    var sourceLabel: String
    var sourceSystemImage: String = "photo"
    var language: AppLanguage
    var showQuickControls: Bool = true
    var showActionBar: Bool = true
    var selectedIndices: Set<Int>? = nil

    init(
        plan: ScreenshotPromptPlan,
        thumbnailImage: UIImage? = nil,
        sourceLabel: String? = nil,
        sourceSystemImage: String = "photo",
        language: AppLanguage = resolvedIntentLanguage(),
        showQuickControls: Bool = true,
        showActionBar: Bool = true,
        selectedIndices: Set<Int>? = nil
    ) {
        self.plan = plan
        self.thumbnailImage = thumbnailImage
        self.language = language
        self.sourceLabel = sourceLabel ?? language.localized(
            english: "Screenshot",
            traditionalChinese: "截圖",
            simplifiedChinese: "截图",
            japanese: "スクリーンショット",
            korean: "스크린샷"
        )
        self.sourceSystemImage = sourceSystemImage
        self.showQuickControls = showQuickControls
        self.showActionBar = showActionBar
        self.selectedIndices = selectedIndices
    }

    init(
        plan: ScreenshotPromptPlan,
        thumbnailImage: UIImage? = nil,
        sourceLabel: String? = nil,
        sourceSystemImage: String = "photo",
        isChinese: Bool,
        showQuickControls: Bool = true,
        showActionBar: Bool = true,
        selectedIndices: Set<Int>? = nil
    ) {
        self.init(
            plan: plan,
            thumbnailImage: thumbnailImage,
            sourceLabel: sourceLabel,
            sourceSystemImage: sourceSystemImage,
            language: isChinese ? .traditionalChinese : .english,
            showQuickControls: showQuickControls,
            showActionBar: showActionBar,
            selectedIndices: selectedIndices
        )
    }

    private static let canvas = Color(red: 1, green: 1, blue: 1)
    private static let surface = Color(red: 242 / 255, green: 242 / 255, blue: 245 / 255)
    private static let hairline = Color(red: 229 / 255, green: 229 / 255, blue: 234 / 255)
    private static let ink = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    private static let muted = Color(red: 110 / 255, green: 110 / 255, blue: 115 / 255)

    private var activeSelection: Set<Int> {
        selectedIndices ?? Set(0..<plan.places.count)
    }

    var confirmedPlace: Place?

    var body: some View {
        if let confirmedPlace {
            ScreenshotPinLabel(name: confirmedPlace.name, address: confirmedPlace.address, saved: true)
        } else {
            reviewPlan
        }
    }

    private var reviewPlan: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: Savvy Grokbot Eyes + Top eyebrow/source row + Full-width Inferred Headline
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().fill(Self.ink)
                    HStack(spacing: 4.8) {
                        Capsule().fill(Self.canvas).frame(width: 4.5, height: 10.5)
                        Capsule().fill(Self.canvas).frame(width: 4.5, height: 10.5)
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(language.localized(
                            english: "Plan to review",
                            traditionalChinese: "待確認整理",
                            simplifiedChinese: "待确认整理",
                            japanese: "確認待ちプラン",
                            korean: "확인할 항목"
                        ))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Self.muted)
                        .lineLimit(1)
                        .fixedSize()
                        if plan.mode == "gemini" {
                            Text(language.localized(
                                english: "AI parsed",
                                traditionalChinese: "AI 辨識",
                                simplifiedChinese: "AI 识别",
                                japanese: "AI 解析",
                                korean: "AI 분석"
                            ))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Self.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Self.surface, in: Capsule())
                            .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))
                            .fixedSize()
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            Image(systemName: sourceSystemImage)
                                .font(.system(size: 10, weight: .semibold))
                            Text(sourceLabel)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(Self.muted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Self.surface, in: Capsule())
                        .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))
                    }
                    Text(plan.headline)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Self.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Thumbnail + concise suggestedSteps
            let steps = Array(plan.suggestedSteps.prefix(3))
            if thumbnailImage != nil || !steps.isEmpty {
                HStack(alignment: .top, spacing: 11) {
                    if let thumbnailImage {
                        Image(uiImage: thumbnailImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 50, height: 62)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Self.hairline, lineWidth: 0.5)
                            )
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                            HStack(alignment: .top, spacing: 7) {
                                Circle()
                                    .fill(Self.ink)
                                    .frame(width: 4, height: 4)
                                    .padding(.top, 5.5)
                                Text(step)
                                    .font(.system(size: 12.5, weight: .regular))
                                    .foregroundStyle(Self.muted)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Self.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Self.hairline, lineWidth: 0.5)
                )
            }

            // Quick intent toggle (想去 / 去過) + 1-line note pill
            if showQuickControls {
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(language.localized(
                                english: "Want to go",
                                traditionalChinese: "想去",
                                simplifiedChinese: "想去",
                                japanese: "行ってみたい",
                                korean: "가고 싶음"
                            ))
                            .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Self.canvas)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Self.ink, in: Capsule())

                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(language.localized(
                                english: "Been here",
                                traditionalChinese: "去過",
                                simplifiedChinese: "去过",
                                japanese: "行ったことがある",
                                korean: "가봤어요"
                            ))
                            .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Self.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                    }
                    .padding(3)
                    .background(Self.surface, in: Capsule())
                    .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        Image(systemName: "plus.bubble")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(language.localized(
                            english: "Add note",
                            traditionalChinese: "補一句備註",
                            simplifiedChinese: "补一句备注",
                            japanese: "メモを追加",
                            korean: "메모 추가"
                        ))
                        .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Self.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Self.surface, in: Capsule())
                    .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))
                }
            }

            // Selectable place list with mustOrderDishes / scheduledTimeText / partySize chips
            if !plan.places.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(plan.places.prefix(4).enumerated()), id: \.offset) { index, place in
                        let isSelected = activeSelection.contains(index)
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(isSelected ? Self.ink : Self.muted)
                                .frame(width: 22, height: 22)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(place.name)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(Self.ink)
                                    .lineLimit(1)

                                let locationText = [place.address, place.city]
                                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .first(where: { !$0.isEmpty }) ?? ""
                                if !locationText.isEmpty {
                                    Text(locationText)
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Self.muted)
                                        .lineLimit(1)
                                }

                                let time = place.scheduledTimeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                                let dishes = Array((place.mustOrderDishes ?? []).prefix(3))
                                if !time.isEmpty || (place.partySize ?? 0) > 0 || !dishes.isEmpty {
                                    HStack(spacing: 5) {
                                        if !time.isEmpty {
                                            HStack(spacing: 3) {
                                                Image(systemName: "clock")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                Text(time)
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .monospacedDigit()
                                            }
                                            .foregroundStyle(Self.canvas)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3.5)
                                            .background(Self.ink, in: Capsule())
                                        }
                                        if let party = place.partySize, party > 0 {
                                            HStack(spacing: 3) {
                                                Image(systemName: "person.2")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                Text(language.localized(
                                                    english: "\(party) ppl",
                                                    traditionalChinese: "\(party) 人",
                                                    simplifiedChinese: "\(party) 人",
                                                    japanese: "\(party)名",
                                                    korean: "\(party)명"
                                                ))
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .monospacedDigit()
                                            }
                                            .foregroundStyle(Self.ink)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3.5)
                                            .background(Self.surface, in: Capsule())
                                            .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))
                                        }
                                        ForEach(dishes, id: \.self) { dish in
                                            Text(dish)
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(Self.ink)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3.5)
                                                .background(Self.surface, in: Capsule())
                                                .overlay(Capsule().stroke(Self.hairline, lineWidth: 0.5))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                            Spacer(minLength: 2)
                        }
                        .padding(11)
                        .background(Self.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(isSelected ? Self.ink.opacity(0.28) : Self.hairline, lineWidth: isSelected ? 1 : 0.5)
                        )
                    }
                }
            }

            // 2-button monochrome bottom bar: 編輯 + 確認儲存
            if showActionBar {
                HStack(spacing: 10) {
                    Text(language.localized(
                        english: "Edit",
                        traditionalChinese: "編輯",
                        simplifiedChinese: "编辑",
                        japanese: "編集",
                        korean: "편집"
                    ))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Self.ink)
                    .frame(minWidth: 88, minHeight: 46)
                    .padding(.horizontal, 14)
                    .background(Self.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Self.hairline, lineWidth: 0.5)
                    )

                    let countSuffix = plan.places.count > 1 ? " (\(activeSelection.count))" : ""
                    Text(language.localized(
                        english: "Confirm & Save",
                        traditionalChinese: "確認儲存",
                        simplifiedChinese: "确认保存",
                        japanese: "確認して保存",
                        korean: "확인 후 저장"
                    ) + countSuffix)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Self.canvas)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Self.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(Self.canvas, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Self.hairline, lineWidth: 0.5)
        )
        .preferredColorScheme(.light)
    }
}
