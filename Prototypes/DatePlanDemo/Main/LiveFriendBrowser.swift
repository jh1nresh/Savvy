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
#endif
