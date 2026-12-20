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
        language.localized(
            english: "AI Powered by Google Gemini",
            traditionalChinese: "使用 Google Gemini 提供 AI 協助",
            simplifiedChinese: "使用 Google Gemini 提供 AI 协助",
            japanese: "Google Gemini による AI アシスト",
            korean: "Google Gemini 기반 AI 지원"
        )
    }

    static func summary(language: AppLanguage) -> String {
        language.localized(
            english: "To answer your questions, plan around your saved spots, or extract places from pasted links and screenshots, Savvy sends the relevant input to third-party AI provider Google Gemini.",
            traditionalChinese: "為了回答你的提問、依收藏地點規劃行程，或從貼上的連結與截圖辨識地點，Savvy 會將相關內容傳送給第三方 AI 服務 Google Gemini 處理。",
            simplifiedChinese: "为了回答你的提问、按收藏地点规划行程，或从粘贴的链接与截图识别地点，Savvy 会将相关内容发送给第三方 AI 服务 Google Gemini 处理。",
            japanese: "質問への回答、保存スポットを使ったプラン作成、貼り付けたリンクやスクリーンショットからの場所抽出のために、Savvy は関連データを第三者 AI プロバイダーの Google Gemini に送信します。",
            korean: "질문에 답하고 저장한 장소를 바탕으로 일정을 계획하거나 붙여넣은 링크·스크린샷에서 장소를 추출하기 위해 Savvy는 관련 입력을 제3자 AI 제공업체인 Google Gemini로 전송합니다."
        )
    }

    static func sharedDataPoints(language: AppLanguage) -> [String] {
        [
            language.localized(
                english: "Your question or planning prompt",
                traditionalChinese: "你的提問或行程規劃指令",
                simplifiedChinese: "你的提问或行程规划指令",
                japanese: "入力した質問やプラン作成プロンプト",
                korean: "입력한 질문 또는 일정 계획 요청"
            ),
            language.localized(
                english: "Relevant saved place titles, addresses, and coordinates",
                traditionalChinese: "相關已收藏地點的名稱、地址與座標",
                simplifiedChinese: "相关已收藏地点的名称、地址与坐标",
                japanese: "関連する保存スポットの名称・住所・座標",
                korean: "관련 저장 장소의 이름, 주소 및 좌표"
            ),
            language.localized(
                english: "Pasted social links, captions, or screenshot text you submit",
                traditionalChinese: "你送出分析的貼文連結、文字或截圖內容",
                simplifiedChinese: "你提交分析的帖子链接、文字或截图内容",
                japanese: "分析のために送信したリンク・本文・スクリーンショットの文字情報",
                korean: "분석을 요청한 링크, 텍스트 또는 스크린샷 내용"
            ),
        ]
    }

    static func controlNote(language: AppLanguage) -> String {
        language.localized(
            english: "Savvy never sells your data or uses it for ads. You can turn off AI data sharing anytime in Profile.",
            traditionalChinese: "Savvy 不會出售你的資料，也不會用於廣告追蹤。你隨時可在「個人檔案」關閉 AI 資料分享。",
            simplifiedChinese: "Savvy 不会出售你的数据，也不会用于广告追踪。你随时可在“个人资料”中关闭 AI 数据共享。",
            japanese: "Savvy がデータを販売したり広告に利用したりすることはありません。AI データ共有はプロフィール設定からいつでもオフにできます。",
            korean: "Savvy는 데이터를 판매하거나 광고에 사용하지 않습니다. 프로필 설정에서 언제든 AI 데이터 공유를 끌 수 있습니다."
        )
    }

    static func privacyPolicyLinkTitle(language: AppLanguage) -> String {
        language.localized(
            english: "Read Privacy Policy",
            traditionalChinese: "閱讀隱私政策",
            simplifiedChinese: "阅读隐私政策",
            japanese: "プライバシーポリシーを読む",
            korean: "개인정보 처리방침 보기"
        )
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

struct SaveAIConsentSheet: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.openURL) private var openURL

    var consentStore: SaveAIConsentStore = .shared
    let onAgree: () -> Void
    let onDecline: () -> Void

    private enum Palette {
        static let canvas = Color.white
        static let card = Color(hex: "F2F2F5")
        static let border = Color(hex: "E5E5EA")
        static let ink = Color(hex: "111111")
        static let muted = Color(hex: "6E6E73")
    }

    var body: some View {
        let lang = languageSettings.language
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 40, height: 40)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)

                Text(SaveAIConsentCopy.title(language: lang))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(SaveAIConsentCopy.summary(language: lang))
                .font(.system(size: 15))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(SaveAIConsentCopy.sharedDataPoints(language: lang).enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                        Text(point)
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Palette.border, lineWidth: 0.5)
            )

            Text(SaveAIConsentCopy.controlNote(language: lang))
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let privacyURL = SAVEProAccessPolicy.Legal.privacyURL(languageCode: lang.rawValue) {
                Button {
                    SaveHaptics.tap()
                    openURL(privacyURL)
                } label: {
                    HStack(spacing: 6) {
                        Text(SaveAIConsentCopy.privacyPolicyLinkTitle(language: lang))
                            .font(.system(size: 14, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Palette.ink)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiConsent.privacyLink")
            }

            Spacer(minLength: 4)

            VStack(spacing: 10) {
                Button {
                    SaveHaptics.select()
                    consentStore.grantConsent()
                    onAgree()
                } label: {
                    Text(SaveAIConsentCopy.agreeButtonTitle(language: lang))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Palette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiConsent.agree")

                Button {
                    SaveHaptics.tap()
                    onDecline()
                } label: {
                    Text(SaveAIConsentCopy.declineButtonTitle(language: lang))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiConsent.decline")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas.ignoresSafeArea())
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiConsent.sheet")
    }
}
