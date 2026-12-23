import Foundation
import Security

/// A revocable analysis-only session. Never contains the user's Privy or model keys.
struct ShareAnalysisCredential: Codable, Equatable, Sendable {
    var token: String
    var ownerSubject: String
    var expiresAt: Date
    var apiBaseURL: String

    func isUsable(at now: Date = Date()) -> Bool {
        !token.isEmpty && !ownerSubject.isEmpty && expiresAt > now &&
            URL(string: apiBaseURL)?.scheme == "https"
    }
}

/// Binds newly captured share data to the active app account, independently of
/// the optional analysis-only credential. An explicit nil snapshot stays signed
/// out; it must never be rebound to an account that signs in during parsing.
struct ShareOwnerSnapshot: Sendable {
    let ownerSubject: String?

    init(cachedActiveOwner: String?) {
        ownerSubject = cachedActiveOwner.flatMap { $0.isEmpty ? nil : $0 }
    }

    func validate(cachedActiveOwner: String?, credential: ShareAnalysisCredential?) throws {
        do {
            try SaveActiveOwnerSnapshot(ownerSubject: ownerSubject)
                .revalidate(currentOwner: cachedActiveOwner)
        } catch {
            throw ShareAnalysisError.sessionChanged
        }
        guard credential == nil || credential?.ownerSubject == ownerSubject else {
            throw ShareAnalysisError.sessionChanged
        }
    }

    /// Validate the exact credential that will be sent, rather than a separate
    /// keychain read which may belong to the previous account.
    func validatedAnalysisCredential(
        cachedActiveOwner: String?, credential: ShareAnalysisCredential?
    ) throws -> ShareAnalysisCredential {
        try validate(cachedActiveOwner: cachedActiveOwner, credential: credential)
        guard let credential, credential.isUsable() else {
            throw ShareAnalysisError.sessionUnavailable
        }
        return credential
    }

    /// Only newly captured input is stamped. Existing queue/vault rows are not
    /// passed here, and a candidate already owned by another account is rejected.
    func ownerForNewItem(existingOwner: String?) throws -> String? {
        guard existingOwner == nil || existingOwner == ownerSubject else {
            throw ShareAnalysisError.sessionChanged
        }
        return ownerSubject
    }
}

enum ShareAnalysisKeychain {
#if DEBUG
    static var usesTestStore = false
    static var testStore: ShareAnalysisCredential?
#endif

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.wanderly.share-analysis",
         kSecAttrAccount as String: "active-session",
         kSecAttrAccessGroup as String: "JC6858UYM9.group.com.wanderly.app",
         kSecUseDataProtectionKeychain as String: true]
    }

    static func read() -> ShareAnalysisCredential? {
#if DEBUG
        if usesTestStore { return testStore }
#endif
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(ShareAnalysisCredential.self, from: data)
    }

    static func write(_ credential: ShareAnalysisCredential) throws {
#if DEBUG
        if usesTestStore {
            testStore = credential
            return
        }
#endif
        let data = try JSONEncoder().encode(credential)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ShareAnalysisError.sessionUnavailable }
    }

    static func clear() {
#if DEBUG
        if usesTestStore {
            testStore = nil
            return
        }
#endif
        SecItemDelete(query as CFDictionary)
    }
}

nonisolated enum SaveSharedAIConsent {
    static let defaultsKey = "savvy.ai.third_party_data_consent.v1"

    static var appGroupDefaults: UserDefaults? {
        UserDefaults(suiteName: SAVEProductionConfig.appGroupSuiteName)
    }

    static func isGranted(in defaults: UserDefaults? = appGroupDefaults) -> Bool {
        defaults?.bool(forKey: defaultsKey) ?? false
    }

    static func setGranted(_ granted: Bool, in defaults: UserDefaults? = appGroupDefaults) {
        defaults?.set(granted, forKey: defaultsKey)
    }
}

enum ShareAnalysisError: LocalizedError {
    case sessionUnavailable, sessionChanged, serviceUnavailable, noPlaceEvidence, analysisFailed
    case usageLimit, analysisInProgress, idempotencyConflict, timedOut, networkUnavailable, aiConsentRequired
    case sourceUnavailable(reason: String?)

    /// Retrying cannot repair missing evidence, an exhausted allowance, unconsented AI, or a stale session.
    var offersImmediateRetry: Bool {
        switch self {
        case .sourceUnavailable, .noPlaceEvidence, .usageLimit, .sessionUnavailable, .sessionChanged, .aiConsentRequired, .idempotencyConflict:
            return false
        case .serviceUnavailable, .analysisFailed, .analysisInProgress, .timedOut, .networkUnavailable:
            return true
        }
    }

}

nonisolated enum ShareExtensionLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case japanese = "ja"
    case korean = "ko"

    static func current(preferredLanguages: [String] = Locale.preferredLanguages) -> ShareExtensionLanguage {
        let supported = Self.allCases.map(\.rawValue)
        let resolved = Bundle.preferredLocalizations(from: supported, forPreferences: preferredLanguages).first
        return ShareExtensionLanguage(rawValue: resolved ?? "") ?? .english
    }

    func localized(
        english: String,
        traditionalChinese: String,
        simplifiedChinese: String,
        japanese: String,
        korean: String
    ) -> String {
        switch self {
        case .english: return english
        case .traditionalChinese: return traditionalChinese
        case .simplifiedChinese: return simplifiedChinese
        case .japanese: return japanese
        case .korean: return korean
        }
    }
}

extension ShareAnalysisError {
    var errorDescription: String? {
        let language = ShareExtensionLanguage.current()
        switch self {
        case .sessionUnavailable:
            return language.localized(
                english: "Open Savvy and sign in, then share again. You can also keep this link for later.",
                traditionalChinese: "請先開啟 Savvy 登入，再回來分享。也可以先保存這個連結。",
                simplifiedChinese: "请先打开 Savvy 登录，再回来分享。也可以先保存这个链接。",
                japanese: "Savvy を開いてサインインしてから、もう一度共有してください。このリンクだけ先に残しておくこともできます。",
                korean: "Savvy를 열어 로그인한 뒤 다시 공유해 주세요. 이 링크를 먼저 보관해 둘 수도 있어요."
            )
        case .sessionChanged:
            return language.localized(
                english: "Your account changed. Share again to save to the current account.",
                traditionalChinese: "帳號已變更，請重新分享以保存在目前帳號。",
                simplifiedChinese: "账号已变更，请重新分享以保存到当前账号。",
                japanese: "アカウントが切り替わりました。現在のアカウントに保存するにはもう一度共有してください。",
                korean: "계정이 변경되었습니다. 현재 계정에 저장하려면 다시 공유해 주세요."
            )
        case .aiConsentRequired:
            return language.localized(
                english: "AI analysis is off. Open Savvy to review Google Gemini data sharing, or save this link as a local clue.",
                traditionalChinese: "AI 分析目前未開啟。請開啟 Savvy 確認 Google Gemini 資料分享設定，或先將此連結存為本機線索。",
                simplifiedChinese: "AI 分析当前未开启。请打开 Savvy 确认 Google Gemini 数据共享设置，或先将此链接存为本地线索。",
                japanese: "AI 解析がオフです。Savvy を開いて Google Gemini のデータ共有を確認するか、このリンクをローカルの手がかりとして保存できます。",
                korean: "AI 분석이 꺼져 있어요. Savvy에서 Google Gemini 데이터 공유 설정을 확인하거나 이 링크를 로컬 단서로 저장할 수 있어요."
            )
        case .serviceUnavailable, .analysisFailed:
            return language.localized(
                english: "Analysis is temporarily unavailable. Retry or keep the source.",
                traditionalChinese: "分析暫時無法完成。請重試，或先保存來源。",
                simplifiedChinese: "分析暂时无法完成。请重试，或先保存来源。",
                japanese: "現在解析を完了できません。再試行するか、元情報を保存してください。",
                korean: "지금은 분석을 완료할 수 없습니다. 다시 시도하거나 출처를 먼저 보관해 주세요."
            )
        case .noPlaceEvidence:
            return language.localized(
                english: "No exact place could be verified this time. Retry or keep the source.",
                traditionalChinese: "這次未能核對到確切地點。可重試，或先保存來源。",
                simplifiedChinese: "这次未能核对到确切地点。可以重试，或先保存来源。",
                japanese: "今回は正確な場所を特定できませんでした。再試行するか、元情報を保存してください。",
                korean: "이번에는 정확한 장소를 확인하지 못했어요. 다시 시도하거나 출처를 먼저 보관해 주세요."
            )
        case .usageLimit:
            return language.localized(
                english: "The analysis usage limit has been reached. Keep the source and try again later.",
                traditionalChinese: "目前已達分析用量上限。請先保存來源，稍後再試。",
                simplifiedChinese: "目前已达分析用量上限。请先保存来源，稍后再试。",
                japanese: "解析の利用上限に達しました。元情報を保存して、後ほどもう一度お試しください。",
                korean: "분석 사용량 한도에 도달했습니다. 출처를 먼저 보관하고 나중에 다시 시도해 주세요."
            )
        case .analysisInProgress:
            return language.localized(
                english: "This analysis is still in progress. Retry shortly or keep the source.",
                traditionalChinese: "這次分析仍在處理中。請稍後重試，或先保存來源。",
                simplifiedChinese: "此次分析仍在处理中。请稍后重试，或先保存来源。",
                japanese: "この解析はまだ処理中です。少ししてから再試行するか、元情報を保存してください。",
                korean: "이 분석은 아직 진행 중입니다. 잠시 후 다시 시도하거나 출처를 먼저 보관해 주세요."
            )
        case .idempotencyConflict:
            return language.localized(
                english: "A different background analysis request already used this key. Share again to retry.",
                traditionalChinese: "背景解析請求識別碼衝突，請重新分享再試。",
                simplifiedChinese: "后台解析请求标识冲突，请重新分享再试。",
                japanese: "バックグラウンド解析の識別キーが競合しました。もう一度共有してください。",
                korean: "백그라운드 분석 요청 키가 충돌했어요. 다시 공유해 주세요."
            )
        case .timedOut:
            return language.localized(
                english: "The analysis request timed out. Retry to retrieve the result or keep the source.",
                traditionalChinese: "分析等待逾時。請重試以取得結果，或先保存來源。",
                simplifiedChinese: "分析等待超时。请重试以获取结果，或先保存来源。",
                japanese: "解析がタイムアウトしました。再試行して結果を取得するか、元情報を保存してください。",
                korean: "분석 요청 시간이 초과되었습니다. 다시 시도하거나 출처를 먼저 보관해 주세요."
            )
        case .networkUnavailable:
            return language.localized(
                english: "The connection was interrupted. Check your network and retry, or keep the source.",
                traditionalChinese: "連線中斷。請檢查網路後重試，或先保存來源。",
                simplifiedChinese: "连接中断。请检查网络后重试，或先保存来源。",
                japanese: "通信が途切れました。ネットワークを確認して再試行するか、元情報を保存してください。",
                korean: "연결이 끊어졌습니다. 네트워크를 확인한 뒤 다시 시도하거나 출처를 먼저 보관해 주세요."
            )
        case .sourceUnavailable(let reason):
            switch reason {
            case "login_required":
                return language.localized(
                    english: "The source platform requires a login, so the post could not be read. Keep the source, then add its caption or address in Savvy.",
                    traditionalChinese: "Instagram 等來源平台要求登入，暫時讀不到貼文內容。請先保存來源，再於 Savvy 補上貼文文字或地址。",
                    simplifiedChinese: "Instagram 等来源平台要求登录，暂时读不到帖子内容。请先保存来源，再在 Savvy 中补上帖子文字或地址。",
                    japanese: "元のプラットフォームでログインが必要なため投稿を読み込めませんでした。元情報を保存し、Savvy で本文や住所を追加してください。",
                    korean: "출처 플랫폼에서 로그인이 필요해 게시물을 읽을 수 없습니다. 출처를 먼저 보관한 뒤 Savvy에서 본문이나 주소를 추가해 주세요."
                )
            case "expired":
                return language.localized(
                    english: "The source link has expired or its content was removed. Keep the source, then add its caption or address in Savvy.",
                    traditionalChinese: "來源連結已失效或內容已移除。請先保存來源，再於 Savvy 補上貼文文字或地址。",
                    simplifiedChinese: "来源链接已失效或内容已移除。请先保存来源，再在 Savvy 中补上帖子文字或地址。",
                    japanese: "リンクの有効期限が切れたか、投稿が削除されています。元情報を保存し、Savvy で本文や住所を追加してください。",
                    korean: "출처 링크가 만료되었거나 콘텐츠가 삭제되었습니다. 출처를 먼저 보관한 뒤 Savvy에서 본문이나 주소를 추가해 주세요."
                )
            case "source_out_of_bounds":
                return language.localized(
                    english: "The post exceeds the analysis text limit. Keep the source, then add a shorter original caption or address in Savvy.",
                    traditionalChinese: "貼文文字超過分析長度上限。請先保存來源，再於 Savvy 補上較短的原文或地址。",
                    simplifiedChinese: "帖子文字超过分析长度上限。请先保存来源，再在 Savvy 中补上较短的原文或地址。",
                    japanese: "投稿文が解析の上限文字数を超えています。元情報を保存し、Savvy で短めの本文や住所を追加してください。",
                    korean: "게시물 길이가 분석 한도를 초과했습니다. 출처를 먼저 보관한 뒤 Savvy에서 더 짧은 본문이나 주소를 추가해 주세요."
                )
            default:
                return language.localized(
                    english: "There is not enough readable post content. Keep the source, then add its caption or address in Savvy.",
                    traditionalChinese: "暫時讀不到足夠的貼文內容。請先保存來源，再於 Savvy 補上貼文文字或地址。",
                    simplifiedChinese: "暂时读不到足够的帖子内容。请先保存来源，再在 Savvy 中补上帖子文字或地址。",
                    japanese: "読み取れる投稿内容が十分ではありません。元情報を保存し、Savvy で本文や住所を追加してください。",
                    korean: "읽을 수 있는 게시물 내용이 충분하지 않습니다. 출처를 먼저 보관한 뒤 Savvy에서 본문이나 주소를 추가해 주세요."
                )
            }
        }
    }
}

nonisolated struct ShareDeliveryLink: Codable, Equatable, Sendable {
    var provider: String
    var url: String
}

nonisolated struct ShareOpeningPeriod: Codable, Equatable, Hashable, Sendable {
    var day: Int
    var openMinutes: Int
    var closeMinutes: Int
}

nonisolated struct ShareQuickFacts: Codable, Equatable, Sendable {
    var priceSummary: String? = nil
    var priceSource: String? = nil
    var openNow: Bool? = nil
    var hoursSummary: String? = nil
    var weekdayHours: [String]? = nil
    var openingPeriods: [ShareOpeningPeriod]? = nil
    var reservable: Bool? = nil
    var websiteUrl: String? = nil
    var bookingUrl: String? = nil
    var bookingProvider: String? = nil
    var phoneNumber: String? = nil
    var mapsUrl: String? = nil
    var deliveryLinks: [ShareDeliveryLink]? = nil
    var alreadySaved: Bool? = nil
    var needsBranchConfirmation: Bool? = nil
}

nonisolated enum ShareSuggestedAction: String, Codable, Equatable, Sendable {
    case saveReview = "save_review"
    case saveSource = "save_source"
    case openBooking = "open_booking"
    case callPlace = "call_place"
    case openDelivery = "open_delivery"
}

nonisolated struct ShareQuickFactChip: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case price
        case openStatus
        case alreadySaved
        case branchConfirmation
    }

    let id: String
    let kind: Kind
    let text: String
    let sourceLabel: String?
    let systemImage: String
    let isProminent: Bool

    var displayText: String {
        if let sourceLabel, !sourceLabel.isEmpty {
            return "\(text) · \(sourceLabel)"
        }
        return text
    }
}

nonisolated enum ShareQuickFactsPresenter {
    static var defaultLanguage: ShareExtensionLanguage {
        .current()
    }

    /// Honest source attribution for quick facts. Never fabricates a source when absent or unknown.
    static func sourceLabel(
        for priceSource: String?,
        needsBranchConfirmation: Bool = false,
        language: ShareExtensionLanguage = defaultLanguage
    ) -> String? {
        guard let normalized = priceSource?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return nil
        }
        switch normalized {
        case "screenshot":
            return language.localized(
                english: "Screenshot menu",
                traditionalChinese: "截圖菜單",
                simplifiedChinese: "截图菜单",
                japanese: "スクショメニュー",
                korean: "스크린샷 메뉴"
            )
        case "caption":
            return language.localized(
                english: "Public post",
                traditionalChinese: "公開貼文",
                simplifiedChinese: "公开帖子",
                japanese: "公開投稿",
                korean: "공개 게시물"
            )
        case "places":
            if needsBranchConfirmation {
                return language.localized(
                    english: "Google Places (confirm branch)",
                    traditionalChinese: "Google Places（待確認分店）",
                    simplifiedChinese: "Google Places（待确认分店）",
                    japanese: "Google Places（店舗要確認）",
                    korean: "Google Places(지점 확인 필요)"
                )
            }
            return "Google Places"
        default:
            return nil
        }
    }

    static func sourceLabel(
        for priceSource: String?,
        needsBranchConfirmation: Bool = false,
        isChinese: Bool
    ) -> String? {
        sourceLabel(
            for: priceSource,
            needsBranchConfirmation: needsBranchConfirmation,
            language: isChinese ? .traditionalChinese : .english
        )
    }

    static func chips(
        for facts: ShareQuickFacts?,
        language: ShareExtensionLanguage = defaultLanguage
    ) -> [ShareQuickFactChip] {
        guard let facts else { return [] }
        let needsBranch = facts.needsBranchConfirmation == true
        var result: [ShareQuickFactChip] = []
        var placesSourceShownWithBranch = false

        if let rawPrice = facts.priceSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPrice.isEmpty {
            let source = sourceLabel(
                for: facts.priceSource,
                needsBranchConfirmation: needsBranch,
                language: language
            )
            if facts.priceSource?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "places",
               needsBranch {
                placesSourceShownWithBranch = true
            }
            result.append(ShareQuickFactChip(
                id: "price",
                kind: .price,
                text: rawPrice,
                sourceLabel: source,
                systemImage: "dollarsign.circle",
                isProminent: false
            ))
        }

        if let openNow = facts.openNow {
            result.append(ShareQuickFactChip(
                id: "open_status",
                kind: .openStatus,
                text: openNow
                    ? language.localized(
                        english: "Open now",
                        traditionalChinese: "營業中",
                        simplifiedChinese: "营业中",
                        japanese: "営業中",
                        korean: "영업 중"
                    )
                    : language.localized(
                        english: "Closed now",
                        traditionalChinese: "目前休息",
                        simplifiedChinese: "当前休息",
                        japanese: "営業時間外",
                        korean: "영업 종료"
                    ),
                sourceLabel: nil,
                systemImage: openNow ? "clock.fill" : "clock",
                isProminent: openNow
            ))
        }

        if facts.alreadySaved == true {
            result.append(ShareQuickFactChip(
                id: "already_saved",
                kind: .alreadySaved,
                text: language.localized(
                    english: "Already saved",
                    traditionalChinese: "已收藏",
                    simplifiedChinese: "已收藏",
                    japanese: "保存済み",
                    korean: "저장됨"
                ),
                sourceLabel: nil,
                systemImage: "checkmark.circle.fill",
                isProminent: false
            ))
        }

        if needsBranch {
            let text: String
            if placesSourceShownWithBranch {
                text = language.localized(
                    english: "Confirm branch",
                    traditionalChinese: "待確認分店",
                    simplifiedChinese: "待确认分店",
                    japanese: "店舗を要確認",
                    korean: "지점 확인 필요"
                )
            } else {
                text = language.localized(
                    english: "Google Places (confirm branch)",
                    traditionalChinese: "Google Places（待確認分店）",
                    simplifiedChinese: "Google Places（待确认分店）",
                    japanese: "Google Places（店舗要確認）",
                    korean: "Google Places(지점 확인 필요)"
                )
            }
            result.append(ShareQuickFactChip(
                id: "branch_confirmation",
                kind: .branchConfirmation,
                text: text,
                sourceLabel: nil,
                systemImage: "mappin.and.ellipse",
                isProminent: false
            ))
        }

        return result
    }

    static func chips(
        for facts: ShareQuickFacts?,
        isChinese: Bool
    ) -> [ShareQuickFactChip] {
        chips(for: facts, language: isChinese ? .traditionalChinese : .english)
    }

    static func hoursSubtitle(for facts: ShareQuickFacts?) -> String? {
        guard let raw = facts?.hoursSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    /// Extracts explicit price or minimum-spend text from local screenshot OCR lines,
    /// always attributing `priceSource = "screenshot"`. Returns nil when no price appears.
    static func screenshotQuickFacts(fromOCRLines lines: [String]) -> ShareQuickFacts? {
        let joined = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard !joined.isEmpty else { return nil }

        let patterns = [
            #"低消[^\n，,。；;]{1,18}"#,
            #"(?:NT\$|NTD|TWD|USD|JPY|HKD|¥|￥|\$)\s*\d[\d,]*(?:\s*[-–~]\s*(?:NT\$|NTD|TWD|USD|JPY|HKD|¥|￥|\$)?\s*\d[\d,]*)?\+?"#,
        ]
        for pattern in patterns {
            if let range = joined.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let matched = String(joined[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !matched.isEmpty {
                    return ShareQuickFacts(priceSummary: matched, priceSource: "screenshot")
                }
            }
        }
        return nil
    }
}

nonisolated struct ShareHandoffAction: Identifiable, Equatable, Sendable {
    enum Payload: Equatable, Sendable {
        case openSafari(URL)
        case callPhone(url: URL, displayNumber: String)
        case openDelivery([ShareDeliveryLink])
    }

    let action: ShareSuggestedAction
    let title: String
    let systemImage: String
    let payload: Payload

    var id: String { action.rawValue }
}

nonisolated enum ShareHandoffResolver {
    static let maxActions = 3

    /// Accepts only `https` URLs with a valid host and no embedded credentials.
    static func sanitizedHTTPSURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              components.user == nil,
              components.password == nil,
              let url = components.url else {
            return nil
        }
        return url
    }

    /// Accepts only clean phone numbers containing `+` (optional leading only), ASCII digits,
    /// and standard separators (` `, `-`, `(`, `)`, `.`), with 6...20 digits total.
    static func sanitizedTelURL(_ raw: String?) -> URL? {
        guard let dialable = sanitizedDialablePhone(raw) else { return nil }
        return URL(string: "tel://\(dialable)")
    }

    static func sanitizedPhoneDisplay(_ raw: String?) -> String? {
        guard let raw, sanitizedDialablePhone(raw) != nil else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func sanitizedDialablePhone(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let allowedSeparators: Set<Character> = [" ", "-", "(", ")", "."]
        var dialable = ""
        var digitCount = 0

        for scalar in trimmed.unicodeScalars {
            let char = Character(scalar)
            if scalar.value >= 48 && scalar.value <= 57 {
                dialable.append(char)
                digitCount += 1
            } else if char == "+" {
                guard dialable.isEmpty else { return nil }
                dialable.append(char)
            } else if allowedSeparators.contains(char) {
                continue
            } else {
                return nil
            }
        }

        guard digitCount >= 6, digitCount <= 20 else { return nil }
        return dialable
    }

    static func sanitizedDeliveryLinks(from facts: ShareQuickFacts?) -> [ShareDeliveryLink] {
        guard let links = facts?.deliveryLinks, !links.isEmpty else { return [] }
        var seenProviders: Set<String> = []
        var sanitized: [ShareDeliveryLink] = []
        for link in links {
            let provider = link.provider.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !provider.isEmpty,
                  let validURL = sanitizedHTTPSURL(link.url) else { continue }
            let key = provider.lowercased()
            guard seenProviders.insert(key).inserted else { continue }
            sanitized.append(ShareDeliveryLink(provider: provider, url: validURL.absoluteString))
        }
        return sanitized
    }

    static func deliveryProviderDisplayName(_ provider: String) -> String {
        let trimmed = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "ubereats", "uber_eats", "uber eats":
            return "Uber Eats"
        case "foodpanda":
            return "foodpanda"
        default:
            return trimmed
        }
    }

    static func bookingTargetURL(from facts: ShareQuickFacts?) -> URL? {
        sanitizedHTTPSURL(facts?.bookingUrl)
            ?? sanitizedHTTPSURL(facts?.websiteUrl)
            ?? sanitizedHTTPSURL(facts?.mapsUrl)
    }

    static func hasDirectBooking(in facts: ShareQuickFacts?) -> Bool {
        sanitizedHTTPSURL(facts?.bookingUrl) != nil
    }

    /// Resolves up to 3 actions (1 primary + up to 2 secondary).
    /// Unsupported and legacy trip-planning actions are always excluded.
    static func resolveActions(
        suggestedActions: [String]?,
        quickFacts: ShareQuickFacts?,
        isSourceOnly: Bool
    ) -> [ShareSuggestedAction] {
        let primary: ShareSuggestedAction = isSourceOnly ? .saveSource : .saveReview
        guard !isSourceOnly else { return [primary] }

        var secondaries: [ShareSuggestedAction] = []
        func appendSecondary(_ action: ShareSuggestedAction) {
            guard secondaries.count < maxActions - 1, !secondaries.contains(action) else { return }
            switch action {
            case .saveReview, .saveSource:
                return
            case .openBooking:
                guard bookingTargetURL(from: quickFacts) != nil else { return }
            case .callPlace:
                guard sanitizedTelURL(quickFacts?.phoneNumber) != nil else { return }
            case .openDelivery:
                guard !sanitizedDeliveryLinks(from: quickFacts).isEmpty else { return }
            }
            secondaries.append(action)
        }

        if let rawActions = suggestedActions {
            for raw in rawActions {
                guard let action = ShareSuggestedAction(rawValue: raw) else { continue }
                appendSecondary(action)
            }
            return [primary] + secondaries
        }

        if sanitizedHTTPSURL(quickFacts?.bookingUrl) != nil
            || sanitizedHTTPSURL(quickFacts?.websiteUrl) != nil
            || (quickFacts?.reservable == true && sanitizedHTTPSURL(quickFacts?.mapsUrl) != nil) {
            appendSecondary(.openBooking)
        }
        if sanitizedTelURL(quickFacts?.phoneNumber) != nil {
            appendSecondary(.callPlace)
        }
        if !sanitizedDeliveryLinks(from: quickFacts).isEmpty {
            appendSecondary(.openDelivery)
        }
        return [primary] + secondaries
    }

    static func secondaryHandoffActions(
        suggestedActions: [String]?,
        quickFacts: ShareQuickFacts?,
        isSourceOnly: Bool,
        language: ShareExtensionLanguage = ShareQuickFactsPresenter.defaultLanguage
    ) -> [ShareHandoffAction] {
        let resolved = resolveActions(
            suggestedActions: suggestedActions,
            quickFacts: quickFacts,
            isSourceOnly: isSourceOnly
        )
        return resolved.compactMap { action in
            switch action {
            case .saveReview, .saveSource:
                return nil
            case .openBooking:
                guard let url = bookingTargetURL(from: quickFacts) else { return nil }
                let isBookingIntent = hasDirectBooking(in: quickFacts) || quickFacts?.reservable == true
                return ShareHandoffAction(
                    action: .openBooking,
                    title: isBookingIntent
                        ? language.localized(
                            english: "Book table",
                            traditionalChinese: "去訂位",
                            simplifiedChinese: "去预订",
                            japanese: "席を予約",
                            korean: "예약하기"
                        )
                        : language.localized(
                            english: "Website / Book",
                            traditionalChinese: "看官網 / 訂位",
                            simplifiedChinese: "看官网 / 预订",
                            japanese: "公式サイト / 予約",
                            korean: "웹사이트 / 예약"
                        ),
                    systemImage: isBookingIntent ? "calendar.badge.clock" : "safari",
                    payload: .openSafari(url)
                )
            case .callPlace:
                guard let telURL = sanitizedTelURL(quickFacts?.phoneNumber),
                      let display = sanitizedPhoneDisplay(quickFacts?.phoneNumber) else { return nil }
                return ShareHandoffAction(
                    action: .callPlace,
                    title: quickFacts?.reservable == true
                        ? language.localized(
                            english: "Call to reserve",
                            traditionalChinese: "撥打電話訂位",
                            simplifiedChinese: "致电预订",
                            japanese: "電話で予約",
                            korean: "전화로 예약"
                        )
                        : language.localized(
                            english: "Call place",
                            traditionalChinese: "撥打電話",
                            simplifiedChinese: "拨打电话",
                            japanese: "電話をかける",
                            korean: "전화 걸기"
                        ),
                    systemImage: "phone.fill",
                    payload: .callPhone(url: telURL, displayNumber: display)
                )
            case .openDelivery:
                let links = sanitizedDeliveryLinks(from: quickFacts)
                guard !links.isEmpty else { return nil }
                return ShareHandoffAction(
                    action: .openDelivery,
                    title: language.localized(
                        english: "Find on delivery",
                        traditionalChinese: "外送找這家",
                        simplifiedChinese: "外卖找这家",
                        japanese: "デリバリーで探す",
                        korean: "배달 앱에서 찾기"
                    ),
                    systemImage: "bag.fill",
                    payload: .openDelivery(links)
                )
            }
        }
    }

    static func secondaryHandoffActions(
        suggestedActions: [String]?,
        quickFacts: ShareQuickFacts?,
        isSourceOnly: Bool,
        isChinese: Bool
    ) -> [ShareHandoffAction] {
        secondaryHandoffActions(
            suggestedActions: suggestedActions,
            quickFacts: quickFacts,
            isSourceOnly: isSourceOnly,
            language: isChinese ? .traditionalChinese : .english
        )
    }
}

struct ShareAnalysisCandidate: Decodable, Equatable, Sendable {
    var name: String
    var address: String
    var latitude: Double?
    var longitude: Double?
    var placeId: String?
    var types: [String]?
    var evidence: [String]
    var confidence: Double
    var missingInfo: [String]
    var coordinateSystem: String? = nil
    var locationProvider: String? = nil
    var providerPlaceId: String? = nil
    var providerMapUrl: String? = nil
    var quickFacts: ShareQuickFacts? = nil
    var suggestedActions: [String]? = nil
    var dishes: [String]? = nil

    var sanitizedDishes: [String] {
        guard let raw = dishes, !raw.isEmpty else { return [] }
        let normalizedVenueName = Self.normalizedDishComparisonKey(name)
        var seen: Set<String> = []
        var result: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 80 else { continue }
            guard !Self.containsDisallowedDishContent(trimmed) else { continue }
            let key = Self.normalizedDishComparisonKey(trimmed)
            guard !key.isEmpty, key != normalizedVenueName else { continue }
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
            if result.count >= 8 { break }
        }
        return result
    }

    private static func normalizedDishComparisonKey(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .lowercased()
            .replacingOccurrences(of: "臺", with: "台")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    private static func containsDisallowedDishContent(_ value: String) -> Bool {
        if value.contains("<") || value.contains(">") { return true }
        let lower = value.lowercased()
        if lower.contains("http://") || lower.contains("https://") || lower.contains("javascript:") || lower.contains("data:") {
            return true
        }
        for scalar in value.unicodeScalars {
            let v = scalar.value
            if v <= 0x1F || v == 0x7F
                || (v >= 0x200B && v <= 0x200F)
                || (v >= 0x202A && v <= 0x202E)
                || (v >= 0x2066 && v <= 0x2069) {
                return true
            }
        }
        return false
    }

    var isVerified: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let placeId, !placeId.isEmpty, let latitude, let longitude else { return false }
        return latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }

    var category: String {
        let types = types ?? []
        if types.contains("cafe") { return "cafe" }
        if types.contains("restaurant") || types.contains("food") { return "food" }
        if types.contains("lodging") { return "stay" }
        if types.contains("bar") { return "bar" }
        if types.contains("store") || types.contains("shopping_mall") { return "shopping" }
        return "attraction"
    }
}

struct ShareAnalysisResponse: Decodable, Sendable {
    struct Receipt: Decodable, Sendable {
        struct FailureReason: Decodable, Sendable {
            var kind: String
            var reason: String?
        }
        var failureReason: FailureReason?
    }
    var ownerSubject: String
    var candidates: [ShareAnalysisCandidate]
    var semanticStatus: String?
    var receipt: Receipt?
    var quickFacts: ShareQuickFacts? = nil
    var suggestedActions: [String]? = nil
    var pendingError: ShareAnalysisError {
        guard let failure = receipt?.failureReason, failure.kind == "insufficient_source" else {
            return .serviceUnavailable
        }
        return .sourceUnavailable(reason: failure.reason)
    }
    enum CodingKeys: String, CodingKey {
        case ownerSubject = "owner_subject"
        case candidates, semanticStatus, receipt, quickFacts, suggestedActions
    }
}

struct ShareAsyncJobEnqueueResponse: Codable, Equatable, Sendable {
    var jobId: String
    var status: String
    var deduped: Bool?
}

nonisolated enum ShareAsyncJobStatus: String, Codable, Equatable, Sendable {
    case queued
    case processing
    case readyForReview = "ready_for_review"
    case failed
}

struct ShareAsyncJobStatusResponse: Decodable, Sendable {
    struct ResultPayload: Decodable, Sendable {
        var ownerSubject: String?
        var candidates: [ShareAnalysisCandidate]?
        var receipt: ShareAnalysisResponse.Receipt?
        var suggestedActions: [String]?

        enum CodingKeys: String, CodingKey {
            case ownerSubject = "owner_subject"
            case candidates, receipt, suggestedActions
        }
    }

    var jobId: String
    var status: String
    var sourceUrl: String?
    var caption: String?
    var placeCount: Int?
    var candidates: [ShareAnalysisCandidate]?
    var receipt: ShareAnalysisResponse.Receipt?
    var semanticStatus: String?
    var quickFacts: ShareQuickFacts?
    var suggestedActions: [String]?
    var resultPayload: ResultPayload?
    var errorCode: String?
    var deepLink: String?
    var createdAt: String?
    var updatedAt: String?

    var parsedStatus: ShareAsyncJobStatus? {
        ShareAsyncJobStatus(rawValue: status)
    }

    var resolvedCandidates: [ShareAnalysisCandidate] {
        if let candidates, !candidates.isEmpty {
            return candidates
        }
        return resultPayload?.candidates ?? []
    }

    var resolvedOwnerSubject: String? {
        resultPayload?.ownerSubject
    }

    var resolvedSuggestedActions: [String]? {
        suggestedActions ?? resultPayload?.suggestedActions
    }
}

nonisolated enum ShareAsyncJobDeepLink {
    static let host = "review-job"

    /// Strictly parses `savvy://review-job/<uuid>` (or supported custom scheme).
    /// Rejects missing host, wrong host, embedded credentials, extra path segments,
    /// or non-UUID job identifiers.
    static func jobID(from url: URL) -> String? {
        guard SAVEProductionConfig.supportsCustomURLScheme(url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host?.lowercased() == host,
              components.user == nil,
              components.password == nil,
              components.port == nil else {
            return nil
        }
        let rawPath = components.path
        guard rawPath.hasPrefix("/") else { return nil }
        let segments = rawPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count == 1 else { return nil }
        let candidate = String(segments[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, let uuid = UUID(uuidString: candidate) else {
            return nil
        }
        return uuid.uuidString.lowercased()
    }

    static func url(for jobID: String) -> URL? {
        guard let uuid = UUID(uuidString: jobID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return URL(string: "savvy://\(host)/\(uuid.uuidString.lowercased())")
    }
}

/// Lightweight App Group handoff cache exposing the active collaborative list's
/// share link scoped to its authenticated owner (no PII) so the Share Extension
/// can offer 1-tap partner sharing without leaking across accounts.
nonisolated struct SharePartnerListSummary: Codable, Equatable, Sendable {
    var ownerSubject: String
    var listTitle: String
    var shareURL: String
}

nonisolated enum SharePartnerHandoffCache {
    static let defaultsKey = "savvy.share.partnerListSummary.v1"

    static var appGroupDefaults: UserDefaults? {
        UserDefaults(suiteName: SAVEProductionConfig.appGroupSuiteName)
    }

    static func load(
        forOwner expectedOwner: String?,
        in defaults: UserDefaults? = appGroupDefaults
    ) -> SharePartnerListSummary? {
        let normalizedOwner = expectedOwner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !normalizedOwner.isEmpty,
              let data = defaults?.data(forKey: defaultsKey),
              let summary = try? JSONDecoder().decode(SharePartnerListSummary.self, from: data),
              summary.ownerSubject.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedOwner,
              !summary.listTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ShareHandoffResolver.sanitizedHTTPSURL(summary.shareURL) != nil else {
            return nil
        }
        return summary
    }

    static func save(_ summary: SharePartnerListSummary?, in defaults: UserDefaults? = appGroupDefaults) {
        guard let summary,
              !summary.ownerSubject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !summary.listTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ShareHandoffResolver.sanitizedHTTPSURL(summary.shareURL) != nil,
              let data = try? JSONEncoder().encode(summary) else {
            defaults?.removeObject(forKey: defaultsKey)
            return
        }
        defaults?.set(data, forKey: defaultsKey)
    }

    static func clear(in defaults: UserDefaults? = appGroupDefaults) {
        defaults?.removeObject(forKey: defaultsKey)
    }
}

struct ShareAnalysisClient: Sendable {
    var session: URLSession = .shared
    var aiConsentCheck: (@Sendable () -> Bool)? = nil

    /// App Group-scoped background URLSessionConfiguration for Share Extension async handoffs.
    static func backgroundSessionConfiguration(
        identifier: String = "com.wanderly.app.share-async-jobs"
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.sharedContainerIdentifier = SAVEProductionConfig.appGroupSuiteName
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return config
    }

    func issue(bearer: String, ownerSubject: String, installationID: String, apiBaseURL: String) async throws -> ShareAnalysisCredential {
        var request = try request(base: apiBaseURL, path: "sessions", method: "POST")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["installation_id": installationID])
        let data = try await send(request)
        struct Issued: Decodable { let token: String; let owner_subject: String; let expires_at: String }
        let issued = try JSONDecoder().decode(Issued.self, from: data)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard issued.owner_subject == ownerSubject,
              let expiresAt = fractional.date(from: issued.expires_at) ?? ISO8601DateFormatter().date(from: issued.expires_at) else {
            throw ShareAnalysisError.sessionChanged
        }
        let credential = ShareAnalysisCredential(token: issued.token, ownerSubject: ownerSubject, expiresAt: expiresAt, apiBaseURL: apiBaseURL)
        guard credential.isUsable() else { throw ShareAnalysisError.sessionUnavailable }
        return credential
    }

    func revoke(_ credential: ShareAnalysisCredential) async {
        guard var request = try? request(base: credential.apiBaseURL, path: "sessions", method: "DELETE") else { return }
        request.setValue(credential.token, forHTTPHeaderField: "x-save-share-token")
        _ = try? await send(request)
    }

    func analyze(
        sourceURL: String,
        caption: String,
        ocrText: String? = nil,
        credential: ShareAnalysisCredential,
        analysisID: UUID = UUID()
    ) async throws -> ShareAnalysisResponse {
        if let aiConsentCheck, !aiConsentCheck() {
            throw ShareAnalysisError.aiConsentRequired
        }
        guard credential.isUsable() else { throw ShareAnalysisError.sessionUnavailable }
        var request = try request(base: credential.apiBaseURL, path: "analyze", method: "POST")
        request.timeoutInterval = 90
        request.setValue(credential.token, forHTTPHeaderField: "x-save-share-token")
        var payload: [String: Any] = [
            "source_url": sourceURL,
            "caption": caption,
            "analysis_id": analysisID.uuidString,
        ]
        if let trimmedOCR = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedOCR.isEmpty {
            payload["ocr_text"] = trimmedOCR
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let result = try JSONDecoder().decode(ShareAnalysisResponse.self, from: await send(request))
        guard result.ownerSubject == credential.ownerSubject else { throw ShareAnalysisError.sessionChanged }
        return result
    }

    /// Enqueues an asynchronous background extraction job (`POST /v0/share-extension/async-jobs`, `202 Accepted`).
    /// Never auto-confirms places: completed jobs always route to `Plan to review` via `savvy://review-job/<jobId>`.
    func enqueueAsyncJob(
        sourceURL: String,
        caption: String? = nil,
        ocrText: String? = nil,
        idempotencyKey: String? = nil,
        foregroundAnalysisID: UUID? = nil,
        credential: ShareAnalysisCredential
    ) async throws -> ShareAsyncJobEnqueueResponse {
        if let aiConsentCheck, !aiConsentCheck() {
            throw ShareAnalysisError.aiConsentRequired
        }
        guard credential.isUsable() else { throw ShareAnalysisError.sessionUnavailable }
        var request = try request(base: credential.apiBaseURL, path: "async-jobs", method: "POST")
        request.timeoutInterval = 15
        request.setValue(credential.token, forHTTPHeaderField: "x-save-share-token")
        var payload: [String: Any] = [
            "source_url": sourceURL,
        ]
        if let trimmedCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedCaption.isEmpty {
            payload["caption"] = trimmedCaption
        }
        if let trimmedOCR = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedOCR.isEmpty {
            payload["ocr_text"] = trimmedOCR
        }
        if let trimmedKey = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedKey.isEmpty {
            payload["idempotency_key"] = trimmedKey
            request.setValue(trimmedKey, forHTTPHeaderField: "Idempotency-Key")
        }
        if let foregroundAnalysisID {
            payload["foreground_analysis_id"] = foregroundAnalysisID.uuidString.lowercased()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(request)
        return try JSONDecoder().decode(ShareAsyncJobEnqueueResponse.self, from: data)
    }

    /// Fetches status and review candidates for an async share job (`GET /v0/share-extension/async-jobs/:id`)
    /// using the Share Extension scoped token.
    func fetchAsyncJob(
        jobId: String,
        credential: ShareAnalysisCredential
    ) async throws -> ShareAsyncJobStatusResponse {
        guard credential.isUsable() else { throw ShareAnalysisError.sessionUnavailable }
        guard let normalizedID = UUID(uuidString: jobId.trimmingCharacters(in: .whitespacesAndNewlines))?.uuidString.lowercased() else {
            throw ShareAnalysisError.serviceUnavailable
        }
        var request = try request(base: credential.apiBaseURL, path: "async-jobs/\(normalizedID)", method: "GET")
        request.setValue(credential.token, forHTTPHeaderField: "x-save-share-token")
        let data = try await send(request)
        let decoded = try JSONDecoder().decode(ShareAsyncJobStatusResponse.self, from: data)
        if let owner = decoded.resolvedOwnerSubject, owner != credential.ownerSubject {
            throw ShareAnalysisError.sessionChanged
        }
        return decoded
    }

    /// Fetches status and review candidates for an async share job (`GET /v0/share-extension/async-jobs/:id`)
    /// using the main app's Privy Bearer token.
    func fetchAsyncJob(
        jobId: String,
        bearer: String,
        apiBaseURL: String
    ) async throws -> ShareAsyncJobStatusResponse {
        guard !bearer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ShareAnalysisError.sessionUnavailable
        }
        guard let normalizedID = UUID(uuidString: jobId.trimmingCharacters(in: .whitespacesAndNewlines))?.uuidString.lowercased() else {
            throw ShareAnalysisError.serviceUnavailable
        }
        var request = try request(base: apiBaseURL, path: "async-jobs/\(normalizedID)", method: "GET")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let data = try await send(request)
        return try JSONDecoder().decode(ShareAsyncJobStatusResponse.self, from: data)
    }

    private func request(base: String, path: String, method: String) throws -> URLRequest {
        guard let origin = URL(string: base), origin.scheme == "https", origin.host != nil,
              origin.user == nil, origin.password == nil, origin.query == nil, origin.fragment == nil,
              let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v0/share-extension/" + path) else {
            throw ShareAnalysisError.serviceUnavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: ShareAnalysisNoRedirect())
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw ShareAnalysisError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                throw ShareAnalysisError.networkUnavailable
            default: throw error
            }
        }
        guard let http = response as? HTTPURLResponse else { throw ShareAnalysisError.serviceUnavailable }
        if http.statusCode == 401 { throw ShareAnalysisError.sessionUnavailable }
        guard data.count <= 1_000_000 else { throw ShareAnalysisError.serviceUnavailable }
        let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["code"] as? String
        if http.statusCode == 429, code == "analysis_limit_exceeded" { throw ShareAnalysisError.usageLimit }
        if http.statusCode == 409 {
            if code == "analysis_failed" { throw ShareAnalysisError.analysisFailed }
            if code == "analysis_in_progress" { throw ShareAnalysisError.analysisInProgress }
            if code == "idempotency_conflict" { throw ShareAnalysisError.idempotencyConflict }
        }
        guard (200..<300).contains(http.statusCode), data.count <= 1_000_000 else { throw ShareAnalysisError.serviceUnavailable }
        return data
    }
}

private nonisolated final class ShareAnalysisNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward the scoped credential or Privy bearer to a redirect.
        completionHandler(nil)
    }
}
