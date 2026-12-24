#if SAVVY_MAIN_APP
import MapKit
import SwiftUI

@MainActor
struct LiveFriendBrowser: View {
    @ObservedObject var feed: LiveFriendMapFeed
    @ObservedObject var mapVM: MapViewModel
    let reminders: SaveNearbyWakeupManager?
    let onSelect: (LiveMapPlace) -> Void
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(title, selection: $feed.filter) {
                        Text(SharedPostFilter.all.title(language.language)).tag(LiveFriendMapFeed.Filter.all)
                        Text(SharedPostFilter.visited.title(language.language)).tag(LiveFriendMapFeed.Filter.visited)
                        Text(copy("Recommended", "推薦", "推荐", "おすすめ", "추천")).tag(LiveFriendMapFeed.Filter.recommended)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("friends.filter")
                    if !feed.authors.isEmpty || feed.authorID != nil {
                        Picker(copy("From", "來自", "来自", "共有した人", "공유한 친구"), selection: $feed.authorID) {
                            Text(copy("All friends", "所有朋友", "所有朋友", "友だち全員", "모든 친구")).tag(String?.none)
                            if let selected = feed.authorID, !feed.authors.contains(where: { $0.authorID == selected }) {
                                Text(copy("Selected friend", "已選的朋友", "已选的朋友", "選んだ友だち", "선택한 친구")).tag(Optional(selected))
                            }
                            ForEach(feed.authors, id: \.authorID) { author in
                                let name = author.localizedAuthorName(language.language)
                                Text(author.handle.map { name + ($0.hasPrefix("@") ? " " : " @") + $0 } ?? name)
                                    .tag(Optional(author.authorID))
                            }
                        }
                        .accessibilityIdentifier("friends.author")
                    }
                }
                if feed.isLoading { ProgressView() }
                else if feed.failed {
                    Button { Task { await feed.refresh() } } label: {
                        Label(copy("Can’t load places. Retry", "無法載入地點，點此重試", "无法加载地点，点此重试", "再読み込み", "다시 불러오기"), systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("friends.retry")
                } else if feed.filtered.isEmpty {
                    ContentUnavailableView {
                        Label(copy("No places yet", "還沒有地點", "还没有地点", "まだ場所がありません", "아직 장소가 없어요"), systemImage: "person.2")
                    } description: {
                        Text(feed.entries.isEmpty
                             ? copy("Follow friends to see the places they share. To share yours, open a saved place and tap Saved.",
                                    "追蹤朋友就能看到他們分享的地點。想分享自己的地點，打開地點後點「已收藏」。",
                                    "关注朋友即可看到他们分享的地点。要分享自己的地点，打开地点后点「已收藏」。",
                                    "友だちをフォローして共有された場所を表示。自分の場所は「保存済み」から共有できます。",
                                    "친구를 팔로우하면 공유한 장소가 보여요. 내 장소는 ‘저장됨’에서 공유할 수 있어요.")
                             : copy("Try a different friend or filter.", "換個朋友或篩選條件試試。", "换个朋友或筛选条件试试。", "友だちか条件を変えてください。", "다른 친구나 필터를 선택해 보세요."))
                    }
                } else {
                    ForEach(feed.venues, id: \.first?.id) { group in
                        if let first = group.first {
                            Button { onSelect(first.pin) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(first.pin.place.name).font(.headline)
                                    Text(group.map { $0.statusTitle(language.language) }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(EditsPalette.muted)
                                    if let writer = group.first(where: { $0.caption?.isEmpty == false }), let caption = writer.caption {
                                        let byline = group.count > 1 ? writer.localizedAuthorName(language.language) + " · " : ""
                                        Text(byline + caption).font(.body).lineLimit(2)
                                    }
                                }.padding(.vertical, 3)
                            }
                            .accessibilityIdentifier("friends.venue." + first.id.uuidString)
                        }
                    }
                }
            }
            .refreshable { await feed.refresh() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        LiveFriendConnections(mapVM: mapVM, feed: feed, reminders: reminders)
                    } label: { Image(systemName: "person.badge.plus") }
                    .accessibilityLabel(copy("Manage following", "管理追蹤", "管理关注", "フォローを管理", "팔로우 관리"))
                    .accessibilityIdentifier("friends.following")
                }
                if let reminders {
                    ToolbarItem(placement: .topBarLeading) {
                        LiveFriendReminderLink(manager: reminders, owner: feed.owner)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Map", "看地圖", "看地图", "地図", "지도")) { dismiss() }
                        .accessibilityIdentifier("friends.showMap")
                }
            }
        }.tint(EditsPalette.ink)
    }

    private var title: String { LiveExploreSourceFilter.friends.title(language: language.language) }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

@MainActor
private struct LiveFriendConnections: View {
    @ObservedObject var mapVM: MapViewModel
    let feed: LiveFriendMapFeed
    let reminders: SaveNearbyWakeupManager?
    @Environment(\.appLanguageSettings) private var language
    @State private var invite = ""
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                TextField(copy("Invite link or code", "邀請連結或邀請碼", "邀请链接或邀请码", "招待リンクまたはコード", "초대 링크 또는 코드"), text: $invite)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(copy("Follow", "追蹤", "关注", "フォローする", "팔로우")) {
                    update(nil)
                }.disabled(SaveReferralLink.target(from: invite)?.isValid != true)
                if failed || mapVM.followedFriendsLoadFailed {
                    Text(copy("Couldn’t update. Check the invite and try again.", "無法更新，請檢查邀請後重試。", "无法更新，请检查邀请后重试。", "招待を確認して再試行してください。", "초대를 확인한 후 다시 시도해 주세요."))
                }
            }
            Section(copy("Following", "追蹤中", "正在关注", "フォロー中", "팔로잉")) {
                if busy || mapVM.isLoadingFollowedFriends { ProgressView() }
                ForEach(mapVM.followedFriends) { friend in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(friend.displayName)
                            if let handle = friend.handleLabel { Text(handle).font(.caption).foregroundStyle(EditsPalette.muted) }
                        }
                        Spacer()
                        Button(role: .destructive) { update(friend) } label: {
                            Text(copy("Unfollow", "取消追蹤", "取消关注", "フォロー解除", "팔로우 취소"))
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if mapVM.hasMoreFollowedFriends {
                    Button(copy("More", "更多", "更多", "もっと見る", "더 보기")) {
                        Task { await mapVM.loadMoreFollowedFriends() }
                    }
                }
            }
        }
        .disabled(busy)
        .task { if feed.available { await mapVM.refreshFollowedFriends(query: "", force: true) } }
    }

    private func update(_ friend: SaveFollowedFriend?) {
        guard feed.available, !busy else { return }
        busy = true
        failed = false
        Task {
            defer { busy = false }
            guard feed.available else { return }
            do {
                try await feed.updateFollowing(reminders: reminders) {
                    if let friend { try await mapVM.unfollowFriend(friend) }
                    else { try await mapVM.followReferral(invite); invite = "" }
                }
            } catch { failed = true }
        }
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

@MainActor
struct LiveFriendVenueSheet: View {
    @ObservedObject var feed: LiveFriendMapFeed
    let pinID: String
    let alreadySaved: (LiveMapPlace) -> Bool
    let isSaving: Bool
    let saveError: String?
    let onSave: (LiveMapPlace) -> Void
    let onDirections: (LiveMapPlace) -> Void
    var showMap = false
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let group = feed.venues.first(where: { $0.contains { $0.pin.id == pinID } }),
                       let pin = group.first(where: { $0.pin.id == pinID })?.pin {
                        let saved = alreadySaved(pin)
                        if showMap {
                            Map(initialPosition: .region(MKCoordinateRegion(center: pin.coordinate,
                                span: .init(latitudeDelta: 0.006, longitudeDelta: 0.006)))) {
                                Marker(pin.place.name, coordinate: pin.coordinate)
                            }
                            .frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                        Text(pin.place.name).font(.title2.bold())
                        Text(pin.place.address).foregroundStyle(EditsPalette.muted)
                        ForEach(group) { friend in
                            VStack(alignment: .leading, spacing: 6) {
                                Label(friend.statusTitle(language.language), systemImage: friend.isRecommended ? "hand.thumbsup.fill" : "person.fill")
                                    .font(.headline)
                                if let caption = friend.caption, !caption.isEmpty { Text(caption) }
                            }.accessibilityIdentifier("friends.post." + friend.id.uuidString)
                        }
                        HStack {
                            Button { onDirections(pin) } label: {
                                Label(copy("Directions", "導航", "导航", "経路", "길찾기"), systemImage: "arrow.triangle.turn.up.right.diamond")
                            }.buttonStyle(.borderedProminent)
                            Button { onSave(pin) } label: {
                                Label(saved ? LiveExploreSourceFilter.saved.title(language: language.language)
                                      : copy("Save", "收藏", "收藏", "保存", "저장"), systemImage: saved ? "bookmark.fill" : "bookmark")
                            }
                            .buttonStyle(.bordered).disabled(isSaving || saved)
                            .accessibilityIdentifier("friends.place.save")
                        }
                        .controlSize(.large).buttonBorderShape(.capsule)
                        if let saveError { Text(saveError).foregroundStyle(Color.saveError) }
                    } else if feed.isLoading { ProgressView() }
                    else {
                        Text(copy("This share is unavailable.", "目前無法查看這則分享。", "目前无法查看这条分享。", "この共有は表示できません。", "이 공유를 볼 수 없어요."))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .navigationTitle(LiveExploreSourceFilter.friends.title(language: language.language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(copy("Done", "完成", "完成", "完了", "완료")) { dismiss() }
                    .accessibilityIdentifier("friends.detail.close")
            }
        }
        .tint(EditsPalette.ink)
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}
#endif
