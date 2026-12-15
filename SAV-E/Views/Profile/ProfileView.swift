import SwiftUI
import PhotosUI
import UIKit
import UserNotifications

#if SAVVY_MAIN_APP
private enum ProfileEditsPalette {
    static let canvas = Color.white
    static let card = Color(hex: "F2F2F5")
    static let surface = Color.white
    static let ink = Color(hex: "111111")
    static let muted = Color(hex: "6E6E73")
    static let hairline = Color(hex: "E5E5EA")
    static let destructive = Color.saveError
}

/// `@AdityaSur11`-inspired Clean Sign Out floating bottom confirmation overlay:
/// dimmed tap-to-dismiss backdrop, rounded-36 bottom card springing upward, Savvy Rose-Coral `#FF4D6D`
/// 56×56 circular badge executing a 3D Y-axis coin flip (`360° -> 0°`), and staggered MorphBlur copy reveal.
@MainActor
struct SavvySignOutConfirmationOverlay: View {
    let onConfirm: () -> Void
    let onCancel: () -> Void
    var isBusy: Bool = false
    var initialSettledForPreview: Bool = false

    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var backdropVisible = false
    @State private var cardEntered = false
    @State private var badgeFlipped = false
    @State private var contentRevealed = false

    private static let coralRed = Color(hex: "FF4D6D")

    private func copy(
        _ en: String,
        _ zhHant: String,
        _ zhHans: String,
        _ ja: String,
        _ ko: String
    ) -> String {
        languageSettings.localized(
            english: en,
            traditionalChinese: zhHant,
            simplifiedChinese: zhHans,
            japanese: ja,
            korean: ko
        )
    }

    private var cardBackground: Color {
        Color.white
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
                .opacity(backdropVisible ? 0.28 : 0.0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isBusy else { return }
                    dismissWithAnimation()
                }
                .accessibilityHidden(true)

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Self.coralRed)
                        .frame(width: 56, height: 56)
                        .shadow(color: Self.coralRed.opacity(0.28), radius: 12, x: 0, y: 6)

                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .offset(x: 1)
                }
                .scaleEffect(reduceMotion ? 1.0 : (badgeFlipped ? 1.0 : 0.72))
                .rotation3DEffect(
                    .degrees(reduceMotion ? 0 : (badgeFlipped ? 0 : 360)),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.55
                )
                .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text(copy(
                        "Sign out of Savvy?",
                        "確定要登出 Savvy？",
                        "确定要退出登录 Savvy？",
                        "Savvy からサインアウトしますか？",
                        "Savvy에서 로그아웃할까요?"
                    ))
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                        .multilineTextAlignment(.center)

                    Text(
                        copy(
                            "Your saved places and walk footprints stay safely in your account. You can sign back in any time.",
                            "你的收藏與散步足跡都安全保存在帳號裡，隨時可以重新登入。",
                            "你的收藏和散步足迹都安全保存在账号里，随时可以重新登录。",
                            "保存した場所や散歩の足跡はアカウントに安全に残ります。いつでも再サインインできます。",
                            "저장한 장소와 산책 발자국은 계정에 안전하게 보관됩니다. 언제든지 다시 로그인할 수 있어요."
                        )
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(ProfileEditsPalette.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                }
                .opacity(contentRevealed ? 1.0 : 0.0)
                .offset(y: reduceMotion ? 0 : (contentRevealed ? 0 : 8))
                .blur(radius: reduceMotion ? 0 : (contentRevealed ? 0 : 6))

                VStack(spacing: 8) {
                    Button {
                        guard !isBusy else { return }
                        SaveHaptics.warning()
                        onConfirm()
                    } label: {
                        HStack(spacing: 8) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(Color.white)
                            }
                            Text(copy(
                                "Sign out",
                                "登出",
                                "退出登录",
                                "サインアウト",
                                "로그아웃"
                            ))
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(Color.white)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Self.coralRed, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .disabled(isBusy)
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("profile.signOut.confirm")

                    Button {
                        guard !isBusy else { return }
                        SaveHaptics.tap()
                        dismissWithAnimation()
                    } label: {
                        Text(copy(
                            "Cancel",
                            "取消",
                            "取消",
                            "キャンセル",
                            "취소"
                        ))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ProfileEditsPalette.muted)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isBusy)
                    .savvyPressFeedback()
                    .accessibilityIdentifier("profile.signOut.cancel")
                }
                .padding(.top, 4)
                .opacity(contentRevealed ? 1.0 : 0.0)
                .offset(y: reduceMotion ? 0 : (contentRevealed ? 0 : 8))
                .blur(radius: reduceMotion ? 0 : (contentRevealed ? 0 : 6))
            }
            .padding(.horizontal, 22)
            .padding(.top, 26)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .stroke(ProfileEditsPalette.hairline, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 28, x: 0, y: 12)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .offset(y: reduceMotion ? 0 : (cardEntered ? 0 : 120))
            .opacity(cardEntered ? 1.0 : 0.0)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("profile.signOut.overlay")
        }
        .onAppear {
            if initialSettledForPreview || reduceMotion {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : nil) {
                    backdropVisible = true
                    cardEntered = true
                    badgeFlipped = true
                    contentRevealed = true
                }
                return
            }
            withAnimation(.easeOut(duration: 0.22)) {
                backdropVisible = true
            }
            withAnimation(.interpolatingSpring(mass: 0.78, stiffness: 250, damping: 23)) {
                cardEntered = true
            }
            withAnimation(.interpolatingSpring(mass: 0.72, stiffness: 175, damping: 18).delay(0.05)) {
                badgeFlipped = true
            }
            withAnimation(.easeOut(duration: 0.28).delay(0.11)) {
                contentRevealed = true
            }
        }
    }

    private func dismissWithAnimation() {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) {
                backdropVisible = false
                cardEntered = false
                contentRevealed = false
            }
            onCancel()
            return
        }
        withAnimation(.easeOut(duration: 0.18)) {
            backdropVisible = false
            cardEntered = false
            contentRevealed = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            onCancel()
        }
    }
}

private extension View {
    func compactProfileCard() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ProfileEditsPalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ProfileEditsPalette.hairline, lineWidth: 1))
    }
}

private struct CompactProfileRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var destructive = false
    var isBusy = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(destructive ? ProfileEditsPalette.destructive : ProfileEditsPalette.ink)
                .frame(width: 36, height: 36)
                .background(ProfileEditsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(destructive ? ProfileEditsPalette.destructive : ProfileEditsPalette.ink)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(ProfileEditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .tint(ProfileEditsPalette.ink)
            } else {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(ProfileEditsPalette.muted).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct OfflineVaultCitySummary: Identifiable, Hashable {
    let city: String
    let count: Int
    var id: String { city }
}

private enum OfflineVaultLoadState: Equatable {
    case loaded([Place])
    case unavailable
}
#endif

struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appLanguageSettings) private var languageSettings
    @StateObject private var viewModel = ProfileViewModel()
    @State private var showEditProfile = false
    @State private var showLanguageSettings = false
    @State private var showProPaywall = false
    @State private var showSignOutConfirmation = false
    @State private var showSwitchAccountConfirmation = false
    @State private var showDeleteAccountConfirmation = false
    @State private var draftDisplayName = ""
    @State private var draftAvatarData: Data?
    @State private var localSavedPlaces: [Place] = []
    @State private var offlineVaultState: OfflineVaultLoadState = .loaded([])
    @State private var isRestoringPurchases = false
    @State private var restoreStatusMessage: String?
    @State private var aiConsentStore = SaveAIConsentStore.shared
    @ObservedObject private var nearbyWakeupManager = SaveNearbyWakeupManager.shared
    @ObservedObject private var locationService = LocationService.shared
    var savedPlaces: [Place] = []
    var onUpdatePlaceVisibility: (Place, PlaceVisibility) async throws -> Void = { _, _ in }
    var currentUserID: String?
    var opensAccountSettings = true
    var compactAccountOnly = true
    var previewOfflineVaultPlaces: [Place]? = nil
    @Binding var requestsConnections: Bool

    /// Same city X/Y Home Collected uses. The sheet mounts with
    /// `localSavedPlaces == []` until `.task` runs; Home already showed
    /// Collected from `savedPlaces`, so do not wait on the local copy.
    private var passportPlaces: [Place] {
        localSavedPlaces.isEmpty ? savedPlaces : localSavedPlaces
    }

    private var passportRoot: some View {
        compactAccountPage
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .savvyPressFeedback()
                    .accessibilityLabel(languageSettings.localized(
                        english: "Close",
                        traditionalChinese: "關閉",
                        simplifiedChinese: "关闭",
                        japanese: "閉じる",
                        korean: "닫기"
                    ))
                    .accessibilityIdentifier("profile.account.close")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("passport.root")
    }

    private var compactAccountPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                compactIdentityAndShareCard

                if let error = viewModel.errorMessage {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.subheadline).foregroundStyle(ProfileEditsPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .compactProfileCard()
                        .accessibilityIdentifier("profile.account.error")
                }

                compactProAndVaultCard

                compactLegalAndSupportCard

                compactPreferencesAndAccountCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(ProfileEditsPalette.canvas.ignoresSafeArea())
        .foregroundStyle(ProfileEditsPalette.ink).tint(ProfileEditsPalette.ink)
        .preferredColorScheme(.light)
        .navigationTitle(languageSettings.localized(
            english: "Profile",
            traditionalChinese: "個人檔案",
            simplifiedChinese: "个人资料",
            japanese: "プロフィール",
            korean: "프로필"
        ))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(ProfileEditsPalette.canvas, for: .navigationBar)
        .overlay {
            if showSignOutConfirmation {
                SavvySignOutConfirmationOverlay(
                    onConfirm: {
                        showSignOutConfirmation = false
                        Task { await viewModel.signOut() }
                    },
                    onCancel: {
                        showSignOutConfirmation = false
                    }
                )
            }
        }
        .accessibilityIdentifier("main.account.compact")
    }

    private var compactIdentityAndShareCard: some View {
        let savedCount = passportPlaces.count
        let visitedCount = passportPlaces.filter { $0.status == .visited }.count
        let shareSummary = LiveProfileShareSummary.text(places: passportPlaces, language: languageSettings.language)
        let primaryName = viewModel.identityOwnerID == nil
            ? languageSettings.localized(
                english: "Your Profile",
                traditionalChinese: "你的個人檔案",
                simplifiedChinese: "你的个人资料",
                japanese: "あなたのプロフィール",
                korean: "내 프로필"
            )
            : viewModel.profile.displayName
        let trimmedEmail = viewModel.profile.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subtitle = (viewModel.identityOwnerID != nil && !trimmedEmail.isEmpty)
            ? trimmedEmail
            : languageSettings.localized(
                english: "Savvy place archive",
                traditionalChinese: "Savvy 個人地圖檔案",
                simplifiedChinese: "Savvy 个人地图档案",
                japanese: "Savvy プレイスアーカイブ",
                korean: "Savvy 장소 아카이브"
            )

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ProfileAvatarView(
                    avatarURLString: viewModel.profile.avatarUrl,
                    localAvatarData: viewModel.localAvatarData,
                    size: 56
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(primaryName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProfileEditsPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { editIdentity() } label: {
                    if viewModel.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(ProfileEditsPalette.ink)
                            .frame(width: 44, height: 36)
                    } else {
                        Label(
                            languageSettings.localized(
                                english: "Edit",
                                traditionalChinese: "編輯",
                                simplifiedChinese: "编辑",
                                japanese: "編集",
                                korean: "편집"
                            ),
                            systemImage: "pencil"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(ProfileEditsPalette.surface, in: Capsule())
                        .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
                .savvyPressFeedback()
                .disabled(PrivyAuthService.shared.isReviewerDemo)
                .accessibilityIdentifier("profile.edit")
            }

            HStack(spacing: 8) {
                compactCountPill(
                    icon: "bookmark.fill",
                    text: languageSettings.localized(
                        english: "\(savedCount) Saved",
                        traditionalChinese: "已收藏 \(savedCount)",
                        simplifiedChinese: "已收藏 \(savedCount)",
                        japanese: "保存済み \(savedCount)",
                        korean: "저장 \(savedCount)"
                    )
                )
                compactCountPill(
                    icon: "checkmark.circle.fill",
                    text: languageSettings.localized(
                        english: "\(visitedCount) Visited",
                        traditionalChinese: "去過 \(visitedCount)",
                        simplifiedChinese: "去过 \(visitedCount)",
                        japanese: "訪問済み \(visitedCount)",
                        korean: "방문 \(visitedCount)"
                    )
                )
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("profile.identity.counts")

            ShareLink(
                item: shareSummary,
                subject: Text(languageSettings.localized(
                    english: "My Savvy Map",
                    traditionalChinese: "我的 Savvy 地圖",
                    simplifiedChinese: "我的 Savvy 地图",
                    japanese: "マイ Savvy マップ",
                    korean: "내 Savvy 지도"
                ))
            ) {
                Label(
                    languageSettings.localized(
                        english: "Share profile",
                        traditionalChinese: "分享個人檔案",
                        simplifiedChinese: "分享个人主页",
                        japanese: "プロフィールを共有",
                        korean: "프로필 공유"
                    ),
                    systemImage: "square.and.arrow.up"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(ProfileEditsPalette.ink, in: Capsule())
                .contentShape(Capsule())
            }
            .savvyPressFeedback(prominent: true)
            .accessibilityIdentifier("live.passport.shareProfile")

            Text(
                languageSettings.localized(
                    english: "Private notes are never included when sharing.",
                    traditionalChinese: "分享時僅包含公開摘要，絕不包含私人筆記。",
                    simplifiedChinese: "分享时仅包含公开摘要，绝不包含私人笔记。",
                    japanese: "共有時にプライベートメモが含まれることはありません。",
                    korean: "공유 시 공개 요약만 포함되며 비공개 메모는 절대 포함되지 않아요."
                )
            )
            .font(.caption2)
            .foregroundStyle(ProfileEditsPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .compactProfileCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.identityCard")
    }

    private func compactCountPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ProfileEditsPalette.ink)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(ProfileEditsPalette.ink)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(ProfileEditsPalette.surface, in: Capsule())
        .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
    }

    private var compactProAndVaultCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            compactHeading(
                languageSettings.localized(
                    english: "Savvy Pro & Offline Vault",
                    traditionalChinese: "Savvy Pro 與離線旅遊包",
                    simplifiedChinese: "Savvy Pro 与离线旅行包",
                    japanese: "Savvy Pro とオフライン保管庫",
                    korean: "Savvy Pro 및 오프라인 보관함"
                )
            )

            VStack(alignment: .leading, spacing: 4) {
                if !passportPlaces.isEmpty {
                    compactButton(
                        icon: "sparkles",
                        title: languageSettings.localized(
                            english: "Savvy Pro",
                            traditionalChinese: "Savvy Pro",
                            simplifiedChinese: "Savvy Pro",
                            japanese: "Savvy Pro",
                            korean: "Savvy Pro"
                        ),
                        detail: viewModel.profile.isPremium
                            ? languageSettings.localized(
                                english: "Unlimited saved places · Manage subscription",
                                traditionalChinese: "Savvy Pro 無上限・管理訂閱",
                                simplifiedChinese: "Savvy Pro 无上限·管理订阅",
                                japanese: "保存数無制限・サブスクリプション管理",
                                korean: "무제한 저장 · 구독 관리"
                            )
                            : languageSettings.localized(
                                english: "Free \(SAVEProAccessPolicy.freeSavedPlaceLimit) places · Upgrade for unlimited",
                                traditionalChinese: "免費 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 個地點・升級無限收藏",
                                simplifiedChinese: "免费 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 个地点·升级无限收藏",
                                japanese: "無料 \(SAVEProAccessPolicy.freeSavedPlaceLimit) 件・アップグレードで無制限",
                                korean: "무료 \(SAVEProAccessPolicy.freeSavedPlaceLimit)곳 · 업그레이드하여 무제한 저장"
                            ),
                        accessibilityIdentifier: "profile.pro"
                    ) {
                        SaveHaptics.tap()
                        showProPaywall = true
                    }
                    Divider().overlay(ProfileEditsPalette.hairline)
                }

                compactButton(
                    icon: "arrow.clockwise.circle",
                    title: languageSettings.localized(
                        english: "Restore Purchases",
                        traditionalChinese: "回復購買",
                        simplifiedChinese: "恢复购买",
                        japanese: "購入を復元",
                        korean: "구매 복원"
                    ),
                    detail: restoreStatusMessage ?? languageSettings.localized(
                        english: "Sync previous Savvy Pro subscriptions from Apple",
                        traditionalChinese: "從 Apple 同步先前的 Savvy Pro 訂閱",
                        simplifiedChinese: "从 Apple 同步先前的 Savvy Pro 订阅",
                        japanese: "Apple から以前の Savvy Pro サブスクリプションを同期",
                        korean: "Apple에서 이전 Savvy Pro 구독 동기화"
                    ),
                    accessibilityIdentifier: "profile.restorePurchases",
                    isBusy: isRestoringPurchases
                ) {
                    guard !isRestoringPurchases else { return }
                    SaveHaptics.tap()
                    Task { await restorePurchasesFromProfile() }
                }
                .disabled(isRestoringPurchases)
            }

            Divider().overlay(ProfileEditsPalette.hairline)

            offlineTravelVaultSection
        }
        .compactProfileCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.proAndVaultCard")
    }

    private var compactLegalAndSupportCard: some View {
        let languageCode = languageSettings.language.rawValue
        let rows: [(id: String, icon: String, title: String, url: URL)] = [
            (
                "profile.manageSubscription",
                "creditcard",
                languageSettings.localized(
                    english: "Manage Subscription",
                    traditionalChinese: "管理訂閱",
                    simplifiedChinese: "管理订阅",
                    japanese: "サブスクリプション管理",
                    korean: "구독 관리"
                ),
                URL(string: SAVEProAccessPolicy.Legal.manageSubscriptionsURL)
            ),
            (
                "profile.support",
                "questionmark.circle",
                languageSettings.localized(
                    english: "Support",
                    traditionalChinese: "幫助與支援",
                    simplifiedChinese: "帮助与支持",
                    japanese: "サポート",
                    korean: "고객 지원"
                ),
                SAVEProAccessPolicy.Legal.supportURL(languageCode: languageCode)
            ),
            (
                "profile.privacyPolicy",
                "hand.raised",
                languageSettings.localized(
                    english: "Privacy Policy",
                    traditionalChinese: "隱私政策",
                    simplifiedChinese: "隐私政策",
                    japanese: "プライバシーポリシー",
                    korean: "개인정보 처리방침"
                ),
                SAVEProAccessPolicy.Legal.privacyURL(languageCode: languageCode)
            ),
            (
                "profile.termsOfUse",
                "doc.text",
                languageSettings.localized(
                    english: "Terms of Use",
                    traditionalChinese: "使用條款",
                    simplifiedChinese: "使用条款",
                    japanese: "利用規約",
                    korean: "이용약관"
                ),
                SAVEProAccessPolicy.Legal.termsURL(languageCode: languageCode)
            ),
        ].compactMap { item in
            guard let url = item.3 else { return nil }
            return (item.0, item.1, item.2, url)
        }

        return VStack(alignment: .leading, spacing: 4) {
            compactHeading(
                languageSettings.localized(
                    english: "Support & Legal",
                    traditionalChinese: "支援與法律條款",
                    simplifiedChinese: "支持与法律条款",
                    japanese: "サポートと規約",
                    korean: "지원 및 법적 고지"
                )
            )
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().overlay(ProfileEditsPalette.hairline)
                }
                compactButton(
                    icon: row.icon,
                    title: row.title,
                    accessibilityIdentifier: row.id
                ) {
                    SaveHaptics.tap()
                    openURL(row.url)
                }
            }
        }
        .compactProfileCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.legalAndSupportCard")
    }

    private var compactPreferencesAndAccountCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            compactHeading(
                languageSettings.localized(
                    english: "Preferences & Account",
                    traditionalChinese: "偏好與帳號",
                    simplifiedChinese: "偏好与账号",
                    japanese: "設定とアカウント",
                    korean: "환경설정 및 계정"
                )
            )
            compactButton(
                icon: "globe",
                title: languageSettings.localized(
                    english: "Language",
                    traditionalChinese: "語言設定",
                    simplifiedChinese: "语言设置",
                    japanese: "言語設定",
                    korean: "언어 설정"
                ),
                detail: languageSettings.preference.displayName(language: languageSettings.language),
                accessibilityIdentifier: "profile.language"
            ) {
                SaveHaptics.tap()
                showLanguageSettings = true
            }
            Divider().overlay(ProfileEditsPalette.hairline)
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(ProfileEditsPalette.ink)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SaveAIConsentCopy.profileToggleTitle(language: languageSettings.language))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                    Text(SaveAIConsentCopy.profileToggleDetail(
                        enabled: aiConsentStore.hasConsented,
                        language: languageSettings.language
                    ))
                        .font(.system(size: 12))
                        .foregroundStyle(ProfileEditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { aiConsentStore.hasConsented },
                        set: { aiConsentStore.setConsent($0) }
                    )
                )
                .labelsHidden()
                .tint(ProfileEditsPalette.ink)
                .accessibilityLabel(SaveAIConsentCopy.profileToggleTitle(language: languageSettings.language))
                .accessibilityIdentifier("profile.aiConsent")
            }
            .padding(.vertical, 8)
            Divider().overlay(ProfileEditsPalette.hairline)
            if !PrivyAuthService.shared.isReviewerDemo {
                nearbyWakeupToggleRow
                Divider().overlay(ProfileEditsPalette.hairline)
                compactButton(
                    icon: "arrow.left.arrow.right",
                    title: languageSettings.localized(
                        english: "Switch Account",
                        traditionalChinese: "切換帳號",
                        simplifiedChinese: "切换账号",
                        japanese: "アカウントを切り替え",
                        korean: "계정 전환"
                    ),
                    detail: languageSettings.localized(
                        english: "Sign out and unlink this phone to sign in to another account",
                        traditionalChinese: "登出並解除這支手機的帳號連結，以登入其他帳號",
                        simplifiedChinese: "退出登录并解除这部手机的账号关联，以登录其他账号",
                        japanese: "サインアウトしてこの端末の連携を解除し、別アカウントでサインイン",
                        korean: "로그아웃 후 이 기기의 계정 연결을 해제하고 다른 계정으로 로그인"
                    ),
                    accessibilityIdentifier: "profile.switchAccount",
                    isBusy: viewModel.isSwitchingAccount
                ) {
                    SaveHaptics.tap()
                    showSwitchAccountConfirmation = true
                }
                .disabled(viewModel.isSwitchingAccount || viewModel.isDeletingAccount)
                Divider().overlay(ProfileEditsPalette.hairline)
            }
            compactButton(
                icon: "arrow.right.square",
                title: languageSettings.text(.signOut),
                accessibilityIdentifier: "profile.signOut",
                destructive: true
            ) {
                SaveHaptics.tap()
                showSignOutConfirmation = true
            }
            .disabled(viewModel.isSwitchingAccount || viewModel.isDeletingAccount)
            Divider().overlay(ProfileEditsPalette.hairline)
            compactButton(
                icon: "trash",
                title: languageSettings.localized(
                    english: "Delete Account",
                    traditionalChinese: "刪除帳號",
                    simplifiedChinese: "删除账号",
                    japanese: "アカウントを削除",
                    korean: "계정 삭제"
                ),
                detail: languageSettings.localized(
                    english: "Permanently delete your account and saved data",
                    traditionalChinese: "永久刪除帳號與已儲存資料",
                    simplifiedChinese: "永久删除账号与已保存数据",
                    japanese: "アカウントと保存データを完全に削除します",
                    korean: "계정과 저장된 데이터를 영구적으로 삭제합니다"
                ),
                accessibilityIdentifier: "profile.deleteAccount",
                destructive: true,
                isBusy: viewModel.isDeletingAccount
            ) {
                SaveHaptics.tap()
                showDeleteAccountConfirmation = true
            }.disabled(viewModel.isDeletingAccount || viewModel.isSwitchingAccount)
        }
        .compactProfileCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.controlPocket")
    }

    private var nearbyWakeupToggleRow: some View {
        let places = passportPlaces
        let isEligible = SaveNearbyWakeupPolicy.isOptInEligible(savedPlacesCount: places.count)
        let authStatus = locationService.authorizationStatus
        let notifStatus = nearbyWakeupManager.notificationAuthorizationStatus
        let showNotificationsDenied = isEligible
            && (nearbyWakeupManager.blockedByDeniedNotifications || (nearbyWakeupManager.isEnabled && notifStatus == .denied))
        let effectiveNotifStatus: UNAuthorizationStatus = showNotificationsDenied
            ? .denied
            : (notifStatus == .denied ? .notDetermined : notifStatus)
        let needsSettingsLink = showNotificationsDenied
            || (nearbyWakeupManager.isEnabled
                && (authStatus == .denied || authStatus == .restricted || authStatus == .authorizedWhenInUse))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(ProfileEditsPalette.ink)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SaveNearbyWakeupCopy.toggleTitle(language: languageSettings.language))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                    Text(SaveNearbyWakeupCopy.toggleDetail(
                        enabled: nearbyWakeupManager.isEnabled,
                        isEligible: isEligible,
                        authorizationStatus: authStatus,
                        notificationAuthorizationStatus: effectiveNotifStatus,
                        language: languageSettings.language
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(ProfileEditsPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { nearbyWakeupManager.isEnabled },
                        set: { newValue in
                            SaveHaptics.tap()
                            Task {
                                _ = await nearbyWakeupManager.setEnabled(
                                    newValue,
                                    places: places,
                                    ownerID: currentUserID,
                                    currentLocation: locationService.currentLocation
                                )
                            }
                        }
                    )
                )
                .labelsHidden()
                .disabled(!isEligible && !nearbyWakeupManager.isEnabled)
                .tint(ProfileEditsPalette.ink)
                .accessibilityLabel(SaveNearbyWakeupCopy.toggleTitle(language: languageSettings.language))
                .accessibilityIdentifier("profile.nearbyWakeup")
            }
            if needsSettingsLink, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Button {
                    SaveHaptics.tap()
                    openURL(settingsURL)
                } label: {
                    Text(SaveNearbyWakeupCopy.openSettingsLabel(language: languageSettings.language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ProfileEditsPalette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(ProfileEditsPalette.surface, in: Capsule())
                        .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("profile.nearbyWakeup.openSettings")
                .padding(.leading, 34)
            }
        }
        .padding(.vertical, 8)
        .task {
            await nearbyWakeupManager.refreshNotificationAuthorizationStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await nearbyWakeupManager.refreshNotificationAuthorizationStatus()
            }
        }
    }

    private var offlineVaultCachedPlaces: [Place] {
        switch offlineVaultState {
        case .loaded(let places):
            return places
        case .unavailable:
            return []
        }
    }

    private var offlineVaultCitySummaries: [OfflineVaultCitySummary] {
        var counts: [String: Int] = [:]
        for place in offlineVaultCachedPlaces {
            let city = Self.offlineVaultCityLabel(for: place, language: languageSettings.language)
            counts[city, default: 0] += 1
        }
        return counts
            .map { OfflineVaultCitySummary(city: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.city.localizedCaseInsensitiveCompare(rhs.city) == .orderedAscending
            }
    }

    private var offlineTravelVaultSection: some View {
        let isVaultUnavailable = offlineVaultState == .unavailable
        let cachedPlaces = offlineVaultCachedPlaces
        let cities = offlineVaultCitySummaries
        let limit = SAVEProAccessPolicy.freeSavedPlaceLimit
        let savedCount = passportPlaces.count
        let quotaProgress = min(1.0, max(0.0, Double(savedCount) / Double(max(1, limit))))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Label(
                    languageSettings.localized(
                        english: "Offline Travel Vault",
                        traditionalChinese: "離線旅遊包",
                        simplifiedChinese: "离线旅行包",
                        japanese: "オフライン旅行パック",
                        korean: "오프라인 여행 보관함"
                    ),
                    systemImage: "airplane.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ProfileEditsPalette.ink)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(
                        systemName: isVaultUnavailable
                            ? "exclamationmark.triangle.fill"
                            : (cachedPlaces.isEmpty ? "tray" : "checkmark.circle.fill")
                    )
                    .font(.caption2.weight(.semibold))
                    Text(
                        isVaultUnavailable
                            ? languageSettings.localized(
                                english: "Unavailable",
                                traditionalChinese: "無法讀取",
                                simplifiedChinese: "无法读取",
                                japanese: "読み込めません",
                                korean: "읽을 수 없음"
                            )
                            : cachedPlaces.isEmpty
                                ? languageSettings.localized(
                                    english: "Not cached",
                                    traditionalChinese: "尚未快取",
                                    simplifiedChinese: "尚未缓存",
                                    japanese: "未キャッシュ",
                                    korean: "캐시 없음"
                                )
                                : languageSettings.localized(
                                    english: "\(cachedPlaces.count) cached",
                                    traditionalChinese: "已快取 \(cachedPlaces.count) 筆",
                                    simplifiedChinese: "已缓存 \(cachedPlaces.count) 条",
                                    japanese: "\(cachedPlaces.count) 件キャッシュ済み",
                                    korean: "\(cachedPlaces.count)곳 캐시됨"
                                )
                    )
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                }
                .foregroundStyle(isVaultUnavailable ? ProfileEditsPalette.destructive : ProfileEditsPalette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(ProfileEditsPalette.surface, in: Capsule())
                .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
            }

            Text(
                isVaultUnavailable
                    ? languageSettings.localized(
                        english: "Unable to read local offline storage right now.",
                        traditionalChinese: "暫時無法讀取本機離線資料庫。",
                        simplifiedChinese: "暂时无法读取本地离线数据库。",
                        japanese: "現在ローカルのオフラインデータを読み込めません。",
                        korean: "지금은 로컬 오프라인 저장소를 읽을 수 없어요."
                    )
                    : cachedPlaces.isEmpty
                        ? languageSettings.localized(
                            english: "Saved places cache automatically for offline addresses & taxi cards.",
                            traditionalChinese: "儲存後自動快取，無網路也能查地址與大字卡。",
                            simplifiedChinese: "保存后自动缓存，无网络也能查地址和给司机看大字卡。",
                            japanese: "保存した場所は自動キャッシュされ、オフラインでも住所やタクシーカードを確認できます。",
                            korean: "저장한 장소는 자동 캐시되어 오프라인에서도 주소와 택시 카드를 확인할 수 있어요."
                        )
                        : languageSettings.localized(
                            english: "Addresses & Show Driver cards available offline.",
                            traditionalChinese: "無網路也能查地址與給司機看大字卡",
                            simplifiedChinese: "无网络也能查地址和给司机看大字卡",
                            japanese: "オフラインでも住所とドライバー提示カードが使えます。",
                            korean: "오프라인에서도 주소와 기사님께 보여주기 카드를 쓸 수 있어요."
                        )
            )
            .font(.caption)
            .foregroundStyle(ProfileEditsPalette.muted)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)

            if !cities.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(cities) { item in
                            HStack(spacing: 5) {
                                Text(item.city)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ProfileEditsPalette.ink)
                                Text("\(item.count)")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(ProfileEditsPalette.muted)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(ProfileEditsPalette.surface, in: Capsule())
                            .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 0.75))
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(languageSettings.localized(
                        english: "Saved Place Quota",
                        traditionalChinese: "收藏額度",
                        simplifiedChinese: "收藏额度",
                        japanese: "保存枠",
                        korean: "저장 한도"
                    ))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ProfileEditsPalette.muted)
                    Spacer(minLength: 8)
                    Text(
                        viewModel.profile.isPremium
                            ? languageSettings.localized(
                                english: "Savvy Pro · Unlimited",
                                traditionalChinese: "Savvy Pro 無上限",
                                simplifiedChinese: "Savvy Pro 无上限",
                                japanese: "Savvy Pro・無制限",
                                korean: "Savvy Pro · 무제한"
                            )
                            : languageSettings.localized(
                                english: "\(savedCount) / \(limit) saved",
                                traditionalChinese: "已存 \(savedCount) / \(limit)",
                                simplifiedChinese: "已存 \(savedCount) / \(limit)",
                                japanese: "保存済み \(savedCount) / \(limit)",
                                korean: "\(savedCount) / \(limit) 저장됨"
                            )
                    )
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(ProfileEditsPalette.ink)
                }

                if !viewModel.profile.isPremium {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(ProfileEditsPalette.surface)
                            Capsule()
                                .fill(ProfileEditsPalette.ink)
                                .frame(width: max(savedCount > 0 ? 6 : 0, geo.size.width * quotaProgress))
                        }
                    }
                    .frame(height: 5)
                }
            }
            .padding(.top, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.offlineVault")
    }

    private func refreshOfflineVaultSnapshot() {
        if let previewPlaces = previewOfflineVaultPlaces {
            offlineVaultState = .loaded(previewPlaces)
            return
        }
        let vault = PrivyAuthService.shared.isReviewerDemo
            ? ReviewDemoStorage.localVaultService
            : SaveLocalVaultService.shared
        do {
            let loaded = try vault.confirmedPlaces(belongingTo: currentUserID)
            offlineVaultState = .loaded(loaded)
        } catch {
            offlineVaultState = .unavailable
        }
    }

    private func restorePurchasesFromProfile() async {
        isRestoringPurchases = true
        defer { isRestoringPurchases = false }
        switch await SaveStoreKitService.shared.restorePurchases() {
        case .success:
            await viewModel.loadProfile()
            restoreStatusMessage = languageSettings.localized(
                english: "Purchases restored.",
                traditionalChinese: "已恢復購買。",
                simplifiedChinese: "已恢复购买。",
                japanese: "購入を復元しました。",
                korean: "구매가 복원되었습니다."
            )
        case .failed(let message):
            restoreStatusMessage = message
        case .unavailable:
            restoreStatusMessage = languageSettings.localized(
                english: "Nothing to restore yet.",
                traditionalChinese: "目前沒有可恢復的購買。",
                simplifiedChinese: "目前没有可恢复的购买。",
                japanese: "復元できる購入はまだありません。",
                korean: "복원할 구매 내역이 아직 없습니다."
            )
        case .userCancelled, .pending:
            break
        }
    }

    private static func offlineVaultCityLabel(for place: Place, language: AppLanguage) -> String {
        let addr = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = addr.lowercased()
        let knownCities: [(match: [String], en: String, zhHant: String, zhHans: String, ja: String, ko: String)] = [
            (["台北市", "臺北市", "taipei"], "Taipei", "台北", "台北", "台北", "타이베이"),
            (["新北市", "new taipei"], "New Taipei", "新北", "新北", "新北", "신베이"),
            (["台中市", "臺中市", "taichung"], "Taichung", "台中", "台中", "台中", "타이중"),
            (["台南市", "臺南市", "tainan"], "Tainan", "台南", "台南", "台南", "타이난"),
            (["高雄市", "kaohsiung"], "Kaohsiung", "高雄", "高雄", "高雄", "가오슝"),
            (["上海市", "上海", "shanghai"], "Shanghai", "上海", "上海", "上海", "상하이"),
            (["北京市", "北京", "beijing"], "Beijing", "北京", "北京", "北京", "베이징"),
            (["深圳市", "深圳", "shenzhen"], "Shenzhen", "深圳", "深圳", "深圳", "선전"),
            (["廣州市", "广州市", "廣州", "广州", "guangzhou"], "Guangzhou", "廣州", "广州", "広州", "광저우"),
            (["成都市", "成都", "chengdu"], "Chengdu", "成都", "成都", "成都", "청두"),
            (["杭州市", "杭州", "hangzhou"], "Hangzhou", "杭州", "杭州", "杭州", "항저우"),
            (["東京", "东京", "tokyo"], "Tokyo", "東京", "东京", "東京", "도쿄"),
            (["大阪", "osaka"], "Osaka", "大阪", "大阪", "大阪", "오사카"),
            (["京都", "kyoto"], "Kyoto", "京都", "京都", "京都", "교토"),
            (["首爾", "首尔", "seoul"], "Seoul", "首爾", "首尔", "ソウル", "서울"),
            (["香港", "hong kong"], "Hong Kong", "香港", "香港", "香港", "홍콩"),
            (["澳門", "澳门", "macau", "macao"], "Macau", "澳門", "澳门", "マカオ", "마카오"),
            (["新加坡", "singapore"], "Singapore", "新加坡", "新加坡", "シンガポール", "싱가포르"),
            (["曼谷", "bangkok"], "Bangkok", "曼谷", "曼谷", "バンコク", "방콕"),
            (["倫敦", "伦敦", "london"], "London", "倫敦", "伦敦", "ロンドン", "런던"),
            (["巴黎", "paris"], "Paris", "巴黎", "巴黎", "パリ", "파리"),
            (["紐約", "纽约", "new york"], "New York", "紐約", "纽约", "ニューヨーク", "뉴욕"),
        ]
        for entry in knownCities {
            if entry.match.contains(where: { addr.contains($0) || lowered.contains($0) }) {
                return language.localized(
                    english: entry.en,
                    traditionalChinese: entry.zhHant,
                    simplifiedChinese: entry.zhHans,
                    japanese: entry.ja,
                    korean: entry.ko
                )
            }
        }
        let area = place.shareAreaLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !area.isEmpty { return area }
        return language.localized(
            english: "Other",
            traditionalChinese: "其他地點",
            simplifiedChinese: "其他地点",
            japanese: "その他",
            korean: "기타"
        )
    }

    private func compactHeading(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(ProfileEditsPalette.muted)
            .padding(.bottom, 4)
    }

    private func compactButton(icon: String, title: String, detail: String? = nil,
                               accessibilityIdentifier: String, destructive: Bool = false, isBusy: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CompactProfileRow(icon: icon, title: title, detail: detail, destructive: destructive, isBusy: isBusy)
        }.savvyPressFeedback().accessibilityIdentifier(accessibilityIdentifier)
    }

    private func editIdentity() {
        draftDisplayName = viewModel.profile.displayName
        draftAvatarData = nil
        showEditProfile = true
    }

    var body: some View {
        NavigationStack {
            passportRoot
        }
        .onChange(of: requestsConnections) { _, requested in
            if requested { requestsConnections = false }
        }
        .onAppear {
            if requestsConnections { requestsConnections = false }
            if localSavedPlaces.isEmpty { localSavedPlaces = savedPlaces }
            refreshOfflineVaultSnapshot()
        }
        .onChange(of: savedPlaces.count) { _, _ in
            localSavedPlaces = savedPlaces
            refreshOfflineVaultSnapshot()
        }
        .task(id: currentUserID) {
            viewModel.resetForCurrentSession()
            draftAvatarData = nil
            showEditProfile = false
            showSwitchAccountConfirmation = false
            localSavedPlaces = savedPlaces
            refreshOfflineVaultSnapshot()
            await viewModel.loadProfile()
        }
        .onChange(of: savedPlaces) { _, places in
            localSavedPlaces = places
            refreshOfflineVaultSnapshot()
        }
        .sheet(isPresented: $showEditProfile) {
            EditProfileSheet(
                displayName: $draftDisplayName,
                avatarURLString: viewModel.profile.avatarUrl,
                selectedAvatarData: $draftAvatarData,
                localAvatarData: viewModel.localAvatarData,
                isSaving: viewModel.isSaving,
                errorMessage: viewModel.errorMessage,
                onCancel: { showEditProfile = false },
                onSave: {
                    let saved = await viewModel.updateProfile(displayName: draftDisplayName, avatarData: draftAvatarData)
                    if saved { showEditProfile = false }
                }
            )
        }
        .sheet(isPresented: $showLanguageSettings) {
            ProfileLanguageSettingsSheet()
        }
        .fullScreenCover(isPresented: $showProPaywall) {
            SavvyPaywallView(trigger: .passport)
                .environment(\.appLanguageSettings, languageSettings)
        }
        .confirmationDialog(
            languageSettings.localized(
                english: "Switch to another account?",
                traditionalChinese: "要切換到其他帳號嗎？",
                simplifiedChinese: "要切换到其他账号吗？",
                japanese: "別のアカウントに切り替えますか？",
                korean: "다른 계정으로 전환할까요?"
            ),
            isPresented: $showSwitchAccountConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                languageSettings.localized(
                    english: "Switch Account",
                    traditionalChinese: "切換帳號",
                    simplifiedChinese: "切换账号",
                    japanese: "アカウントを切り替え",
                    korean: "계정 전환"
                )
            ) {
                Task { _ = await viewModel.switchAccount() }
            }
            .accessibilityIdentifier("profile.switchAccount.confirm")
            Button(languageSettings.localized(
                english: "Cancel",
                traditionalChinese: "取消",
                simplifiedChinese: "取消",
                japanese: "キャンセル",
                korean: "취소"
            ), role: .cancel) {}
        } message: {
            Text(languageSettings.localized(
                english: "Savvy will sign out and unlink this phone from your current account so you can sign in to another account cleanly. Your saved places remain safe in your account and on this device.",
                traditionalChinese: "Savvy 會登出並解除這支手機與目前帳號的連結，讓你可以順利登入其他帳號。你原本帳號裡的雲端與本機收藏資料都不會被刪除。",
                simplifiedChinese: "Savvy 会退出登录并解除这部手机与当前账号的关联，让你可以顺利登录其他账号。你原账号里的云端和本地收藏数据都不会被删除。",
                japanese: "サインアウトしてこの端末と現在のアカウントの連携を解除し、別のアカウントでそのままサインインできるようにします。元のアカウントのクラウドデータや端末内データは削除されません。",
                korean: "로그아웃 후 이 기기와 현재 계정의 연결을 해제하여 다른 계정으로 바로 로그인할 수 있습니다. 기존 계정의 클라우드 및 기기 저장 데이터는 삭제되지 않습니다."
            ))
        }
        .confirmationDialog(
            languageSettings.localized(
                english: "Permanently delete your account?",
                traditionalChinese: "要永久刪除帳號嗎？",
                simplifiedChinese: "要永久删除账号吗？",
                japanese: "アカウントを完全に削除しますか？",
                korean: "계정을 영구적으로 삭제할까요?"
            ),
            isPresented: $showDeleteAccountConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                languageSettings.localized(
                    english: "Delete Account",
                    traditionalChinese: "刪除帳號",
                    simplifiedChinese: "删除账号",
                    japanese: "アカウントを削除",
                    korean: "계정 삭제"
                ),
                role: .destructive
            ) {
                Task { _ = await viewModel.deleteAccount() }
            }
            Button(languageSettings.localized(
                english: "Cancel",
                traditionalChinese: "取消",
                simplifiedChinese: "取消",
                japanese: "キャンセル",
                korean: "취소"
            ), role: .cancel) {}
        } message: {
            Text(languageSettings.localized(
                english: "This deletes your Savvy account and saved places. This cannot be undone.",
                traditionalChinese: "這會刪除你的 Savvy 帳號與已儲存地點，而且無法復原。",
                simplifiedChinese: "这会删除你的 Savvy 账号和已保存地点，且无法恢复。",
                japanese: "Savvy アカウントと保存した場所がすべて削除されます。この操作は取り消せません。",
                korean: "Savvy 계정과 저장된 장소가 모두 삭제됩니다. 이 작업은 되돌릴 수 없습니다."
            ))
        }
    }
}

// MARK: - Edit Profile

private struct EditProfileSheet: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Binding var displayName: String
    let avatarURLString: String?
    @Binding var selectedAvatarData: Data?
    let localAvatarData: Data?
    let isSaving: Bool
    let errorMessage: String?
    let onCancel: () -> Void
    let onSave: () async -> Void
    @FocusState private var isNameFocused: Bool
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var photoError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 16) {
                        EditableProfileAvatar(avatarURLString: avatarURLString,
                                              selectedAvatarData: selectedAvatarData,
                                              localAvatarData: localAvatarData)
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label(languageSettings.localized(
                                english: "Choose photo",
                                traditionalChinese: "選擇照片",
                                simplifiedChinese: "选择照片",
                                japanese: "写真を選ぶ",
                                korean: "사진 선택"
                            ), systemImage: "camera")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ProfileEditsPalette.ink)
                                .padding(.horizontal, 18).frame(minHeight: 44)
                                .background(ProfileEditsPalette.surface, in: Capsule())
                                .overlay(Capsule().stroke(ProfileEditsPalette.hairline, lineWidth: 1))
                        }
                        .savvyPressFeedback().disabled(isSaving)
                        .accessibilityIdentifier("profile.editPhoto")
                        Text(languageSettings.localized(
                            english: "Your photo is saved for this account on this device.",
                            traditionalChinese: "照片會保存在這台裝置，僅用於此帳號。",
                            simplifiedChinese: "照片会保存在这台设备上，仅用于此账号。",
                            japanese: "写真はこのデバイスのこのアカウントにのみ保存されます。",
                            korean: "사진은 이 기기의 현재 계정에만 저장됩니다."
                        ))
                            .font(.caption).foregroundStyle(ProfileEditsPalette.muted)
                            .multilineTextAlignment(.center)
                        if let photoError { Text(photoError).font(.caption).foregroundStyle(ProfileEditsPalette.destructive) }
                    }
                    .frame(maxWidth: .infinity).compactProfileCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text(languageSettings.text(.passportName))
                            .font(.caption.weight(.semibold)).foregroundStyle(ProfileEditsPalette.muted)
                        TextField(languageSettings.text(.name), text: $displayName)
                            .font(.title3.weight(.semibold)).foregroundStyle(ProfileEditsPalette.ink)
                            .textInputAutocapitalization(.words).focused($isNameFocused)
                            .padding(.horizontal, 14).frame(minHeight: 52)
                            .background(ProfileEditsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ProfileEditsPalette.hairline, lineWidth: 1))
                            .savvyInputFeedback()
                            .accessibilityIdentifier("profile.editName")
                        if let errorMessage {
                            Text(errorMessage).font(.subheadline).foregroundStyle(ProfileEditsPalette.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(languageSettings.text(.accountManagedByLogin))
                                .font(.caption).foregroundStyle(ProfileEditsPalette.muted)
                        }
                    }.compactProfileCard()
                }.padding(20)
            }
            .background(ProfileEditsPalette.canvas.ignoresSafeArea()).tint(ProfileEditsPalette.ink)
            .navigationTitle(languageSettings.localized(
                english: "Edit profile",
                traditionalChinese: "編輯個人資料",
                simplifiedChinese: "编辑个人资料",
                japanese: "プロフィールを編集",
                korean: "프로필 편집"
            ))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(languageSettings.localized(
                        english: "Cancel",
                        traditionalChinese: "取消",
                        simplifiedChinese: "取消",
                        japanese: "キャンセル",
                        korean: "취소"
                    )) {
                        SaveHaptics.tap()
                        onCancel()
                    }.frame(minWidth: 44, minHeight: 44).disabled(isSaving)
                        .savvyPressFeedback(plain: false)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        SaveHaptics.stamp()
                        Task { await onSave() }
                    } label: {
                        Text(isSaving ? languageSettings.text(.saving) : languageSettings.text(.save))
                            .font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                    }.disabled(isSaving).savvyPressFeedback(plain: false)
                        .accessibilityIdentifier("profile.editSave")
                }
            }
        }
        .onAppear {
            isNameFocused = true
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task { await loadSelectedPhoto(item) }
        }
    }

    private func loadSelectedPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                photoError = languageSettings.localized(
                    english: "Couldn’t load that photo.",
                    traditionalChinese: "無法載入這張照片。",
                    simplifiedChinese: "无法加载这张照片。",
                    japanese: "その写真を読み込めませんでした。",
                    korean: "해당 사진을 불러올 수 없어요."
                )
                return
            }
            selectedAvatarData = data
            photoError = nil
        } catch {
            print("Failed to load selected profile photo: \(error.localizedDescription)")
            photoError = languageSettings.localized(
                english: "Couldn’t load that photo. Please try another one.",
                traditionalChinese: "無法載入這張照片，請換一張試試。",
                simplifiedChinese: "无法加载这张照片，请换一张试试。",
                japanese: "その写真を読み込めませんでした。別の写真をお試しください。",
                korean: "해당 사진을 불러올 수 없어요. 다른 사진을 선택해 주세요."
            )
        }
    }
}

private struct EditableProfileAvatar: View {
    let avatarURLString: String?
    let selectedAvatarData: Data?
    let localAvatarData: Data?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let selectedAvatarData, let image = UIImage(data: selectedAvatarData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProfileAvatarView(avatarURLString: avatarURLString, localAvatarData: localAvatarData, size: 92)
            }

            Image(systemName: "camera.fill")
                .font(.caption.weight(.bold))
                .foregroundColor(ProfileEditsPalette.ink)
                .frame(width: 28, height: 28)
                .background(ProfileEditsPalette.surface)
                .overlay(Circle().stroke(ProfileEditsPalette.hairline, lineWidth: 1.2))
                .clipShape(Circle())
                .offset(x: 2, y: 2)
        }
        .frame(width: 92, height: 92)
        .clipShape(Circle())
        .overlay(Circle().stroke(ProfileEditsPalette.hairline, lineWidth: 2))
    }
}

private struct ProfileAvatarView: View {
    let avatarURLString: String?
    var localAvatarData: Data? = nil
    var size: CGFloat

    var body: some View {
        Group {
            if let localAvatarData, let image = UIImage(data: localAvatarData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let localImage {
                Image(uiImage: localImage)
                    .resizable()
                    .scaledToFill()
            } else if let remoteURL {
                CachedAsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        Image("SavvyLogo")
                            .resizable()
                            .scaledToFill()
                    }
                }
            } else {
                Image("SavvyLogo")
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(ProfileEditsPalette.hairline, lineWidth: 1.6))
    }

    private var remoteURL: URL? {
        guard let avatarURLString,
              let url = URL(string: avatarURLString),
              url.isFileURL == false
        else { return nil }
        return url
    }

    private var localImage: UIImage? {
        guard let avatarURLString,
              let url = URL(string: avatarURLString),
              url.isFileURL
        else { return nil }
        return SavvyLocalImageCache.mutableFileImage(at: url)
    }
}

private struct ProfileLanguageSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(languageSettings.text(.languageDescription))
                        .font(.subheadline).foregroundStyle(ProfileEditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) {
                        ForEach(AppLanguagePreference.allCases) { preference in
                            let isSelected = languageSettings.preference == preference
                            Button {
                                SaveHaptics.select()
                                withAnimation(reduceMotion ? nil : SaveTheme.Motion.standardSpring) {
                                    languageSettings.preference = preference
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Text(preference.displayName(language: languageSettings.language))
                                        .font(.body.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(ProfileEditsPalette.ink)
                                    Spacer(minLength: 8)
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(isSelected ? ProfileEditsPalette.ink : ProfileEditsPalette.muted.opacity(0.45))
                                }
                                .padding(.horizontal, 16).frame(minHeight: 52)
                                .background(ProfileEditsPalette.surface,
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(isSelected ? ProfileEditsPalette.ink : ProfileEditsPalette.hairline,
                                                lineWidth: isSelected ? 1.5 : 0.75)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .savvyPressFeedback()
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityIdentifier("profile.languageOption.\(preference.id)")
                        }
                    }.compactProfileCard()
                }.padding(20)
            }
            .background(ProfileEditsPalette.canvas.ignoresSafeArea()).tint(ProfileEditsPalette.ink)
            .navigationTitle(languageSettings.text(.chooseLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(languageSettings.localized(
                        english: "Done",
                        traditionalChinese: "完成",
                        simplifiedChinese: "完成",
                        japanese: "完了",
                        korean: "완료"
                    )) {
                        SaveHaptics.tap()
                        dismiss()
                    }.frame(minWidth: 44, minHeight: 44)
                        .savvyPressFeedback(plain: false)
                        .accessibilityIdentifier("profile.language.close")
                }
            }
        }
    }
}

#Preview {
    ProfileView(requestsConnections: .constant(false))
        .environment(\.appLanguageSettings, AppLanguageSettings())
}
