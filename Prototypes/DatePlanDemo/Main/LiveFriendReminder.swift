#if SAVVY_MAIN_APP
import SwiftUI
import CoreLocation

@MainActor
struct LiveFriendReminderLink: View {
    @ObservedObject var manager: SaveNearbyWakeupManager
    let owner: String
    @Environment(\.appLanguageSettings) private var language
    var body: some View {
        let copy = language.localized
        let title = copy("Nearby reminders", "附近提醒", "附近提醒", "周辺の通知", "주변 알림")
        let enabled = manager.friendRemindersEnabled(for: owner)
        NavigationLink {
            LiveFriendReminderSettings(manager: manager, owner: owner)
        } label: { Image(systemName: enabled ? "bell.fill" : "bell") }
        .accessibilityLabel(title)
        .accessibilityValue(enabled ? copy("On", "已開啟", "已开启", "オン", "켜짐") : copy("Off", "已關閉", "已关闭", "オフ", "꺼짐"))
        .accessibilityIdentifier("friends.reminders.open")
    }
}

@MainActor
struct LiveFriendReminderSettings: View {
    @ObservedObject var manager: SaveNearbyWakeupManager
    let owner: String
    @Environment(\.appLanguageSettings) private var language
    @State private var requesting = false

    var body: some View {
        Form { settings }
            .navigationTitle(copy("Nearby reminders", "附近提醒", "附近提醒", "周辺の通知", "주변 알림"))
    }

    private var settings: some View {
        Section {
            Toggle(isOn: Binding(get: { manager.friendRemindersEnabled(for: owner) }, set: { newValue in
                requesting = true
                Task {
                    defer { requesting = false }
                    await manager.setFriendReminders(newValue, owner: owner)
                }
            })) {
                Label(copy("Remind me nearby", "路過時提醒我", "路过时提醒我", "近くで通知する", "근처에서 알림 받기"), systemImage: "bell")
            }
            .disabled(requesting)
            .accessibilityIdentifier("friends.reminders")
            if manager.needsFriendPermissions(for: owner), let url = URL(string: UIApplication.openSettingsURLString) {
                Link(SaveNearbyWakeupCopy.openSettingsLabel(language: language.language), destination: url)
            } else if manager.friendRefreshFailed {
                Button(copy("Can’t check places. Retry", "無法確認地點，點此重試", "无法确认地点，点此重试", "再読み込み", "다시 불러오기")) {
                    Task { await manager.refreshFriendReminders() }
                }
            }
        } footer: {
            let radius = Int(manager.fenceRadiusMeters)
            Text(copy("All friends’ recommendations within about \(radius) m. Requires notifications and Always location access. Your phone checks proximity and confirms sharing online.",
                      "適用於所有朋友推薦的地點，範圍約 \(radius) 公尺。需開啟通知並「永遠」允許定位。手機在本機比對距離，連線確認地點仍在分享中。",
                      "适用于所有朋友推荐的地点，范围约 \(radius) 米。需开启通知并「始终」允许定位。手机在本机比对距离，联网确认分享状态。",
                      "すべての友だちのおすすめが約 \(radius) m 以内にあるときに通知。通知と位置情報の「常に」が必要です。距離は端末で、共有状態はオンラインで確認します。",
                      "모든 친구의 추천 장소 약 \(radius)m 이내에서 알려드려요. 알림과 위치 접근 ‘항상 허용’이 필요해요. 거리는 기기에서, 공유 여부는 온라인으로 확인해요."))
        }
        .task { await manager.refreshNotificationAuthorizationStatus() }
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

/// Read an alert in its own sheet. Keep the current shared list, trip and
/// Friends filters intact and re-check the live audience before showing a name.
@MainActor
struct LiveFriendReminderHost: View {
    @ObservedObject var manager: SaveNearbyWakeupManager
    let owner: String
    let feed: LiveFriendMapFeed
    let ready: Bool
    let alreadySaved: (LiveMapPlace) -> Bool
    let saving: Bool
    let error: String?
    let save: (LiveMapPlace, LiveFriendMapFeed) -> Void
    let directions: (LiveMapPlace) -> Void
    @Binding var presented: Bool
    @Environment(\.scenePhase) private var phase
    @State private var token: UUID?
    @State private var reader: LiveFriendMapFeed?
    @State private var pinID = ""

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: phase) {
                if phase == .active && feed.available { await manager.refreshFriendReminders() }
            }
            .task(id: ready && phase == .active ? manager.pendingFriendToken : nil) {
                guard ready, phase == .active, feed.available, !presented,
                      let next = manager.consumeFriendReminder(owner: owner) else { return }
                token = next
                reader = feed.reminderReader()
                presented = true
            }
            .sheet(isPresented: $presented, onDismiss: { reader?.clear(); reader = nil; pinID = ""; token = nil }) {
                if let reader, let token {
                    LiveFriendVenueSheet(feed: reader, pinID: pinID, alreadySaved: alreadySaved, isSaving: saving,
                                         saveError: error, onSave: { save($0, reader) }, onDirections: directions, showMap: true)
                        .task(id: phase) {
                            pinID = ""
                            guard phase == .active, manager.friendRemindersEnabled(for: owner) else { reader.clear(); return }
                            await reader.refresh()
                            guard !Task.isCancelled, manager.friendRemindersEnabled(for: owner) else { reader.clear(); return }
                            pinID = reader.matchingReminder(token)?.id ?? ""
                        }
                        .presentationDetents([.large])
                }
            }
    }
}
#endif
