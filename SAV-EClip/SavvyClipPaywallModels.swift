import Foundation

// MARK: - Language

/// Multi-language selection for the App Clip instant shared place & handoff sheet.
nonisolated enum SavvyClipLanguage: String, CaseIterable, Equatable, Sendable, Identifiable {
    case english = "en"
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .traditionalChinese: return "繁體中文"
        case .simplifiedChinese: return "简体中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    var shortBadgeLabel: String {
        switch self {
        case .english: return "EN"
        case .traditionalChinese: return "繁中"
        case .simplifiedChinese: return "简中"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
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

    var toggled: SavvyClipLanguage {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .english }
        return all[(index + 1) % all.count]
    }

    var toggleBadgeLabel: String {
        toggled.shortBadgeLabel
    }

    var toggleAccessibilityLabel: String {
        switch self {
        case .english: return "Switch language (next: Traditional Chinese)"
        case .traditionalChinese: return "切換語言（下一個：简体中文）"
        case .simplifiedChinese: return "切换语言（下一个：日本語）"
        case .japanese: return "言語を切り替え（次：한국어）"
        case .korean: return "언어 전환 (다음: English)"
        }
    }

    static func parse(_ raw: String) -> SavvyClipLanguage? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "en" || normalized.hasPrefix("en-") || normalized.hasPrefix("en_") {
            return .english
        }
        if normalized.hasPrefix("zh-hant")
            || normalized.hasPrefix("zh_hant")
            || normalized.hasPrefix("zh-tw")
            || normalized.hasPrefix("zh_tw")
            || normalized.hasPrefix("zh-hk")
            || normalized.hasPrefix("zh_hk")
            || normalized.hasPrefix("zh-mo")
            || normalized.hasPrefix("zh_mo") {
            return .traditionalChinese
        }
        if normalized == "zh"
            || normalized.hasPrefix("zh-hans")
            || normalized.hasPrefix("zh_hans")
            || normalized.hasPrefix("zh-cn")
            || normalized.hasPrefix("zh_cn")
            || normalized.hasPrefix("zh-sg")
            || normalized.hasPrefix("zh_sg") {
            return .simplifiedChinese
        }
        if normalized == "ja" || normalized.hasPrefix("ja-") || normalized.hasPrefix("ja_") {
            return .japanese
        }
        if normalized == "ko" || normalized.hasPrefix("ko-") || normalized.hasPrefix("ko_") {
            return .korean
        }
        return nil
    }

    static func resolved(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> SavvyClipLanguage {
        if let qaLanguage = SavvyClipQALaunchMode.requestedLanguage(arguments: arguments) {
            return qaLanguage
        }
        for preferred in preferredLanguages {
            if let parsed = parse(preferred) {
                return parsed
            }
        }
        return .english
    }
}

// MARK: - Commercial Policy Snapshot

/// Immutable commercial policy values referenced by the App Clip handoff.
///
/// In the `SAVEClip` target, `SavvyClipPolicyConfig.live` populates these directly from
/// `SAVEProAccessPolicy`. Keeping this pure value struct in `SavvyClipPaywallModels.swift`
/// lets `SAVETests` compile and verify policy parity cleanly without target coupling.
nonisolated struct SavvyClipPolicyConfig: Equatable, Sendable {
    let freeSavedPlaceLimit: Int
    let freeTrialDays: Int
    let showsAutomaticLaunchPaywall: Bool
    let termsURL: String
    let privacyURL: String

    static let `default` = SavvyClipPolicyConfig(
        freeSavedPlaceLimit: 50,
        freeTrialDays: 7,
        showsAutomaticLaunchPaywall: false,
        termsURL: "https://savvy.jeezlabs.io/terms",
        privacyURL: "https://savvy.jeezlabs.io/privacy"
    )

    func localizedTermsURL(language: SavvyClipLanguage) -> URL? {
        Self.appendingLanguage(language.rawValue, to: termsURL)
    }

    func localizedPrivacyURL(language: SavvyClipLanguage) -> URL? {
        Self.appendingLanguage(language.rawValue, to: privacyURL)
    }

    private static func appendingLanguage(_ code: String, to rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        var queryItems = components.queryItems ?? []
        queryItems.removeAll { $0.name.caseInsensitiveCompare("lang") == .orderedSame }
        queryItems.append(URLQueryItem(name: "lang", value: code))
        components.queryItems = queryItems
        return components.url
    }
}

// MARK: - Instant Shared Place Model (0-Step Apple HIG App Clip)

/// Single-task shared place presented immediately when launching the App Clip —
/// zero onboarding wizard, zero login wall, 1-tap save to Savvy.
nonisolated struct SavvyClipSharedPlacePreview: Equatable, Sendable {
    let id: String
    let name: String
    let sharerName: String
    let heroImageName: String
    let englishDistrictCategory: String
    let traditionalChineseDistrictCategory: String
    let simplifiedChineseDistrictCategory: String
    let japaneseDistrictCategory: String
    let koreanDistrictCategory: String
    let englishConsensusSummary: String
    let traditionalChineseConsensusSummary: String
    let simplifiedChineseConsensusSummary: String
    let japaneseConsensusSummary: String
    let koreanConsensusSummary: String
    let englishFriendNote: String
    let traditionalChineseFriendNote: String
    let simplifiedChineseFriendNote: String
    let japaneseFriendNote: String
    let koreanFriendNote: String
    let latitude: Double
    let longitude: Double

    func sharerPillText(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "\(sharerName) shared with you",
            traditionalChinese: "\(sharerName) 分享給你",
            simplifiedChinese: "\(sharerName) 分享给你",
            japanese: "\(sharerName) さんからの共有",
            korean: "\(sharerName) 님이 공유함"
        )
    }

    func districtCategory(language: SavvyClipLanguage) -> String {
        language.localized(
            english: englishDistrictCategory,
            traditionalChinese: traditionalChineseDistrictCategory,
            simplifiedChinese: simplifiedChineseDistrictCategory,
            japanese: japaneseDistrictCategory,
            korean: koreanDistrictCategory
        )
    }

    func consensusBadgeText(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Zero-Ad Consensus · \(englishConsensusSummary)",
            traditionalChinese: "無業配共識 · \(traditionalChineseConsensusSummary)",
            simplifiedChinese: "无广真实口碑 · \(simplifiedChineseConsensusSummary)",
            japanese: "PRなしのリアル評価 · \(japaneseConsensusSummary)",
            korean: "광고 없는 진짜 후기 · \(koreanConsensusSummary)"
        )
    }

    func friendNote(language: SavvyClipLanguage) -> String {
        language.localized(
            english: englishFriendNote,
            traditionalChinese: traditionalChineseFriendNote,
            simplifiedChinese: simplifiedChineseFriendNote,
            japanese: japaneseFriendNote,
            korean: koreanFriendNote
        )
    }

    func appleMapsURL() -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: name),
            URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"),
        ]
        return components?.url
    }

    static let featured = SavvyClipSharedPlacePreview(
        id: "hidden-moon-cafe",
        name: "Hidden Moon Café",
        sharerName: "Maya",
        heroImageName: "ClipHeroCafe",
        englishDistrictCategory: "Da'an · Late-night Pour-over",
        traditionalChineseDistrictCategory: "大安區 · 深夜手沖咖啡",
        simplifiedChineseDistrictCategory: "大安区 · 深夜手冲咖啡",
        japaneseDistrictCategory: "大安エリア・深夜のハンドドリップ",
        koreanDistrictCategory: "다안구 · 심야 핸드드립 커피",
        englishConsensusSummary: "Quiet alley pour-over",
        traditionalChineseConsensusSummary: "靜巷深夜手沖",
        simplifiedChineseConsensusSummary: "静巷深夜手冲",
        japaneseConsensusSummary: "静かな路地裏のハンドドリップ",
        koreanConsensusSummary: "조용한 골목 심야 핸드드립",
        englishFriendNote: "“Quiet seats & floral pour-over past midnight.”",
        traditionalChineseFriendNote: "「大安路靜巷裡的深夜手沖，花香淺焙開到午夜。」",
        simplifiedChineseFriendNote: "“大安路静巷里的深夜手冲，花香浅烘营业到午夜。”",
        japaneseFriendNote: "「大安路の静かな路地裏にある深夜コーヒースタンド。花香る浅煎りが深夜まで楽しめます。」",
        koreanFriendNote: "“다안루 조용한 골목의 심야 핸드드립. 자정까지 플로럴한 드립 커피를 즐길 수 있어요.”",
        latitude: 25.0338,
        longitude: 121.5469
    )
}

// MARK: - Instant Save & Compact Post-Save Handoff State Machine

/// Pure state machine for the 0-step App Clip flow:
/// `.ready` (instant shared place) -> `tapSave()` -> `.saved` + compact half-sheet handoff
/// -> `requestAppStoreOverlay()` -> native `SKOverlay.AppClipConfiguration(position: .bottom)`.
nonisolated struct SavvyClipInstantSaveState: Equatable, Sendable {
    enum SavePhase: Equatable, Sendable {
        case ready
        case saved
    }

    private(set) var phase: SavePhase
    private(set) var showsHandoffSheet: Bool
    private(set) var presentsAppStoreOverlay: Bool

    init(initiallyShowsHandoffSheet: Bool = false) {
        if initiallyShowsHandoffSheet {
            self.phase = .saved
            self.showsHandoffSheet = true
        } else {
            self.phase = .ready
            self.showsHandoffSheet = false
        }
        self.presentsAppStoreOverlay = false
    }

    var isSaved: Bool {
        phase == .saved
    }

    mutating func tapSave() {
        phase = .saved
        showsHandoffSheet = true
    }

    mutating func dismissHandoffSheet() {
        showsHandoffSheet = false
        presentsAppStoreOverlay = false
    }

    mutating func requestAppStoreOverlay() {
        presentsAppStoreOverlay = true
    }

    mutating func dismissAppStoreOverlay() {
        presentsAppStoreOverlay = false
    }
}

// MARK: - Localized Copy Helpers

nonisolated enum SavvyClipInstantCopy {
    static func microContext(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "1-tap save to your map · No sign-in needed",
            traditionalChinese: "一鍵收進你的地圖 · 無須登入",
            simplifiedChinese: "一键收进你的地图 · 无需登录",
            japanese: "1タップでマップに保存・サインイン不要",
            korean: "한 번에 내 지도에 저장 · 로그인 불필요"
        )
    }

    static func primarySaveButton(isSaved: Bool, language: SavvyClipLanguage) -> String {
        if isSaved {
            return language.localized(
                english: "Saved · Get Full Savvy",
                traditionalChinese: "已收進清單 · 取得完整版",
                simplifiedChinese: "已收进清单 · 获取完整版",
                japanese: "保存済み・Savvy フルアプリを入手",
                korean: "저장됨 · Savvy 전체 앱 받기"
            )
        }
        return language.localized(
            english: "Save to Savvy",
            traditionalChinese: "一鍵存進 Savvy",
            simplifiedChinese: "一键存进 Savvy",
            japanese: "Savvy に保存",
            korean: "Savvy에 저장"
        )
    }

    static func openInAppleMaps(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Open in Apple Maps",
            traditionalChinese: "在蘋果地圖開啟",
            simplifiedChinese: "在 Apple 地图中打开",
            japanese: "Apple マップで開く",
            korean: "Apple 지도에서 열기"
        )
    }
}

nonisolated enum SavvyClipHandoffCopy {
    static func savedPill(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Saved for your Savvy wall",
            traditionalChinese: "已幫你收好這家店",
            simplifiedChinese: "已帮你收好这家店",
            japanese: "Savvy ウォール用に保存しました",
            korean: "Savvy 월에 저장해 두었어요"
        )
    }

    static func headline(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Keep it in Savvy",
            traditionalChinese: "把這家店帶進完整版 Savvy",
            simplifiedChinese: "把这家店带进完整版 Savvy",
            japanese: "Savvy フルアプリに残そう",
            korean: "Savvy에서 계속 간직하세요"
        )
    }

    static func valueLine(
        policy: SavvyClipPolicyConfig = .default,
        language: SavvyClipLanguage
    ) -> String {
        let days = policy.freeTrialDays
        return language.localized(
            english: "Install the full app to build your Gallery Wall, 2D Map & try Savvy Pro free for \(days) days.",
            traditionalChinese: "下載完整版即可整理私人相片牆、地圖，並享 \(days) 天 Savvy Pro 免費試用。",
            simplifiedChinese: "下载完整版即可整理私人照片墙、地图，并享 \(days) 天 Savvy Pro 免费试用。",
            japanese: "フルアプリを入れると、ギャラリーウォールや2Dマップが使え、Savvy Pro を \(days) 日間無料で試せます。",
            korean: "전체 앱을 설치해 갤러리 월과 2D 지도를 만들고 Savvy Pro \(days)일 무료 체험을 시작해 보세요."
        )
    }

    static func getAppCTA(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Get Savvy on the App Store",
            traditionalChinese: "前往 App Store 取得完整版",
            simplifiedChinese: "前往 App Store 获取完整版",
            japanese: "App Store で Savvy を入手",
            korean: "App Store에서 Savvy 받기"
        )
    }

    static func doneButton(language: SavvyClipLanguage) -> String {
        language.localized(
            english: "Done",
            traditionalChinese: "先逛一下",
            simplifiedChinese: "先逛一下",
            japanese: "完了",
            korean: "완료"
        )
    }
}

// MARK: - QA Launch Argument Parser

/// Pure `#if DEBUG`-oriented QA launch mode resolver for `SAV-EClipApp`.
///
/// Returns `nil` when no `--qa-clip-*` argument is present so standard shared-link
/// invocations and existing `--uitest-clip-screen` screenshot tests are never intercepted.
nonisolated enum SavvyClipQALaunchMode: Equatable, Sendable {
    case instantPlace(showsHandoffSheet: Bool, language: SavvyClipLanguage)

    static func requestedLanguage(arguments: [String]) -> SavvyClipLanguage? {
        for (index, arg) in arguments.enumerated() {
            if arg.hasPrefix("--qa-lang=") {
                let raw = String(arg.dropFirst("--qa-lang=".count))
                return SavvyClipLanguage.parse(raw)
            }
            if arg == "--qa-lang", arguments.indices.contains(index + 1) {
                return SavvyClipLanguage.parse(arguments[index + 1])
            }
        }
        return nil
    }

    static func resolve(
        arguments: [String],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> SavvyClipQALaunchMode? {
        let language = SavvyClipLanguage.resolved(
            arguments: arguments,
            preferredLanguages: preferredLanguages
        )

        if arguments.contains("--qa-clip-paywall-limit")
            || arguments.contains("--qa-clip-paywall-onboarding")
            || arguments.contains("--qa-clip-paywall") {
            return .instantPlace(showsHandoffSheet: true, language: language)
        }
        if arguments.contains("--qa-clip-onboarding-flow")
            || arguments.contains("--qa-clip-onboarding") {
            return .instantPlace(showsHandoffSheet: false, language: language)
        }
        return nil
    }
}
