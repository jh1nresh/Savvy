import Foundation
import UIKit
import CryptoKit

@MainActor
final class ProfileViewModel: ObservableObject {
    @Published var profile: UserProfile = .empty
    @Published var isLoading = false
    @Published var isSaving = false
    @Published var isDeletingAccount = false
    @Published var isSwitchingAccount = false
    @Published private(set) var hasPendingAccountDeletion = false
    @Published var errorMessage: String?
    @Published private(set) var localAvatarData: Data?
    @Published private(set) var passportDetails = PassportDetails()
    @Published private(set) var identityOwnerID: String?

    private let supabaseService: SupabaseServiceProtocol
    private let authService: PrivyAuthService
    private let accountDeletionService: AccountDeletionProviding
    private let avatarStore: ProfileAvatarStore
    private let saveLocalVaultService: SaveLocalVaultService
    private let pendingPlaceImportService: PendingPlaceImportService
    private let accountReferenceStore: AccountReferenceStoring
    private let verifiedOwnerStore: AccountVerifiedOwnerStoring
    private let fetchProfileRemotely: (String) async throws -> UserProfile?
    private var identityLoadID = UUID()
    private let updateProfileRemotely: (UserProfile) async throws -> Void
    private let currentUserIDProvider: () -> String?
    private let reviewerDemoProvider: () -> Bool
    private let clearReviewerDemoData: () -> Void
    private let signOutReviewerDemo: (() async -> Void)?
    private let reviewerDemoHasProProvider: () -> Bool
    private var loadedUserID: String?
    // A live request owns its intent across Profile instances in this process.
    // A process restart naturally has no lease and can recover the durable scope.
    private static var inFlightAccountDeletionIDs = Set<UUID>()

    init(
        supabaseService: SupabaseServiceProtocol = SupabaseService.shared,
        accountDeletionService: AccountDeletionProviding = SupabaseService.shared,
        avatarStore: ProfileAvatarStore = .shared,
        saveLocalVaultService: SaveLocalVaultService = .shared,
        pendingPlaceImportService: PendingPlaceImportService = .shared,
        accountReferenceStore: AccountReferenceStoring = KeychainAccountReferenceStore.shared,
        verifiedOwnerStore: AccountVerifiedOwnerStoring = UserDefaultsAccountVerifiedOwnerStore.shared,
        fetchProfileRemotely: ((String) async throws -> UserProfile?)? = nil,
        updateProfileRemotely: ((UserProfile) async throws -> Void)? = nil,
        currentUserIDProvider: @escaping () -> String? = { PrivyAuthService.shared.currentUserId },
        reviewerDemoProvider: @escaping () -> Bool = { PrivyAuthService.shared.isReviewerDemo },
        clearReviewerDemoData: @escaping () -> Void = { ReviewDemoStorage.clearIsolatedDemoData() },
        signOutReviewerDemo: (() async -> Void)? = nil,
        reviewerDemoHasProProvider: @escaping () -> Bool = { !SaveStoreKitService.shared.purchasedProductIDs.isEmpty }
    ) {
        self.supabaseService = supabaseService
        self.accountDeletionService = accountDeletionService
        self.avatarStore = avatarStore
        self.saveLocalVaultService = saveLocalVaultService
        self.pendingPlaceImportService = pendingPlaceImportService
        self.accountReferenceStore = accountReferenceStore
        self.verifiedOwnerStore = verifiedOwnerStore
        self.fetchProfileRemotely = fetchProfileRemotely ?? { userID in
            try await supabaseService.fetchProfile(for: userID)
        }
        self.updateProfileRemotely = updateProfileRemotely ?? { profile in
            try await supabaseService.updateProfile(profile)
        }
        self.currentUserIDProvider = currentUserIDProvider
        self.reviewerDemoProvider = reviewerDemoProvider
        self.clearReviewerDemoData = clearReviewerDemoData
        self.signOutReviewerDemo = signOutReviewerDemo
        self.reviewerDemoHasProProvider = reviewerDemoHasProProvider
        self.authService = PrivyAuthService.shared
    }

    var isAuthenticated: Bool { authService.isAuthenticated }

    func refreshPendingAccountDeletionState() {
        hasPendingAccountDeletion = ((try? saveLocalVaultService.pendingAccountDeletionIntent()) != nil)
    }

    func resetForCurrentSession() {
        let userID = reviewerDemoProvider() ? nil : currentUserIDProvider()
        guard loadedUserID != userID || userID == nil else { return }
        loadedUserID = userID
        identityLoadID = UUID()
        isLoading = false
        profile = .empty
        identityOwnerID = nil
        localAvatarData = nil
        passportDetails = PassportDetails()
        errorMessage = nil
    }

    @discardableResult
    func finishPendingAccountDeletionIfNeeded() async -> Bool {
        guard !isDeletingAccount else { return false }
        // Recovery is local-only and works even when the deleted identity can no
        // longer sign in. Unknown remote outcomes never trigger an automatic DELETE.
        do {
            if let pending = try saveLocalVaultService.pendingAccountDeletionIntent() {
                guard !Self.inFlightAccountDeletionIDs.contains(pending.id) else {
                    hasPendingAccountDeletion = true
                    return true
                }
                let generation = authService.sessionGeneration
                Self.inFlightAccountDeletionIDs.insert(pending.id)
                defer { Self.inFlightAccountDeletionIDs.remove(pending.id) }
                try await finishLocalAccountDeletion(pending, sessionGeneration: generation)
                hasPendingAccountDeletion = false
                errorMessage = pending.remoteOutcome == .succeeded
                    ? localized(
                        english: "Previous account’s local data has been cleared.",
                        traditionalChinese: "先前帳號的本機資料已清除完成。",
                        simplifiedChinese: "先前账号的本地数据已清除完成。",
                        japanese: "以前のアカウントの端末データを削除しました。",
                        korean: "이전 계정의 기기 데이터를 정리했어요."
                    )
                    : localized(
                        english: "Data on this device is cleared, but we couldn’t confirm account deletion yet. Try again if needed.",
                        traditionalChinese: "這支手機上的資料已清除，但尚未確認帳號是否完全刪除，如有需要請再試一次。",
                        simplifiedChinese: "这部手机上的数据已清除，但尚未确认账号是否完全删除，如有需要请重试。",
                        japanese: "この端末のデータは削除されましたが、アカウント削除の確認がまだ完了していません。必要に応じて再度お試しください。",
                        korean: "이 기기의 데이터는 삭제되었지만 계정 삭제 확인이 아직 끝나지 않았어요. 필요하면 다시 시도해 주세요."
                    )
                return true
            }
            hasPendingAccountDeletion = false
            return false
        } catch {
            print("Pending local account cleanup failed: \(error.localizedDescription)")
            hasPendingAccountDeletion = true
            errorMessage = localized(
                english: "Couldn’t finish clearing data on this device. Please try again.",
                traditionalChinese: "未能完成清除這支手機上的資料，請再試一次。",
                simplifiedChinese: "未能完成清除这部手机上的数据，请再试一次。",
                japanese: "この端末のデータ削除を完了できませんでした。もう一度お試しください。",
                korean: "이 기기의 데이터 삭제를 완료하지 못했어요. 다시 시도해 주세요."
            )
            return true
        }
    }

    func loadProfile() async {
        guard !isDeletingAccount else { return }
        resetForCurrentSession()
        if await finishPendingAccountDeletionIfNeeded() {
            return
        }
        if let owner = currentUserIDProvider(), !reviewerDemoProvider() {
            passportDetails = avatarStore.loadPassport(for: owner)
        }
        await fetchIdentity(migratingLegacyAvatar: true)
    }

    /// Read-only Passport identity. Opening the notebook must never complete
    /// account-deletion cleanup or migrate files, and must never show mock data.
    func loadPassportIdentity() async {
        resetForCurrentSession()
        guard !isDeletingAccount, !reviewerDemoProvider() else { return }
        guard supabaseService.isConfigured else {
            errorMessage = localized(
                english: "Account details aren’t available right now. Your saved places are safe.",
                traditionalChinese: "目前暫時無法讀取帳號資料，你的收藏地點都安全保留著。",
                simplifiedChinese: "目前暂时无法读取账号资料，你的收藏地点都安全保留着。",
                japanese: "現在アカウント情報を読み込めません。保存した場所はそのまま残っています。",
                korean: "지금은 계정 정보를 불러올 수 없어요. 저장한 장소는 안전하게 보관되어 있습니다."
            )
            return
        }
        await fetchIdentity(migratingLegacyAvatar: false)
    }

    private func fetchIdentity(migratingLegacyAvatar: Bool) async {
        if reviewerDemoProvider() {
            profile.isPremium = reviewerDemoHasProProvider()
            errorMessage = nil
            return
        }
        guard let userId = currentUserIDProvider() else { return }
        let requestID = UUID()
        identityLoadID = requestID
        localAvatarData = avatarStore.load(for: userId)
        isLoading = true
        errorMessage = nil
        defer { if identityLoadID == requestID { isLoading = false } }

        do {
            if let profile = try await fetchProfileRemotely(userId) {
                guard !Task.isCancelled, identityLoadID == requestID, currentUserIDProvider() == userId, !reviewerDemoProvider() else { return }
                self.profile = profile
                self.identityOwnerID = userId
                if migratingLegacyAvatar, localAvatarData == nil {
                    localAvatarData = try? avatarStore.migrateLegacyAvatarIfNeeded(
                        from: profile.avatarUrl,
                        for: userId
                    )
                }
            }
        } catch is CancellationError {
            // View lifecycle cancelled the profile load; do not surface as a user-facing error.
        } catch {
            if (error as? URLError)?.code == .cancelled {
                // URLSession cancellation is expected when the view task is torn down.
                return
            }
            guard identityLoadID == requestID, currentUserIDProvider() == userId, !reviewerDemoProvider() else { return }
            errorMessage = localized(
                english: "Couldn’t load your profile right now. Check your connection and try again.",
                traditionalChinese: "目前無法載入個人資料，請檢查網路後再試一次。",
                simplifiedChinese: "目前无法加载个人资料，请检查网络后再试一次。",
                japanese: "現在プロフィールを読み込めませんでした。通信環境を確認してもう一度お試しください。",
                korean: "지금은 프로필을 불러올 수 없어요. 연결을 확인한 뒤 다시 시도해 주세요."
            )
            print("Failed to load profile: \(error)")
        }
    }

    func saveEditor(owner: String?, displayName: String, avatarData: Data?, details: PassportDetails) async -> Bool {
        guard let owner, !owner.isEmpty, owner == currentUserIDProvider(), owner == loadedUserID,
              !isSaving, !isDeletingAccount, !hasPendingAccountDeletion, !reviewerDemoProvider() else { return false }
        if avatarData != nil || displayName != profile.displayName {
            guard await updateProfile(displayName: displayName, avatarData: avatarData) else { return false }
        }
        guard owner == currentUserIDProvider(), owner == loadedUserID, !reviewerDemoProvider(),
              !isDeletingAccount, !hasPendingAccountDeletion else { return false }
        guard details != passportDetails else { return true }
        do {
            try avatarStore.savePassport(details, for: owner)
            passportDetails = details
            return true
        } catch {
            errorMessage = localized(
                english: "Couldn’t save private details on this device.",
                traditionalChinese: "無法在這台裝置儲存私人資料。",
                simplifiedChinese: "无法在这台设备上保存私人资料。",
                japanese: "この端末に個人情報を保存できませんでした。",
                korean: "이 기기에 개인 정보를 저장하지 못했어요."
            )
            return false
        }
    }

    func updateDisplayName(_ displayName: String) async -> Bool {
        await updateProfile(displayName: displayName, avatarData: nil)
    }

    func updateProfile(displayName: String, avatarData: Data?) async -> Bool {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = localized(
                english: "Please enter a name.",
                traditionalChinese: "請輸入名稱。",
                simplifiedChinese: "请输入名称。",
                japanese: "名前を入力してください。",
                korean: "이름을 입력해 주세요."
            )
            return false
        }

        guard let savingUserID = currentUserIDProvider(), !reviewerDemoProvider() else { return false }
        let previousProfile = profile
        let pendingAvatarData: Data?
        do {
            pendingAvatarData = try avatarData.map(normalizedAvatarData)
        } catch {
            print("Failed to prepare profile photo: \(error.localizedDescription)")
            errorMessage = localized(
                english: "Couldn’t use that photo. Please choose another image.",
                traditionalChinese: "無法使用這張照片，請換一張試試。",
                simplifiedChinese: "无法使用这张照片，请换一张试试。",
                japanese: "その写真を使用できませんでした。別の画像をお選びください。",
                korean: "이 사진은 사용할 수 없어요. 다른 사진을 선택해 주세요."
            )
            return false
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        // A Passport photo has no cloud representation. Persist it before any
        // profile API request so an offline name update cannot discard it.
        do {
            if let pendingAvatarData {
                try avatarStore.save(pendingAvatarData, for: savingUserID)
            }
            guard currentUserIDProvider() == savingUserID, !reviewerDemoProvider() else {
                resetForCurrentSession()
                return false
            }
            if let pendingAvatarData {
                localAvatarData = pendingAvatarData
            }
        } catch {
            print("Failed to save profile photo locally: \(error.localizedDescription)")
            errorMessage = localized(
                english: "Couldn’t save your photo right now. Please try again.",
                traditionalChinese: "目前無法儲存照片，請再試一次。",
                simplifiedChinese: "目前无法保存照片，请再试一次。",
                japanese: "写真を保存できませんでした。もう一度お試しください。",
                korean: "사진을 저장하지 못했어요. 다시 시도해 주세요."
            )
            return false
        }

        guard trimmedName != previousProfile.displayName else { return true }

        var updatedProfile = previousProfile
        updatedProfile.displayName = trimmedName
        // Device files are not cloud avatar URLs. A name update is the only
        // remaining reason to write this profile row, so omit the old value.
        if updatedProfile.avatarUrl.flatMap(URL.init(string:))?.isFileURL == true {
            updatedProfile.avatarUrl = nil
        }
        profile = updatedProfile

        do {
            try await updateProfileRemotely(updatedProfile)
            guard currentUserIDProvider() == savingUserID, !reviewerDemoProvider() else {
                resetForCurrentSession()
                return false
            }
            return true
        } catch {
            guard currentUserIDProvider() == savingUserID, !reviewerDemoProvider() else {
                resetForCurrentSession()
                return false
            }
            profile = previousProfile
            print("Failed to update profile: \(error)")
            if pendingAvatarData != nil {
                errorMessage = localized(
                    english: "Photo saved on this device. Couldn’t update your name right now—try again in a moment.",
                    traditionalChinese: "照片已保存在這支手機上，但暫時無法更新名稱，請稍後再試。",
                    simplifiedChinese: "照片已保存在这部手机上，但暂时无法更新名称，请稍后再试。",
                    japanese: "写真はこの端末に保存されましたが、名前を更新できませんでした。少ししてからもう一度お試しください。",
                    korean: "사진은 이 기기에 저장되었지만 이름은 아직 변경하지 못했어요. 잠시 후 다시 시도해 주세요."
                )
                return true
            }
            errorMessage = localized(
                english: "Couldn’t update your profile right now. Check your connection and try again.",
                traditionalChinese: "目前無法更新個人資料，請檢查網路後再試一次。",
                simplifiedChinese: "目前无法更新个人资料，请检查网络后再试一次。",
                japanese: "プロフィールを更新できませんでした。通信環境を確認してもう一度お試しください。",
                korean: "프로필을 업데이트하지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요."
            )
            return false
        }
    }

    func signOut() async {
        await authService.signOut()
        resetForCurrentSession()
    }

    @discardableResult
    func switchAccount() async -> Bool {
        guard !isSwitchingAccount, !isDeletingAccount else { return false }
        isSwitchingAccount = true
        errorMessage = nil
        defer { isSwitchingAccount = false }

        let switchingOwner = currentUserIDProvider()
        let isDemo = reviewerDemoProvider()
        let previousRef: String?
        let previousConfirmedOwner = verifiedOwnerStore.confirmedOwner()
        let previousOfflineRevoked = verifiedOwnerStore.isOfflineEligibilityRevoked()

        if !isDemo {
            previousRef = try? accountReferenceStore.load()
            do {
                try accountReferenceStore.clear()
                verifiedOwnerStore.clear()
            } catch {
                errorMessage = localized(
                    english: "Couldn’t unlink this phone right now. Please try again.",
                    traditionalChinese: "目前無法解除這支手機的帳號連結，請再試一次。",
                    simplifiedChinese: "目前无法解除这部手机的账号关联，请再试一次。",
                    japanese: "この端末のアカウント連携を解除できませんでした。もう一度お試しください。",
                    korean: "지금은 이 기기의 계정 연결을 해제할 수 없습니다. 다시 시도해 주세요."
                )
                return false
            }
        } else {
            previousRef = nil
        }

        await authService.signOut()

        // If signOut aborted (e.g. SDK owner mismatch) and the same session is
        // still active, restore the cleared device binding so the accidental
        // wrong-account safety guard remains intact.
        if !isDemo, let switchingOwner, currentUserIDProvider() == switchingOwner {
            if let previousRef {
                try? accountReferenceStore.save(previousRef)
            }
            if previousOfflineRevoked {
                verifiedOwnerStore.revokeOfflineEligibility()
            } else if let previousConfirmedOwner {
                verifiedOwnerStore.saveConfirmedOwner(previousConfirmedOwner)
            }
            errorMessage = localized(
                english: "Couldn’t sign out to switch accounts. Please try again.",
                traditionalChinese: "目前無法登出以切換帳號，請再試一次。",
                simplifiedChinese: "目前无法退出登录以切换账号，请再试一次。",
                japanese: "アカウント切り替えのためのサインアウトに失敗しました。もう一度お試しください。",
                korean: "계정 전환을 위해 로그아웃할 수 없습니다. 다시 시도해 주세요."
            )
            return false
        }

        resetForCurrentSession()
        return true
    }

    func deleteAccount() async -> Bool {
        guard !isDeletingAccount, !isSwitchingAccount else { return false }
        if reviewerDemoProvider() {
            isDeletingAccount = true
            errorMessage = nil
            defer { isDeletingAccount = false }
            clearReviewerDemoData()
            if let signOutReviewerDemo {
                await signOutReviewerDemo()
            } else {
                await authService.signOut()
            }
            resetForCurrentSession()
            return true
        }
        isDeletingAccount = true
        errorMessage = nil
        var activeIntentID: UUID?
        defer {
            if let activeIntentID { Self.inFlightAccountDeletionIDs.remove(activeIntentID) }
            isDeletingAccount = false
        }
        var remoteSuccessObserved = false

        do {
            let cleanup: SaveAccountDeletionIntent
            let sessionGeneration = authService.sessionGeneration
            let currentOwner = currentUserIDProvider()
            let isRecovery: Bool
            if let pending = try saveLocalVaultService.pendingAccountDeletionIntent() {
                guard !Self.inFlightAccountDeletionIDs.contains(pending.id) else {
                    errorMessage = localized(
                        english: "Account deletion is already in progress. Please wait a moment.",
                        traditionalChinese: "正在刪除帳號中，請稍候再試。",
                        simplifiedChinese: "正在删除账号中，请稍后再试。",
                        japanese: "アカウント削除が進行中です。少しお待ちください。",
                        korean: "계정 삭제가 이미 진행 중이에요. 잠시 후 다시 시도해 주세요."
                    )
                    return false
                }
                cleanup = pending
                isRecovery = true
            } else {
                guard let deletingUserID = currentOwner else { return false }
                let queueSnapshot = try pendingPlaceImportService.ownerlessQueueSnapshotForAccountDeletion()
                let prepared = try saveLocalVaultService.prepareAccountDeletion(
                    belongingTo: deletingUserID,
                    initialOwnerlessQueueItemKeys: queueSnapshot.ownerlessItemKeys,
                    unreadableQueueFileNames: queueSnapshot.unreadableFileNames
                )
                activeIntentID = prepared.id
                Self.inFlightAccountDeletionIDs.insert(prepared.id)
                isRecovery = false
                do {
                    try await accountDeletionService.deleteAccount(
                        startedBy: deletingUserID, generation: sessionGeneration
                    )
                    remoteSuccessObserved = true
                    cleanup = try saveLocalVaultService.recordRemoteAccountDeletionSuccess(intentID: prepared.id)
                } catch {
                    // Unknown remote outcome stays on the durable intent
                    // (`.awaitingRemoteResult`). Finish the same local
                    // quarantine cleanup as recovery so neither Share
                    // queue remains consumable while A stays signed in.
                    cleanup = prepared
                }
            }
            if activeIntentID == nil {
                activeIntentID = cleanup.id
                Self.inFlightAccountDeletionIDs.insert(cleanup.id)
            }
            try await finishLocalAccountDeletion(cleanup, sessionGeneration: sessionGeneration)
            if cleanup.remoteOutcome != .succeeded {
                errorMessage = localized(
                    english: "Data on this device is cleared, but we couldn’t confirm account deletion yet. Try deleting again.",
                    traditionalChinese: "這支手機上的資料已清除，但尚未確認帳號是否完全刪除，請再試一次。",
                    simplifiedChinese: "这部手机上的数据已清除，但尚未确认账号是否完全删除，请重试。",
                    japanese: "この端末のデータは削除されましたが、アカウント削除の確認ができませんでした。もう一度お試しください。",
                    korean: "이 기기의 데이터는 삭제되었지만 계정 삭제 확인이 끝나지 않았어요. 다시 시도해 주세요."
                )
                return false
            }
            if isRecovery, let currentOwner, currentOwner != cleanup.owner {
                errorMessage = localized(
                    english: "Previous account’s local data is cleared. Tap again to delete this account.",
                    traditionalChinese: "先前帳號的本機資料已清除，請再按一次以刪除目前帳號。",
                    simplifiedChinese: "先前账号的本地数据已清除，请再点一次以删除当前账号。",
                    japanese: "以前のアカウントの端末データを削除しました。現在のアカウントを削除するにはもう一度タップしてください。",
                    korean: "이전 계정의 기기 데이터를 정리했어요. 현재 계정을 삭제하려면 다시 탭해 주세요."
                )
                return false
            }
            return true
        } catch {
            print("Account deletion failed: \(error.localizedDescription)")
            if remoteSuccessObserved {
                errorMessage = localized(
                    english: "Your account was deleted, but we couldn’t finish clearing data on this device. Please try again.",
                    traditionalChinese: "帳號已刪除，但未能完成清除這支手機上的資料，請再試一次。",
                    simplifiedChinese: "账号已删除，但未能完成清除这部手机上的数据，请重试。",
                    japanese: "アカウントは削除されましたが、端末データの削除を完了できませんでした。もう一度お試しください。",
                    korean: "계정은 삭제되었지만 이 기기의 데이터 정리를 마치지 못했어요. 다시 시도해 주세요."
                )
            } else {
                errorMessage = localized(
                    english: "Couldn’t complete account deletion right now. Please try again.",
                    traditionalChinese: "目前無法完成刪除帳號，請稍後再試一次。",
                    simplifiedChinese: "目前无法完成删除账号，请稍后再试一次。",
                    japanese: "現在アカウント削除を完了できませんでした。もう一度お試しください。",
                    korean: "지금은 계정 삭제를 완료하지 못했어요. 다시 시도해 주세요."
                )
            }
            return false
        }
    }

    private func localized(
        english: String,
        traditionalChinese: String,
        simplifiedChinese: String,
        japanese: String,
        korean: String
    ) -> String {
        AppLanguageSettings().localized(
            english: english,
            traditionalChinese: traditionalChinese,
            simplifiedChinese: simplifiedChinese,
            japanese: japanese,
            korean: korean
        )
    }

    private func finishLocalAccountDeletion(
        _ intent: SaveAccountDeletionIntent, sessionGeneration: Int
    ) async throws {
        var bindingClearError: Error?
        if intent.remoteOutcome == .succeeded {
            // Invalidate the deleted owner before any fallible vault-record
            // purge so a storage failure cannot leave A able to consume Share
            // queues. Sign out before the queue purge so admitted late writers
            // finish under the same per-file lock, then cannot recreate A.
            if !reviewerDemoProvider() {
                let activeOwner = authService.currentUserId
                if activeOwner == intent.owner,
                   currentUserIDProvider() == intent.owner,
                   authService.sessionGeneration == sessionGeneration {
                    do {
                        try accountReferenceStore.clear()
                        if verifiedOwnerStore.confirmedOwner() == intent.owner {
                            verifiedOwnerStore.clear()
                        }
                    } catch {
                        bindingClearError = error
                    }
                    await authService.signOut()
                    resetForCurrentSession()
                } else if activeOwner == nil {
                    // Recovery after Privy already reports signed out.
                    // Propagate Keychain failure so the receipt stays
                    // retryable; only a different active account keeps
                    // its binding.
                    try accountReferenceStore.clear()
                    if verifiedOwnerStore.confirmedOwner() == intent.owner {
                        verifiedOwnerStore.clear()
                    }
                }
            }
            // The owner may already be signed out or replaced by B. Only remove
            // the deleted owner's stale cache; this synchronous check never clears B.
            if authService.currentUserId != intent.owner,
               SavePlaceLimitHandoff.cachedActiveOwner() == intent.owner {
                SavePlaceLimitHandoff.syncActiveOwner(nil)
            }
        }
        // Quarantine both Share queues before the fallible vault-record purge
        // and before fallible avatar removal. Unknown remote outcomes still
        // finish this local cleanup while A stays signed in. A captured
        // Keychain clear failure must not skip this quarantine: queue
        // reads do not consult the deletion receipt.
        try pendingPlaceImportService.purgeAccountDeletionItems(
            belongingTo: intent.owner,
            initialOwnerlessItemKeys: intent.initialOwnerlessQueueItemKeys,
            unreadableFileNames: intent.unreadableQueueFileNames
        )
        try SaveInkNotebookStore.purgeAccount(intent.owner)
        try saveLocalVaultService.purgeUnboundShares(belongingTo: intent.owner)
        if intent.remoteOutcome == .succeeded {
            // SDK identity mismatch or a changed generation may make signOut
            // return without ending A's local session. Queues are already
            // quarantined; keep the durable vault scope for retry.
            guard authService.currentUserId != intent.owner else {
                throw AccountDeletionCleanupError.deletedSessionStillActive
            }
            if let bindingClearError {
                throw bindingClearError
            }
        }
        try saveLocalVaultService.purgeAccountDeletionRecords(intentID: intent.id)
        try avatarStore.remove(for: intent.owner)
        try saveLocalVaultService.completeAccountDeletionCleanup(intentID: intent.id)
    }

    private enum AccountDeletionCleanupError: LocalizedError {
        case deletedSessionStillActive

        var errorDescription: String? {
            "The deleted account’s session is still active. Retry to finish signing out and local cleanup."
        }
    }

    private func normalizedAvatarData(_ data: Data) throws -> Data {
        guard let image = UIImage(data: data) else {
            throw ProfileImageError.invalidImage
        }

        let maxDimension: CGFloat = 512
        let scale = min(maxDimension / max(image.size.width, image.size.height), 1)
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpegData = resized.jpegData(compressionQuality: 0.84) else {
            throw ProfileImageError.invalidImage
        }

        return jpegData
    }
}

/// Keeps a chosen Passport photo on this device, scoped to the authenticated
/// account. It deliberately has no URL representation to send to Supabase.
final class ProfileAvatarStore {
    static let shared = ProfileAvatarStore()

    private let fileManager: FileManager
    private let baseDirectory: URL

    init(fileManager: FileManager = .default, baseDirectory: URL? = nil) {
        self.fileManager = fileManager
        self.baseDirectory = baseDirectory ?? fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Profile/Avatars", isDirectory: true)
    }

    func load(for userID: String) -> Data? {
        try? Data(contentsOf: fileURL(for: userID))
    }

    func save(_ data: Data, for userID: String) throws {
        try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try data.write(to: fileURL(for: userID), options: .atomic)
    }

    private func passportURL(for userID: String) -> URL {
        fileURL(for: userID).deletingPathExtension().appendingPathExtension("passport")
    }

    func loadPassport(for userID: String) -> PassportDetails {
        guard let data = try? Data(contentsOf: passportURL(for: userID)),
              let details = try? JSONDecoder().decode(PassportDetails.self, from: data),
              details.birthday == details.birthday?.clamped(to: .today) else { return PassportDetails() }
        return details
    }

    func savePassport(_ details: PassportDetails, for userID: String) throws {
        var url = passportURL(for: userID)
        if details == PassportDetails() {
            if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
            return
        }
        try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(details).write(to: url, options: [.atomic, .completeFileProtection])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try url.setResourceValues(attributes)
    }

    func remove(for userID: String) throws {
        try savePassport(PassportDetails(), for: userID)
        let url = fileURL(for: userID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    /// Imports only the old app-owned avatar file into one account's local
    /// store. Arbitrary file URLs must never become Passport photos.
    func migrateLegacyAvatarIfNeeded(from avatarURLString: String?, for userID: String) throws -> Data? {
        if let existing = load(for: userID) { return existing }
        guard !fileManager.fileExists(atPath: fileURL(for: userID).path),
              let avatarURLString,
              let legacyReference = URL(string: avatarURLString),
              legacyReference.isFileURL,
              legacyReference.standardizedFileURL == legacyAvatarURL.standardizedFileURL
        else { return nil }

        let data = try Data(contentsOf: legacyAvatarURL)
        guard !data.isEmpty else { return nil }
        try save(data, for: userID)
        return data
    }

    var legacyAvatarURL: URL {
        baseDirectory
            .deletingLastPathComponent()
            .appendingPathComponent("profile-avatar.jpg")
    }

    private func fileURL(for userID: String) -> URL {
        let digest = SHA256.hash(data: Data(userID.utf8))
        let filename = digest.map { String(format: "%02x", $0) }.joined()
        return baseDirectory.appendingPathComponent("\(filename).jpg")
    }
}

private enum ProfileImageError: LocalizedError {
    case invalidImage

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "Couldn’t use that photo. Choose another image."
        }
    }
}

/// Keeps withdrawal available while the Friends sharing experience is deferred.
@MainActor
final class SharedRestaurantRatingsViewModel: ObservableObject {
    @Published private(set) var ratings: [OwnRestaurantRating] = []
    @Published private(set) var isLoading = false
    @Published private(set) var withdrawingID: UUID?
    @Published private(set) var hasError = false

    private let fetch: () async throws -> [OwnRestaurantRating]
    private let withdraw: (UUID) async throws -> Void
    private let currentSession: () -> Int?
    private let session: Int?
    private var isActive = true

    init(
        fetch: @escaping () async throws -> [OwnRestaurantRating] = {
            try await SupabaseService.shared.fetchOwnRestaurantRatings()
        },
        withdraw: @escaping (UUID) async throws -> Void = {
            try await SupabaseService.shared.withdrawRestaurantRating(placeID: $0)
        },
        currentSession: @escaping () -> Int? = {
            let auth = PrivyAuthService.shared
            return auth.isAuthenticated && !auth.isReviewerDemo ? auth.sessionGeneration : nil
        }
    ) {
        self.fetch = fetch
        self.withdraw = withdraw
        self.currentSession = currentSession
        self.session = currentSession()
    }

    private var canApply: Bool {
        isActive && session != nil && currentSession() == session && !Task.isCancelled
    }

    func load() async {
        guard canApply, !isLoading else { return }
        isLoading = true
        hasError = false
        defer { isLoading = false }
        do {
            let result = try await fetch()
            guard canApply else { invalidate(); return }
            ratings = result.filter(\.shared)
        } catch {
            guard canApply else { invalidate(); return }
            hasError = true
        }
    }

    func stopSharing(_ placeID: UUID) async {
        guard canApply, withdrawingID == nil, ratings.contains(where: { $0.place_id == placeID }) else { return }
        withdrawingID = placeID
        hasError = false
        defer { withdrawingID = nil }
        do {
            try await withdraw(placeID)
            guard canApply else { invalidate(); return }
            ratings.removeAll { $0.place_id == placeID }
        } catch {
            guard canApply else { invalidate(); return }
            hasError = true
        }
    }

    func invalidate() {
        isActive = false
        ratings = []
        hasError = false
    }
}
