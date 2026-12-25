#if SAVVY_MAIN_APP
import MapKit
import SwiftUI

enum LiveFriendSheet: String, Identifiable {
    case list, connections, reminders
    var id: String { rawValue }
}

enum LiveFriendPanel: Equatable {
    case filters
    case place(String)
    var pinID: String? {
        if case .place(let id) = self { return id }
        return nil
    }
}

@MainActor
private struct LiveFriendFilters: View {
    @ObservedObject var feed: LiveFriendMapFeed
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        let copy = language.localized
        Picker(LiveExploreSourceFilter.friends.title(language: language.language), selection: $feed.filter) {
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
}

/// Floats above the same dock as the saved-place picker. The map stays interactive.
@MainActor
struct LiveFriendMapCard: View {
    let panel: LiveFriendPanel
    @ObservedObject var feed: LiveFriendMapFeed
    let reminders: SaveNearbyWakeupManager?
    let alreadySaved: (LiveMapPlace) -> Bool
    let isSaving: Bool
    let saveError: String?
    let open: (LiveFriendSheet) -> Void
    let close: () -> Void
    let onSave: (LiveMapPlace) -> Void
    let onDirections: (LiveMapPlace) -> Void
    @Environment(\.appLanguageSettings) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EditsPalette.canvas.opacity(0.98), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.map.card")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .place(let id) = panel {
                let posts = feed.cardPosts(for: id)
                if let lead = posts.first {
                    venue(lead, posts: posts)
                } else {
                    HStack {
                        if feed.isLoading { ProgressView() }
                        else if feed.failed { retry }
                        else { Text(copy("Share unavailable", "目前無法查看這則分享", "目前无法查看这条分享", "共有は利用できません", "공유를 볼 수 없어요")) }
                        Spacer()
                        closeButton
                    }
                }
            } else {
                filters
            }
        }
        .foregroundStyle(EditsPalette.ink)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.caption.bold())
                .frame(width: 30, height: 30).background(EditsPalette.card, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Close", "關閉", "关闭", "閉じる", "닫기"))
        .accessibilityIdentifier(panel == .filters ? "friends.filters.close" : "friends.detail.close")
    }

    private var retry: some View {
        Button { Task { await feed.refresh() } } label: {
            Label(copy("Retry", "重試", "重试", "再試行", "다시 시도"), systemImage: "arrow.clockwise").frame(minHeight: 44)
        }
    }

    @ViewBuilder private var filters: some View {
        HStack {
            Toggle(isOn: Binding(get: { feed.overlayEnabled }, set: { feed.setOverlayEnabled($0) })) {
                Text(copy("Show friends’ places", "顯示朋友分享", "显示朋友分享", "友だちのスポットを表示", "친구의 장소 표시"))
                    .font(.headline)
            }
            .accessibilityIdentifier("friends.overlay")
            closeButton
        }
        if feed.overlayEnabled {
            if feed.isLoading { ProgressView() }
            else if feed.failed { retry }
            else {
                LiveFriendFilters(feed: feed).pickerStyle(.menu)
                if feed.filtered.isEmpty {
                    Text(feed.entries.isEmpty
                         ? copy("Follow friends to see shared places.", "追蹤朋友，看看他們分享的地點。", "关注朋友，看看他们分享的地点。", "友だちをフォローしてみましょう。", "친구를 팔로우해 보세요.")
                         : copy("Try a different filter.", "沒有符合的分享，試試其他條件。", "没有符合的分享，试试其他条件。", "条件を変更してみてください。", "다른 필터를 사용해 보세요."))
                        .font(.subheadline).foregroundStyle(EditsPalette.muted)
                }
            }
        }
        Divider()
        HStack(spacing: 12) {
            Button { open(.connections) } label: {
                Label(copy("Following", "管理追蹤", "管理关注", "フォロー中", "팔로잉"), systemImage: "person.badge.plus")
                    .frame(minHeight: 44)
            }.accessibilityIdentifier("friends.manage")
            Spacer()
            if feed.overlayEnabled {
                Button { open(.list) } label: {
                    Label(copy("List", "看清單", "看清单", "リスト", "목록"), systemImage: "list.bullet")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("friends.list")
            }
            if reminders != nil {
                Button { open(.reminders) } label: { Image(systemName: "bell").frame(width: 44, height: 44) }
                    .accessibilityLabel(copy("Nearby reminders", "路過提醒", "路过提醒", "周辺の通知", "주변 알림"))
                    .accessibilityIdentifier("friends.reminders.open")
            }
        }.font(.subheadline.weight(.medium))
    }

    @ViewBuilder private func venue(_ lead: LiveFriendMapPlace, posts: [LiveFriendMapPlace]) -> some View {
        let pin = lead.pin
        HStack(spacing: 12) {
            Group {
                if LiveBusinessPhotoSource.resolve(pin.place).hasPhoto {
                    LiveBusinessPhoto(place: pin.place)
                } else {
                    Image(systemName: pin.place.category.iconName).font(.title2).foregroundStyle(EditsPalette.canvas)
                }
            }
            .frame(width: 52, height: 52).background(EditsPalette.ink)
            .clipShape(RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: pin.place.name).font(.title3.bold())
                Text(verbatim: pin.place.address).font(.footnote).foregroundStyle(EditsPalette.muted)
            }
            Spacer(minLength: 0)
            closeButton
        }
        ForEach(expanded ? posts : [lead]) { post in
            HStack {
                Text(String(post.localizedAuthorName(language.language).prefix(1)))
                    .font(.caption.bold()).frame(width: 28, height: 28)
                    .background(EditsPalette.card, in: Circle()).accessibilityHidden(true)
                Text(verbatim: expanded ? post.statusTitle(language.language) : post.mapByline(language.language, visits: feed.filter == .visited))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if post.id == lead.id, posts.count > 1 {
                    let count = posts.count - 1
                    Button { expanded.toggle() } label: {
                        HStack(spacing: 4) {
                            Text(expanded ? copy("Less", "收起", "收起", "閉じる", "접기")
                                 : copy("+\(count) more", "另 \(count) 則分享", "另 \(count) 条分享", "ほか\(count)件", "외 \(count)개"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                    }.accessibilityIdentifier("friends.more")
                }
            }
            if let caption = post.caption, !caption.isEmpty { Text(verbatim: caption).font(.body) }
        }
        if lead.isRecommended, let reminders {
            Divider()
            LiveFriendReminderRow(manager: reminders, owner: feed.owner) { open(.reminders) }
        }
        if let saveError { Text(saveError).foregroundStyle(Color.saveError) }
        let saved = alreadySaved(pin)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button { onDirections(pin) } label: {
                Label(copy("Directions", "導航", "导航", "経路", "길찾기"), systemImage: "arrow.triangle.turn.up.right.diamond")
                    .foregroundStyle(EditsPalette.canvas).frame(maxWidth: .infinity, minHeight: 46)
                    .background(EditsPalette.ink, in: Capsule())
            }.accessibilityIdentifier("friends.place.directions")
            Button { onSave(pin) } label: {
                Label(saved ? copy("View saved", "查看收藏", "查看收藏", "保存先を見る", "저장한 장소 보기")
                      : copy("Save", "收藏", "收藏", "保存", "저장"), systemImage: saved ? "bookmark.fill" : "bookmark")
                    .frame(maxWidth: .infinity, minHeight: 46).background(EditsPalette.card, in: Capsule())
            }.disabled(isSaving).accessibilityIdentifier("friends.place.save")
        }.font(.subheadline.bold())
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

@MainActor
private struct LiveFriendReminderRow: View {
    @ObservedObject var manager: SaveNearbyWakeupManager
    let owner: String
    let open: () -> Void
    @Environment(\.appLanguageSettings) private var language
    var body: some View {
        let enabled = manager.friendRemindersEnabled(for: owner)
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: enabled ? "bell.fill" : "bell")
                Text(language.localized(english: "Nearby reminders", traditionalChinese: "路過提醒", simplifiedChinese: "路过提醒", japanese: "周辺の通知", korean: "주변 알림"))
                Spacer()
                Text(language.localized(english: "All friends’ picks", traditionalChinese: "所有朋友推薦", simplifiedChinese: "所有朋友推荐", japanese: "全員のおすすめ", korean: "모든 친구의 추천"))
                Text(enabled ? language.localized(english: "On", traditionalChinese: "開啟", simplifiedChinese: "开启", japanese: "オン", korean: "켜짐")
                    : language.localized(english: "Off", traditionalChinese: "關閉", simplifiedChinese: "关闭", japanese: "オフ", korean: "꺼짐"))
                Image(systemName: "chevron.right")
            }.font(.footnote).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("friends.reminders.open")
    }
}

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
                    LiveFriendFilters(feed: feed)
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

/// Compact inline card shown directly on the Map tab when the user selects the Friends
/// quick-scope pill before following any friends yet. Offers 1-tap Add Friend / Paste Invite Code
/// and Share My Invite Link.
@MainActor
struct LiveFriendEmptyMapCard: View {
    let referralURL: URL?
    let onAddFriend: () -> Void
    let onDismiss: () -> Void

    @Environment(\.appLanguageSettings) private var language

    private var shareItem: String {
        if let referralURL {
            return copy(
                "Join me on Savvy so we can share our favorite places on the map: \(referralURL.absoluteString)",
                "來 Savvy 追蹤我，一起在地圖上看彼此的口袋名單：\(referralURL.absoluteString)",
                "来 Savvy 关注我，一起在地图上看彼此的宝藏名单：\(referralURL.absoluteString)",
                "Savvy でお気に入りの場所を地図で共有しよう：\(referralURL.absoluteString)",
                "Savvy에서 나를 팔로우하고 서로의 맛집 지도를 공유해요: \(referralURL.absoluteString)"
            )
        }
        return copy(
            "Join me on Savvy to share our favorite places on the map: https://savvy.jeezlabs.io",
            "來 Savvy 一起在地圖上分享彼此的口袋名單：https://savvy.jeezlabs.io",
            "来 Savvy 一起在地图上分享彼此的宝藏名单：https://savvy.jeezlabs.io",
            "Savvy でお気に入りの場所を地図で共有しよう：https://savvy.jeezlabs.io",
            "Savvy에서 서로의 맛집 지도를 공유해요: https://savvy.jeezlabs.io"
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.75), in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(copy("No friends on your map yet", "地圖上還沒有朋友分享", "地图上还没有朋友分享", "まだ友だちのスポットがありません", "지도에 아직 친구 장소가 없어요"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy("Follow friends or send your invite link to see their saved spots here.", "加上朋友或分享你的邀請連結，就能直接在地圖上看到他們的口袋名單。", "加上朋友或分享你的邀请链接，就能直接在地图上看到他们的宝藏名单。", "友だちをフォローするか招待リンクを送ると、ここにスポットが表示されます。", "친구를 추가하거나 초대 링크를 보내면 친구의 저장 장소를 지도에서 볼 수 있어요."))
                        .font(.caption)
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    SaveHaptics.tap()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.72), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy("Close", "關閉", "关闭", "閉じる", "닫기"))
                .accessibilityIdentifier("friends.map.empty.close")
            }

            HStack(spacing: 8) {
                Button {
                    SaveHaptics.tap()
                    onAddFriend()
                } label: {
                    Label(
                        copy("Add friend / code", "加朋友 / 貼邀請碼", "加朋友 / 贴邀请码", "友だち追加 / コード", "친구 추가 / 초대 코드"),
                        systemImage: "person.badge.plus"
                    )
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("friends.map.empty.add")

                ShareLink(
                    item: shareItem,
                    subject: Text(copy("Join me on Savvy", "邀請你加入 Savvy", "邀请你加入 Savvy", "Savvy への招待", "Savvy 초대"))
                ) {
                    Label(
                        copy("Share invite link", "分享我的邀請連結", "分享我的邀请链接", "招待リンクを共有", "내 초대 링크 공유"),
                        systemImage: "square.and.arrow.up"
                    )
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white.opacity(0.78), in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("friends.map.empty.share")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(MoseyLiquidGlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.map.emptyCard")
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

@MainActor
struct LiveFriendConnections: View {
    @ObservedObject var mapVM: MapViewModel
    let feed: LiveFriendMapFeed
    let reminders: SaveNearbyWakeupManager?
    @Environment(\.appLanguageSettings) private var language
    @State private var invite = ""
    @State private var busy = false
    @State private var failed = false
    @State private var myReferralURL: URL?

    private var inviteShareText: String {
        if let myReferralURL {
            return copy(
                "Join me on Savvy so we can share our favorite places on the map: \(myReferralURL.absoluteString)",
                "來 Savvy 追蹤我，一起在地圖上看彼此的口袋名單：\(myReferralURL.absoluteString)",
                "来 Savvy 关注我，一起在地图上看彼此的宝藏名单：\(myReferralURL.absoluteString)",
                "Savvy でお気に入りの場所を地図で共有しよう：\(myReferralURL.absoluteString)",
                "Savvy에서 나를 팔로우하고 서로의 맛집 지도를 공유해요: \(myReferralURL.absoluteString)"
            )
        }
        return copy(
            "Join me on Savvy to share our favorite places on the map: https://savvy.jeezlabs.io",
            "來 Savvy 一起在地圖上分享彼此的口袋名單：https://savvy.jeezlabs.io",
            "来 Savvy 一起在地图上分享彼此的宝藏名单：https://savvy.jeezlabs.io",
            "Savvy でお気に入りの場所を地図で共有しよう：https://savvy.jeezlabs.io",
            "Savvy에서 서로의 맛집 지도를 공유해요: https://savvy.jeezlabs.io"
        )
    }

    var body: some View {
        Form {
            Section(copy("Share your map", "分享我的邀請連結", "分享我的邀请链接", "招待リンクを共有", "내 초대 링크 공유")) {
                ShareLink(
                    item: inviteShareText,
                    subject: Text(copy("Join me on Savvy", "邀請你加入 Savvy", "邀请你加入 Savvy", "Savvy への招待", "Savvy 초대"))
                ) {
                    Label(
                        copy("Share my invite link", "分享我的邀請連結", "分享我的邀请链接", "自分の招待リンクを共有", "내 초대 링크 공유"),
                        systemImage: "square.and.arrow.up"
                    )
                }
                .accessibilityIdentifier("friends.connections.shareInvite")
            }
            Section(copy("Add a friend", "加朋友 / 貼邀請碼", "加朋友 / 贴邀请码", "友だちを追加", "친구 추가")) {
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
        .navigationTitle(copy("Friends & Following", "朋友與追蹤", "朋友与关注", "友だちとフォロー", "친구 및 팔로우"))
        .disabled(busy)
        .task {
            if myReferralURL == nil {
                myReferralURL = await mapVM.myReferralURL()
            }
            if feed.available { await mapVM.refreshFollowedFriends(query: "", force: true) }
        }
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

// MARK: - Independent Friends Tab (Snapchat-Style Stories Strip + Editorial Feed + Local Buzz)

enum LiveFriendsTabFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
    case recommended
    case visited
    case localBuzz

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .recommended:
            return language.localized(
                english: "Recommended",
                traditionalChinese: "推薦",
                simplifiedChinese: "推荐",
                japanese: "おすすめ",
                korean: "추천"
            )
        case .visited:
            return language.localized(
                english: "Visited",
                traditionalChinese: "去過",
                simplifiedChinese: "去过",
                japanese: "訪問済み",
                korean: "다녀온 곳"
            )
        case .localBuzz:
            return language.localized(
                english: "Local Buzz",
                traditionalChinese: "在地熱議",
                simplifiedChinese: "本地热议",
                japanese: "話題",
                korean: "현지 인기"
            )
        }
    }
}

struct LiveFriendsAvatarTile: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let handle: String?
    let avatarURL: URL?
    let postCount: Int
}

enum LiveFriendsTabLogic {
    static func safeAvatarURL(_ raw: String?) -> URL? {
        guard let raw,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return nil
        }
        return url
    }

    @MainActor
    static func mergeAvatarTiles(
        followed: [SaveFollowedFriend],
        entries: [LiveFriendMapPlace],
        language: AppLanguage
    ) -> [LiveFriendsAvatarTile] {
        var countsByAuthor: [String: Int] = [:]
        var entryByAuthor: [String: LiveFriendMapPlace] = [:]
        for entry in entries {
            countsByAuthor[entry.authorID, default: 0] += 1
            if entryByAuthor[entry.authorID] == nil {
                entryByAuthor[entry.authorID] = entry
            }
        }

        var tiles: [LiveFriendsAvatarTile] = []
        var seen = Set<String>()

        for friend in followed {
            let candidates = [friend.id, friend.profileId].compactMap { $0 }.filter { !$0.isEmpty }
            let matchedAuthorID = candidates.first(where: { countsByAuthor[$0] != nil }) ?? friend.id
            guard !matchedAuthorID.isEmpty, seen.insert(matchedAuthorID).inserted else { continue }
            if let profileID = friend.profileId, !profileID.isEmpty {
                seen.insert(profileID)
            }
            seen.insert(friend.id)
            let trimmedName = friend.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = trimmedName.isEmpty
                ? (entryByAuthor[matchedAuthorID]?.localizedAuthorName(language) ?? language.localized(
                    english: "Friend", traditionalChinese: "朋友", simplifiedChinese: "朋友", japanese: "友だち", korean: "친구"
                ))
                : trimmedName
            let resolvedAvatar = safeAvatarURL(friend.avatarUrl) ?? entryByAuthor[matchedAuthorID]?.avatarURL
            tiles.append(LiveFriendsAvatarTile(
                id: matchedAuthorID,
                displayName: resolvedName,
                handle: friend.handleLabel,
                avatarURL: resolvedAvatar,
                postCount: countsByAuthor[matchedAuthorID] ?? 0
            ))
        }

        for entry in entries {
            guard seen.insert(entry.authorID).inserted else { continue }
            tiles.append(LiveFriendsAvatarTile(
                id: entry.authorID,
                displayName: entry.localizedAuthorName(language),
                handle: entry.handle,
                avatarURL: entry.avatarURL,
                postCount: countsByAuthor[entry.authorID] ?? 1
            ))
        }

        return tiles
    }

    @MainActor
    static func filteredPosts(
        entries: [LiveFriendMapPlace],
        filter: LiveFriendsTabFilter,
        selectedAuthorID: String?
    ) -> [LiveFriendMapPlace] {
        switch filter {
        case .localBuzz:
            return []
        case .recommended:
            return entries.filter { entry in
                entry.isRecommended && (selectedAuthorID == nil || entry.authorID == selectedAuthorID)
            }
        case .visited:
            return entries.filter { entry in
                entry.hasVisited && (selectedAuthorID == nil || entry.authorID == selectedAuthorID)
            }
        }
    }

    /// Clears a previously selected friend filter if that author is no longer present (e.g. after unfollowing).
    /// When `isLoading == true`, preserves the current selection until loading settles so transient
    /// empty-feed snapshots never drop a valid selection; callers MUST re-run reconciliation when `isLoading` finishes.
    static func reconcileSelectedAuthor(
        _ selectedAuthorID: String?,
        availableIDs: [String],
        isLoading: Bool = false
    ) -> String? {
        guard let selectedAuthorID else { return nil }
        if isLoading { return selectedAuthorID }
        return availableIDs.contains(selectedAuthorID) ? selectedAuthorID : nil
    }

    static func inviteShareMessage(referralURL: URL?, language: AppLanguage) -> String {
        if let referralURL {
            return language.localized(
                english: "Join me on Savvy so we can share our favorite places on the map: \(referralURL.absoluteString)",
                traditionalChinese: "來 Savvy 追蹤我，一起在地圖上看彼此的口袋名單：\(referralURL.absoluteString)",
                simplifiedChinese: "来 Savvy 关注我，一起在地图上看彼此的宝藏名单：\(referralURL.absoluteString)",
                japanese: "Savvy でお気に入りの場所を地図で共有しよう：\(referralURL.absoluteString)",
                korean: "Savvy에서 나를 팔로우하고 서로의 맛집 지도를 공유해요: \(referralURL.absoluteString)"
            )
        }
        return language.localized(
            english: "Join me on Savvy to share our favorite places on the map: https://savvy.jeezlabs.io",
            traditionalChinese: "來 Savvy 一起在地圖上分享彼此的口袋名單：https://savvy.jeezlabs.io",
            simplifiedChinese: "来 Savvy 一起在地图上分享彼此的宝藏名单：https://savvy.jeezlabs.io",
            japanese: "Savvy でお気に入りの場所を地図で共有しよう：https://savvy.jeezlabs.io",
            korean: "Savvy에서 서로의 맛집 지도를 공유해요: https://savvy.jeezlabs.io"
        )
    }
}

@MainActor
struct LiveFriendsTabView: View {
    static let topScrollPadding: CGFloat = 14
    static let bottomScrollPadding: CGFloat = 120

    @ObservedObject var feed: LiveFriendMapFeed
    @ObservedObject var mapVM: MapViewModel
    @Binding var filter: LiveFriendsTabFilter
    @Binding var selectedAuthorID: String?
    let trendingSpotlights: [LiveMapTrendingSpotlight]
    let reminders: SaveNearbyWakeupManager?
    let referralURL: URL?
    let alreadySaved: (LiveMapPlace) -> Bool
    let savingPinID: String?
    let saveError: String?
    let onOpenConnections: () -> Void
    let onOpenReminders: () -> Void
    let onSavePost: (LiveFriendMapPlace) -> Void
    let onViewPostOnMap: (LiveFriendMapPlace) -> Void
    let onSaveSpotlight: (LiveMapTrendingSpotlight) -> Void
    let onViewSpotlightOnMap: (LiveMapTrendingSpotlight) -> Void
    let onExploreMap: () -> Void
    let onRefresh: () async -> Void

    @Environment(\.appLanguageSettings) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var filterPillNS

    private var avatarTiles: [LiveFriendsAvatarTile] {
        LiveFriendsTabLogic.mergeAvatarTiles(
            followed: mapVM.followedFriends,
            entries: feed.entries,
            language: language.language
        )
    }

    private var filteredPosts: [LiveFriendMapPlace] {
        LiveFriendsTabLogic.filteredPosts(
            entries: feed.entries,
            filter: filter,
            selectedAuthorID: selectedAuthorID
        )
    }

    private var inviteShareItem: String {
        LiveFriendsTabLogic.inviteShareMessage(referralURL: referralURL, language: language.language)
    }

    private var springAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : SavvyMoseyHomeView.liquidGlassSpring
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                avatarStrip
                filterAndReminderBar

                if let saveError, !saveError.isEmpty {
                    Text(saveError)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.saveError)
                        .padding(.horizontal, 16)
                }

                feedContent
                    .padding(.horizontal, 16)
            }
            .padding(.top, Self.topScrollPadding)
            .padding(.bottom, Self.bottomScrollPadding)
        }
        .onChange(of: avatarTiles.map(\.id)) { _, availableIDs in
            reconcileSelectedAuthorFilter(availableIDs: availableIDs)
        }
        .onChange(of: feed.isLoading) { _, isLoading in
            guard !isLoading else { return }
            reconcileSelectedAuthorFilter(availableIDs: avatarTiles.map(\.id))
        }
        .refreshable {
            await onRefresh()
        }
        .background(EditsPalette.canvas.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.tab.root")
    }

    private func reconcileSelectedAuthorFilter(availableIDs: [String]) {
        let reconciled = LiveFriendsTabLogic.reconcileSelectedAuthor(
            selectedAuthorID,
            availableIDs: availableIDs,
            isLoading: feed.isLoading
        )
        if reconciled != selectedAuthorID {
            withAnimation(springAnimation) {
                selectedAuthorID = reconciled
            }
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(copy("Friends", "朋友", "朋友", "友だち", "친구"))
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(EditsPalette.ink)
                    .lineLimit(1)
                    .accessibilityIdentifier("live.friends.headerTitle")

                Text(avatarTiles.isEmpty
                     ? copy("Share favorite spots with close friends", "和好友一起逛彼此的口袋名單", "和好友一起逛彼此的宝藏名单", "友だちとお気に入りの場所を共有", "친구들과 서로의 맛집 지도를 공유해요")
                     : copy("\(avatarTiles.count) following", "追蹤 \(avatarTiles.count) 位朋友", "关注 \(avatarTiles.count) 位朋友", "\(avatarTiles.count)人をフォロー中", "친구 \(avatarTiles.count)명 팔로잉"))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(EditsPalette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)

            if let reminders {
                LiveFriendsInlineReminderChip(
                    manager: reminders,
                    owner: feed.owner,
                    onTap: onOpenReminders
                )
            }
        }
        .padding(.horizontal, 16)
    }

    private var avatarStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                // 1. Always-first "+ 加朋友" button
                Button {
                    SaveHaptics.tap()
                    onOpenConnections()
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(EditsPalette.ink)
                                .frame(width: 54, height: 54)
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                        Text(copy("Add Friend", "加朋友", "加朋友", "追加", "친구 추가"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EditsPalette.ink)
                            .lineLimit(1)
                    }
                    .frame(width: 62)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("friends.tab.add")

                // 2. "全部" (All) circle pill
                let allSelected = selectedAuthorID == nil && filter != .localBuzz
                Button {
                    SaveHaptics.select()
                    withAnimation(springAnimation) {
                        selectedAuthorID = nil
                        if filter == .localBuzz {
                            filter = .recommended
                        }
                    }
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(allSelected ? EditsPalette.activePill : EditsPalette.card)
                                .frame(width: 54, height: 54)
                                .overlay(
                                    Circle()
                                        .stroke(
                                            allSelected ? EditsPalette.ink : EditsPalette.hairline,
                                            lineWidth: allSelected ? 2.2 : 1
                                        )
                                )
                            Image(systemName: "person.2.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(EditsPalette.ink)
                        }
                        Text(copy("All", "全部", "全部", "すべて", "전체"))
                            .font(.caption2.weight(allSelected ? .bold : .medium))
                            .foregroundStyle(allSelected ? EditsPalette.ink : EditsPalette.muted)
                            .lineLimit(1)
                    }
                    .frame(width: 60)
                    .contentShape(Rectangle())
                }
                .savvyPressFeedback()
                .accessibilityAddTraits(allSelected ? .isSelected : [])
                .accessibilityIdentifier("friends.tab.author.all")

                // 3. Followed friend circular avatars
                ForEach(avatarTiles) { tile in
                    let isSelected = selectedAuthorID == tile.id && filter != .localBuzz
                    Button {
                        SaveHaptics.select()
                        withAnimation(springAnimation) {
                            if selectedAuthorID == tile.id {
                                selectedAuthorID = nil
                            } else {
                                selectedAuthorID = tile.id
                                if filter == .localBuzz {
                                    filter = .recommended
                                }
                            }
                        }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .stroke(
                                        isSelected ? EditsPalette.ink : EditsPalette.hairline,
                                        lineWidth: isSelected ? 2.4 : 1
                                    )
                                    .frame(width: 58, height: 58)
                                friendAvatarCircle(name: tile.displayName, url: tile.avatarURL, size: 50)
                            }
                            .frame(width: 58, height: 58)
                            .scaleEffect(isSelected && !reduceMotion ? 1.04 : 1.0)

                            Text(tile.displayName)
                                .font(.caption2.weight(isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? EditsPalette.ink : EditsPalette.muted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(width: 62)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("friends.tab.author.\(tile.id)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.tab.avatarStrip")
    }

    private var filterAndReminderBar: some View {
        HStack(spacing: 4) {
            ForEach(LiveFriendsTabFilter.allCases) { option in
                let isSelected = filter == option
                Button {
                    SaveHaptics.select()
                    withAnimation(springAnimation) {
                        filter = option
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(EditsPalette.ink)
                                .matchedGeometryEffect(id: "friendsFilterCapsule", in: filterPillNS)
                        }
                        HStack(spacing: 4) {
                            if option == .localBuzz {
                                Image(systemName: "flame.fill")
                                    .font(.caption2.weight(.bold))
                            }
                            Text(option.title(language: language.language))
                                .font(.subheadline.weight(isSelected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.84)
                        }
                        .foregroundStyle(isSelected ? Color.white : EditsPalette.ink.opacity(0.76))
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("friends.tab.filter.\(option.rawValue)")
            }
        }
        .padding(4)
        .background(EditsPalette.card, in: Capsule())
        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var feedContent: some View {
        if filter == .localBuzz {
            localBuzzSection(showHeader: false)
        } else if feed.isLoading && feed.entries.isEmpty {
            HStack {
                Spacer()
                ProgressView()
                    .padding(.vertical, 32)
                Spacer()
            }
        } else if feed.failed && feed.entries.isEmpty {
            VStack(spacing: 10) {
                Text(copy("Couldn’t load friends’ places right now.", "暫時無法載入朋友的分享。", "暂时无法加载朋友的分享。", "友だちの場所を読み込めませんでした。", "친구들의 장소를 불러오지 못했어요."))
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.muted)
                Button {
                    SaveHaptics.tap()
                    Task { await onRefresh() }
                } label: {
                    Label(copy("Retry", "重試", "重试", "再試行", "다시 시도"), systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("friends.tab.retry")
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        } else if avatarTiles.isEmpty && feed.entries.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                addFirstFriendInviteCard
                localBuzzSection(showHeader: true)
            }
        } else if filteredPosts.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                filteredEmptyCard
                if !trendingSpotlights.isEmpty {
                    localBuzzSection(showHeader: true)
                }
            }
        } else {
            LazyVStack(spacing: 16) {
                ForEach(filteredPosts) { post in
                    friendPlaceCard(post)
                }
            }
        }
    }

    private var addFirstFriendInviteCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(EditsPalette.ink)
                    .frame(width: 44, height: 44)
                    .background(EditsPalette.card, in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(copy("Add your first friend", "邀請第一位朋友", "邀请第一位朋友", "最初の友だちを追加", "첫 번째 친구 추가하기"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy("See places your friends love, save them in one tap, and get a nudge when you walk nearby.", "看看好友私藏的好店，一鍵收藏到地圖，路過他們推薦的店還會貼心提醒。", "看看好友私藏的好店，一键收藏到地图，路过他们推荐的店还会贴心提醒。", "友だちのお気に入りをワンタップで保存。近くを通ると通知も届きます。", "친구의 최애 장소를 한 번에 저장하고, 근처를 지날 때 알림도 받아보세요."))
                        .font(.footnote)
                        .foregroundStyle(EditsPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            let buttonLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            buttonLayout {
                ShareLink(
                    item: inviteShareItem,
                    subject: Text(copy("Join me on Savvy", "邀請你加入 Savvy", "邀请你加入 Savvy", "Savvy への招待", "Savvy 초대"))
                ) {
                    Label(
                        copy("Share invite link", "分享我的邀請連結", "分享我的邀请链接", "招待リンクを共有", "내 초대 링크 공유"),
                        systemImage: "square.and.arrow.up"
                    )
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(EditsPalette.ink, in: Capsule())
                }
                .savvyPressFeedback(prominent: true)
                .accessibilityIdentifier("friends.tab.shareInvite")

                Button {
                    SaveHaptics.tap()
                    onOpenConnections()
                } label: {
                    Label(
                        copy("Enter invite code", "輸入邀請碼", "输入邀请码", "招待コード入力", "초대 코드 입력"),
                        systemImage: "person.badge.plus"
                    )
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(EditsPalette.ink)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("friends.tab.enterCode")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.tab.emptyInviteCard")
    }

    private var filteredEmptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("No matching friend spots yet", "這個分類還沒有好友分享", "这个分类还没有好友分享", "この条件のスポットはまだありません", "이 조건에 맞는 친구 장소가 아직 없어요"))
                .font(.headline.weight(.bold))
                .foregroundStyle(EditsPalette.ink)
            Text(copy("Try switching filters or browse Local Buzz below.", "試試切換上方篩選，或先看看下面的在地熱議好店。", "试试切换上方筛选，或先看看下面的本地热议好店。", "フィルターを切り替えるか、下の話題スポットをチェックしましょう。", "필터를 바꾸거나 아래 현지 인기 장소를 둘러보세요."))
                .font(.footnote)
                .foregroundStyle(EditsPalette.muted)
            HStack(spacing: 8) {
                if selectedAuthorID != nil {
                    Button {
                        SaveHaptics.select()
                        withAnimation(springAnimation) { selectedAuthorID = nil }
                    } label: {
                        Text(copy("Show all friends", "查看所有朋友", "查看所有朋友", "全員を表示", "모든 친구 보기"))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                }
                Button {
                    SaveHaptics.select()
                    withAnimation(springAnimation) {
                        filter = (filter == .recommended) ? .visited : .recommended
                    }
                } label: {
                    Text(filter == .recommended
                         ? copy("Check Visited", "看看去過", "看看去过", "訪問済みを見る", "다녀온 곳 보기")
                         : copy("Check Recommended", "看看推薦", "看看推荐", "おすすめを見る", "추천 보기"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(EditsPalette.card, in: Capsule())
                        .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
    }

    @ViewBuilder
    private func localBuzzSection(showHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showHeader {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy("Browse Local Buzz first", "先逛逛在地熱議", "先逛逛本地热议", "まずは話題のスポットをチェック", "먼저 현지 인기 장소 둘러보기"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                    Spacer()
                }
                .padding(.top, 2)
                .accessibilityIdentifier("friends.tab.localBuzzPreview")
            }

            if trendingSpotlights.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(copy("Explore buzzing spots on the map", "在地圖上發現在地熱議好店", "在地图上发现本地热议好店", "地図で話題のスポットを探す", "지도에서 현지 인기 장소 찾아보기"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EditsPalette.ink)
                    Text(copy("Move around the map to surface trending neighborhood cafes and restaurants.", "滑動地圖就能自動帶出周邊討論度最高的人氣餐廳與咖啡廳。", "滑动地图就能自动带出周边讨论度最高的人气餐厅与咖啡馆。", "地図を動かすと周辺で話題のカフェやレストランが見つかります。", "지도를 움직이면 주변에서 가장 화제인 카페와 맛집을 바로 찾을 수 있어요."))
                        .font(.footnote)
                        .foregroundStyle(EditsPalette.muted)
                    Button {
                        SaveHaptics.tap()
                        onExploreMap()
                    } label: {
                        Label(copy("Open Map", "打開地圖探索", "打开地图探索", "地図を開く", "지도 열기"), systemImage: "map.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(EditsPalette.ink, in: Capsule())
                    }
                    .savvyPressFeedback(prominent: true)
                    .accessibilityIdentifier("friends.tab.localBuzz.openMap")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(trendingSpotlights) { spotlight in
                        trendingSpotlightCard(spotlight)
                    }
                }
            }
        }
    }

    private func friendPlaceCard(_ post: LiveFriendMapPlace) -> some View {
        let saved = alreadySaved(post.pin)
        let isSavingThis = savingPinID == post.pin.id
        return VStack(alignment: .leading, spacing: 10) {
            // Friend attribution header
            HStack(spacing: 9) {
                friendAvatarCircle(name: post.localizedAuthorName(language.language), url: post.avatarURL, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: post.mapByline(language.language, visits: filter == .visited))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(EditsPalette.ink)
                        .lineLimit(1)
                    if let handle = post.handle, !handle.isEmpty {
                        Text(verbatim: handle.hasPrefix("@") ? handle : "@\(handle)")
                            .font(.caption2)
                            .foregroundStyle(EditsPalette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(post.pin.place.category.displayName(language: language.language))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(EditsPalette.muted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(EditsPalette.card, in: Capsule())
            }

            // Full-bleed venue photo cover
            Button {
                SaveHaptics.tap()
                onViewPostOnMap(post)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    LiveSavedPlaceCover(place: post.pin.place)
                        .frame(maxWidth: .infinity)
                        .frame(height: 196)
                        .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.35),
                            .init(color: .black.opacity(0.62), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: post.pin.place.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.white)
                            .lineLimit(2)
                        if !post.pin.place.address.isEmpty {
                            Text(verbatim: post.pin.place.address)
                                .font(.caption)
                                .foregroundStyle(Color.white.opacity(0.84))
                                .lineLimit(1)
                        }
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)

            // Friend caption / quote
            if let caption = post.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
                Text(verbatim: "“\(caption)”")
                    .font(.subheadline)
                    .foregroundStyle(EditsPalette.ink.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }

            // 1-tap Save + View on Map actions
            let actionLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            actionLayout {
                Button {
                    SaveHaptics.tap()
                    onSavePost(post)
                } label: {
                    HStack(spacing: 6) {
                        if isSavingThis {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(saved
                             ? copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨")
                             : copy("Save", "收藏", "收藏", "保存", "저장"))
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(saved ? EditsPalette.ink : Color.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(saved ? EditsPalette.card : EditsPalette.ink, in: Capsule())
                    .overlay(
                        Capsule().stroke(saved ? EditsPalette.hairline : Color.clear, lineWidth: 0.75)
                    )
                }
                .disabled(savingPinID != nil)
                .savvyPressFeedback(prominent: !saved)
                .accessibilityIdentifier("friends.tab.save.\(post.id.uuidString)")

                Button {
                    SaveHaptics.tap()
                    onViewPostOnMap(post)
                } label: {
                    Label(
                        copy("View on Map", "在地圖查看", "在地图查看", "地図で見る", "지도에서 보기"),
                        systemImage: "map"
                    )
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(EditsPalette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("friends.tab.viewOnMap.\(post.id.uuidString)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.tab.card.\(post.id.uuidString)")
    }

    private func trendingSpotlightCard(_ spotlight: LiveMapTrendingSpotlight) -> some View {
        let saved = alreadySaved(spotlight.pin)
        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                Button {
                    SaveHaptics.tap()
                    onViewSpotlightOnMap(spotlight)
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        LiveSavedPlaceCover(place: spotlight.pin.place)
                            .frame(maxWidth: .infinity)
                            .frame(height: 184)
                            .clipped()

                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.35),
                                .init(color: .black.opacity(0.64), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: spotlight.pin.place.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Color.white)
                                .lineLimit(2)
                            if !spotlight.pin.place.address.isEmpty {
                                Text(verbatim: spotlight.pin.place.address)
                                    .font(.caption)
                                    .foregroundStyle(Color.white.opacity(0.84))
                                    .lineLimit(1)
                            }
                        }
                        .padding(14)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .font(.caption2.weight(.bold))
                    Text(copy(
                        "Local Buzz · \(spotlight.discussionCount)",
                        "在地熱議 · \(spotlight.discussionCount) 則討論",
                        "本地热议 · \(spotlight.discussionCount) 条讨论",
                        "話題 · \(spotlight.discussionCount)件",
                        "현지 인기 · \(spotlight.discussionCount)건"
                    ))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.72), in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
            }

            HStack(spacing: 10) {
                Button {
                    SaveHaptics.tap()
                    onSaveSpotlight(spotlight)
                } label: {
                    Label(
                        saved
                            ? copy("Saved", "已收藏", "已收藏", "保存済み", "저장됨")
                            : copy("Save", "收藏", "收藏", "保存", "저장"),
                        systemImage: saved ? "bookmark.fill" : "bookmark"
                    )
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(saved ? EditsPalette.ink : Color.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(saved ? EditsPalette.card : EditsPalette.ink, in: Capsule())
                    .overlay(Capsule().stroke(saved ? EditsPalette.hairline : Color.clear, lineWidth: 0.75))
                }
                .disabled(savingPinID != nil)
                .savvyPressFeedback(prominent: !saved)
                .accessibilityIdentifier("friends.tab.buzz.save.\(spotlight.id)")

                Button {
                    SaveHaptics.tap()
                    onViewSpotlightOnMap(spotlight)
                } label: {
                    Label(
                        copy("View on Map", "在地圖查看", "在地图查看", "地図で見る", "지도에서 보기"),
                        systemImage: "map"
                    )
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(EditsPalette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(EditsPalette.card, in: Capsule())
                    .overlay(Capsule().stroke(EditsPalette.hairline, lineWidth: 0.75))
                }
                .savvyPressFeedback()
                .accessibilityIdentifier("friends.tab.buzz.viewOnMap.\(spotlight.id)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(EditsPalette.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friends.tab.buzz.\(spotlight.id)")
    }

    private func friendAvatarCircle(name: String, url: URL?, size: CGFloat) -> some View {
        Group {
            if let url {
                CachedAsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        avatarMonogram(name: name, size: size)
                    }
                }
            } else {
                avatarMonogram(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func avatarMonogram(name: String, size: CGFloat) -> some View {
        let initial = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
        return Text(initial.isEmpty ? "F" : initial.uppercased())
            .font(.system(size: max(12, size * 0.40), weight: .bold))
            .foregroundStyle(EditsPalette.ink)
            .frame(width: size, height: size)
            .background(EditsPalette.card)
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}

/// Compact inline pill in the Friends tab header surfacing "路過好友推薦時提醒" (nearby friend wakeup alerts).
@MainActor
private struct LiveFriendsInlineReminderChip: View {
    @ObservedObject var manager: SaveNearbyWakeupManager
    let owner: String
    let onTap: () -> Void
    @Environment(\.appLanguageSettings) private var language

    var body: some View {
        let enabled = manager.friendRemindersEnabled(for: owner)
        Button {
            SaveHaptics.tap()
            onTap()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: enabled ? "bell.badge.fill" : "bell")
                    .font(.caption.weight(.semibold))
                Text(language.localized(
                    english: enabled ? "Nearby Alerts On" : "Nearby Alerts",
                    traditionalChinese: enabled ? "路過提醒已開" : "路過好友推薦提醒",
                    simplifiedChinese: enabled ? "路过提醒已开" : "路过好友推荐提醒",
                    japanese: enabled ? "周辺通知オン" : "近くで通知",
                    korean: enabled ? "주변 알림 켜짐" : "지나갈 때 알림"
                ))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.84)
            }
            .foregroundStyle(enabled ? Color.white : EditsPalette.ink)
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background(enabled ? EditsPalette.ink : EditsPalette.card, in: Capsule())
            .overlay(Capsule().stroke(enabled ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .savvyPressFeedback(prominent: enabled)
        .accessibilityValue(enabled
            ? language.localized(english: "On", traditionalChinese: "已開啟", simplifiedChinese: "已开启", japanese: "オン", korean: "켜짐")
            : language.localized(english: "Off", traditionalChinese: "已關閉", simplifiedChinese: "已关闭", japanese: "オフ", korean: "꺼짐"))
        .accessibilityIdentifier("friends.tab.reminders")
    }
}

/// Compact upward Liquid Glass sheet shown when expanding the bottom dock on the `.friends` tab.
@MainActor
struct LiveFriendsUpwardGlassSheet: View {
    @Binding var filter: LiveFriendsTabFilter
    let reminders: SaveNearbyWakeupManager?
    let owner: String
    let referralURL: URL?
    let onOpenConnections: () -> Void
    let onOpenReminders: () -> Void
    let onDismiss: () -> Void

    @Environment(\.appLanguageSettings) private var language

    private var inviteShareItem: String {
        LiveFriendsTabLogic.inviteShareMessage(referralURL: referralURL, language: language.language)
    }

    var body: some View {
        LiveUpwardGlassSheet(identifier: "live.friends.glass.tools") {
            VStack(alignment: .leading, spacing: 12) {
                // Quick filter strip
                HStack(spacing: 6) {
                    ForEach(LiveFriendsTabFilter.allCases) { option in
                        let active = filter == option
                        Button {
                            SaveHaptics.select()
                            filter = option
                            onDismiss()
                        } label: {
                            Text(option.title(language: language.language))
                                .font(.caption.weight(active ? .bold : .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.84)
                                .foregroundStyle(active ? Color.white : EditsPalette.ink)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(active ? EditsPalette.ink : Color.white.opacity(0.65), in: Capsule())
                                .overlay(Capsule().stroke(active ? Color.clear : EditsPalette.hairline, lineWidth: 0.75))
                        }
                        .savvyPressFeedback(prominent: active)
                        .accessibilityIdentifier("friends.tools.filter.\(option.rawValue)")
                    }
                }

                Divider().opacity(0.5)

                VStack(spacing: 4) {
                    Button {
                        SaveHaptics.tap()
                        onOpenConnections()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 24)
                            Text(copy("Manage Following / Add Friend", "管理追蹤 / 加朋友", "管理关注 / 加朋友", "フォロー管理 / 友だち追加", "팔로우 관리 / 친구 추가"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("friends.tools.manage")

                    if let reminders {
                        let enabled = reminders.friendRemindersEnabled(for: owner)
                        Button {
                            SaveHaptics.tap()
                            onOpenReminders()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: enabled ? "bell.badge.fill" : "bell")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 24)
                                Text(copy("Nearby Friend Alerts", "附近好友提醒設定", "附近好友提醒设置", "周辺の友だち通知設定", "주변 친구 알림 설정"))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(enabled
                                     ? copy("On", "已開啟", "已开启", "オン", "켜짐")
                                     : copy("Off", "已關閉", "已关闭", "オフ", "꺼짐"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(enabled ? EditsPalette.ink : EditsPalette.muted)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditsPalette.muted)
                            }
                            .foregroundStyle(EditsPalette.ink)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .savvyPressFeedback()
                        .accessibilityIdentifier("friends.tools.reminders")
                    }

                    ShareLink(
                        item: inviteShareItem,
                        subject: Text(copy("Join me on Savvy", "邀請你加入 Savvy", "邀请你加入 Savvy", "Savvy への招待", "Savvy 초대"))
                    ) {
                        HStack(spacing: 10) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 24)
                            Text(copy("Share My Invite Link", "分享我的邀請連結", "分享我的邀请链接", "自分の招待リンクを共有", "내 초대 링크 공유"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EditsPalette.muted)
                        }
                        .foregroundStyle(EditsPalette.ink)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .savvyPressFeedback()
                    .accessibilityIdentifier("friends.tools.share")
                }
            }
        }
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}
#endif
