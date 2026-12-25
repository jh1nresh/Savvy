import Foundation
import Observation
import SwiftUI

nonisolated enum SaveAIConsentError: LocalizedError, Equatable, Sendable {
    case consentRequired

    var errorDescription: String? {
        "Consent is required before sending data to Google Gemini."
    }
}

/// Persists explicit user consent before sending prompts, saved place context,
/// or shared link/screenshot inputs to the third-party AI provider (Google Gemini).
///
/// Apple Guidelines 5.1.1(i) & 5.1.2(i): defaults to `false` until the user
/// explicitly taps "Agree & Continue". Declining blocks all outbound Gemini calls.
@MainActor
@Observable
final class SaveAIConsentStore {
    static let shared: SaveAIConsentStore = {
#if DEBUG && targetEnvironment(simulator) && SAVVY_MAIN_APP
        // First-use tests must neither inherit nor grant consent in the real App Group.
        if usesIsolatedUITestConsent {
            return SaveAIConsentStore(
                userDefaults: ReviewDemoStorage.defaults,
                sharedDefaults: nil,
                allowUITestPregrant: false
            )
        }
#endif
        return SaveAIConsentStore()
    }()

#if DEBUG && targetEnvironment(simulator) && SAVVY_MAIN_APP
    static var usesIsolatedUITestConsent: Bool {
        usesIsolatedUITestConsent(
            arguments: ProcessInfo.processInfo.arguments,
            environment: ProcessInfo.processInfo.environment,
            hasNoActiveIdentity: LivePlanningReviewFixture.hasNoActiveIdentity
        )
    }

    nonisolated static func usesIsolatedUITestConsent(
        arguments: [String],
        environment: [String: String],
        hasNoActiveIdentity: Bool
    ) -> Bool {
        hasNoActiveIdentity
            && LivePlanningReviewFixture.requestedNamespace(arguments: arguments, environment: environment) != nil
            && arguments.contains("--uitest-require-ai-consent")
    }
#endif

    nonisolated static let consentDefaultsKey = SaveSharedAIConsent.defaultsKey

    private(set) var hasConsented: Bool

    private let userDefaults: UserDefaults
    private let sharedDefaults: UserDefaults?
    private let allowUITestPregrant: Bool

    init(
        userDefaults: UserDefaults = .standard,
        sharedDefaults: UserDefaults? = SaveSharedAIConsent.appGroupDefaults,
        allowUITestPregrant: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.sharedDefaults = sharedDefaults
        self.allowUITestPregrant = allowUITestPregrant
        let initial = Self.resolveInitialConsent(
            userDefaults: userDefaults,
            sharedDefaults: sharedDefaults,
            allowUITestPregrant: allowUITestPregrant
        )
        self.hasConsented = initial
    }

    func grantConsent() {
        userDefaults.set(true, forKey: Self.consentDefaultsKey)
        SaveSharedAIConsent.setGranted(true, in: sharedDefaults)
        hasConsented = true
    }

    func revokeConsent() {
        userDefaults.set(false, forKey: Self.consentDefaultsKey)
        SaveSharedAIConsent.setGranted(false, in: sharedDefaults)
        hasConsented = false
    }

    func setConsent(_ granted: Bool) {
        if granted {
            grantConsent()
        } else {
            revokeConsent()
        }
    }

    func reloadFromStorage() {
        hasConsented = Self.resolveInitialConsent(
            userDefaults: userDefaults,
            sharedDefaults: sharedDefaults,
            allowUITestPregrant: allowUITestPregrant
        )
    }

    /// DEBUG-only UI-test pregrant so existing offline/live UI test suites that
    /// exercise capture/map flows without expecting a first-use consent sheet
    /// keep passing. Never active in Release builds or when `--uitest-require-ai-consent`
    /// is passed.
    nonisolated static var isUITestConsentPregranted: Bool {
#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--uitest-require-ai-consent") { return false }
        return args.contains("--uitest-review-demo-offline") || args.contains("--uitest-live-review-rail")
#else
        false
#endif
    }

    private static func resolveInitialConsent(
        userDefaults: UserDefaults,
        sharedDefaults: UserDefaults?,
        allowUITestPregrant: Bool
    ) -> Bool {
        // App Group defaults are shared with the Share Extension, so when present
        // they are the canonical source of truth (consent granted in the extension
        // must carry over into the main app and never be overwritten by a stale
        // app-local `false`).
        if let sharedDefaults, sharedDefaults.object(forKey: Self.consentDefaultsKey) != nil {
            let sharedValue = sharedDefaults.bool(forKey: Self.consentDefaultsKey)
            if userDefaults.object(forKey: Self.consentDefaultsKey) == nil
                || userDefaults.bool(forKey: Self.consentDefaultsKey) != sharedValue
            {
                userDefaults.set(sharedValue, forKey: Self.consentDefaultsKey)
            }
            return sharedValue
        }
        if userDefaults.object(forKey: Self.consentDefaultsKey) != nil {
            let localValue = userDefaults.bool(forKey: Self.consentDefaultsKey)
            SaveSharedAIConsent.setGranted(localValue, in: sharedDefaults)
            return localValue
        }
        if allowUITestPregrant && Self.isUITestConsentPregranted {
            return true
        }
        return false
    }
}

// MARK: - Localized Third-Party AI Disclosure Copy (Google Gemini)

enum SaveAIConsentCopy {
    static let providerName = "Google Gemini"

    static func title(language: AppLanguage) -> String {
        "\(heading(language: language)) · \(providerName)"
    }

    static func heading(language: AppLanguage) -> String {
        language.localized(
            english: "Enable Savvy AI",
            traditionalChinese: "啟用 Savvy AI",
            simplifiedChinese: "启用 Savvy AI",
            japanese: "Savvy AI を有効にする",
            korean: "Savvy AI 켜기"
        )
    }

    static func disclosure(language: AppLanguage) -> SavvyAISharingDisclosure {
        .init(language: ShareExtensionLanguage(rawValue: language.rawValue) ?? .english)
    }

    static func summary(language: AppLanguage) -> String {
        disclosure(language: language).summary
    }

    static func sharedDataPoints(language: AppLanguage) -> [String] {
        disclosure(language: language).sharedDataPoints
    }

    static func agreeButtonTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Agree & Continue",
            traditionalChinese: "同意並繼續",
            simplifiedChinese: "同意并继续",
            japanese: "同意して続ける",
            korean: "동의하고 계속하기"
        )
    }

    static func declineButtonTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Not Now",
            traditionalChinese: "暫時不要",
            simplifiedChinese: "暂不开启",
            japanese: "今はしない",
            korean: "나중에"
        )
    }

    static func profileToggleTitle(language: AppLanguage) -> String {
        language.localized(
            english: "AI Data Sharing",
            traditionalChinese: "AI 資料分享",
            simplifiedChinese: "AI 数据共享",
            japanese: "AI データ共有",
            korean: "AI 데이터 공유"
        )
    }

    static func profileToggleDetail(enabled: Bool, language: AppLanguage) -> String {
        if enabled {
            return language.localized(
                english: "Allowed · Prompts, relevant saved spots & links sent to Google Gemini",
                traditionalChinese: "已允許・提問、相關收藏與分析連結會傳送給 Google Gemini",
                simplifiedChinese: "已允许·提问、相关收藏与分析链接会发送给 Google Gemini",
                japanese: "許可中・質問、関連スポット、送信リンクを Google Gemini へ送信",
                korean: "허용됨 · 질문, 관련 저장 장소 및 분석 링크를 Google Gemini로 전송"
            )
        }
        return language.localized(
            english: "Off · Savvy asks before sending data to Google Gemini",
            traditionalChinese: "已關閉・傳送資料給 Google Gemini 前會先詢問你",
            simplifiedChinese: "已关闭·发送数据给 Google Gemini 前会先询问你",
            japanese: "オフ・Google Gemini へ送信する前に確認します",
            korean: "꺼짐 · Google Gemini로 전송하기 전에 먼저 확인합니다"
        )
    }

    static func reportContentTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Report AI response",
            traditionalChinese: "回報 AI 回覆問題",
            simplifiedChinese: "反馈 AI 回复问题",
            japanese: "AI の回答を報告",
            korean: "AI 응답 신고"
        )
    }

    static func reportContentURL(languageCode: String) -> URL? {
        SAVEProAccessPolicy.Legal.supportURL(languageCode: languageCode)
    }
}

// MARK: - First-Use AI Data Consent Sheet

extension View {
    /// Swap the content of the current sheet. Its owner keeps the draft and pending action.
    @ViewBuilder
    func replacingWithAIConsent(when needed: Bool, @ViewBuilder consent: () -> some View) -> some View {
        ZStack {
            if needed { consent() } else { self }
        }
    }
}

struct SaveAIConsentSheet: View {
    @Environment(\.appLanguageSettings) private var languageSettings

    var consentStore: SaveAIConsentStore = .shared
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        let lang = languageSettings.language
        let disclosure = SaveAIConsentCopy.disclosure(language: lang)
        SavvyPermissionSheet(
            title: SaveAIConsentCopy.heading(language: lang),
            spokenTitle: SaveAIConsentCopy.title(language: lang),
            message: disclosure.leadMessage,
            showsAssistantAvatar: true,
            details: disclosure.detailItems,
            note: disclosure.controlNote,
            privacy: SAVEProAccessPolicy.Legal.privacyURL(languageCode: lang.rawValue).map {
                .init(title: disclosure.privacyPolicyLinkTitle, url: $0, id: "aiConsent.privacyLink")
            },
            primary: .init(title: SaveAIConsentCopy.agreeButtonTitle(language: lang), id: "aiConsent.agree") {
                SaveHaptics.select()
                consentStore.grantConsent()
                onAgree()
            },
            secondary: .init(title: SaveAIConsentCopy.declineButtonTitle(language: lang), id: "aiConsent.decline") {
                SaveHaptics.tap()
                onDecline()
            }
        )
        .accessibilityIdentifier("aiConsent.sheet")
    }
}
