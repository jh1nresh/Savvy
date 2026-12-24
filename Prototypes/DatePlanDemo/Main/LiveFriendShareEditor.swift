#if SAVVY_MAIN_APP
import SwiftUI

/// A saved venue supplies identity only. Sharing never publishes private notes, photos or ratings.
@MainActor
struct LiveFriendShareEditor: View {
    let place: Place
    let feed: LiveFriendMapFeed
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageSettings) private var language
    @State private var draft = SharedPostDraft(status: .wantToGo, stars: nil, caption: "")
    @State private var previous: SharedPlacePost?
    @State private var loaded = false
    @State private var failed = false
    @State private var unavailable = false
    @State private var submitting = false
    @State private var keepPhotos = true

    var body: some View {
        NavigationStack {
            Form {
                if unavailable {
                    Text(copy("Confirm the location on your map before sharing.", "請先在地圖上確認這個地點再分享。", "请先在地图上确认这个地点再分享。", "共有前に地図で場所を確認してください。", "공유하기 전에 지도에서 장소를 확인하세요."))
                } else if loaded {
                    Section {
                        Text(place.name).font(.headline)
                        Text(place.address).foregroundStyle(EditsPalette.muted)
                        Picker(copy("Share as", "分享狀態", "分享状态", "ステータス", "공유 상태"), selection: $draft.status) {
                            Text(SharedPostFilter.wantToGo.title(language.language)).tag(PlaceStatus.wantToGo)
                            Text(SharedPostFilter.visited.title(language.language)).tag(PlaceStatus.visited)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("friends.share.status")
                        Toggle(copy("I recommend this place", "我推薦這裡", "我推荐这里", "ここがおすすめ", "이곳을 추천해요"),
                               isOn: $draft.recommended)
                            .accessibilityIdentifier("friends.share.recommend")
                        TextField(copy("Tell friends why (optional)", "想告訴朋友的話（選填）", "想告诉朋友的话（选填）", "友だちへのひとこと（任意）", "친구에게 한마디 (선택)"),
                                  text: $draft.caption, axis: .vertical)
                            .lineLimit(2...6)
                            .accessibilityIdentifier("friends.share.caption")
                        if draft.caption.unicodeScalars.count > 450 {
                            Text("\(draft.caption.unicodeScalars.count) / 500").monospacedDigit().foregroundStyle(EditsPalette.muted)
                        }
                        if let stars = previous?.stars, draft.status == .visited {
                            Toggle(copy("Keep shared rating", "保留已分享的評分", "保留已分享的评分", "共有した評価を残す", "공유한 별점 유지") + " · \(stars) ★",
                                   isOn: Binding(get: { draft.stars != nil }, set: { draft.stars = $0 ? stars : nil }))
                        }
                        if let n = previous?.photo_count, n > 0 {
                            Toggle(copy("Keep shared photos", "保留已分享的相片", "保留已分享的照片", "共有した写真を残す", "공유한 사진 유지") + " (\(n))", isOn: $keepPhotos)
                        }
                    } footer: {
                        Text(copy("Everyone who follows you can see this place and what you share here. Your private notes stay private.",
                                  "所有追蹤你的人都能看到這個地點和這次分享的內容。私人筆記不會分享。",
                                  "所有关注你的人都能看到这个地点和本次分享的内容。私人笔记不会分享。",
                                  "フォロワー全員にこの場所とここで共有する内容が表示されます。個人メモは非公開です。",
                                  "팔로워 모두에게 이 장소와 여기서 공유한 내용이 표시돼요. 개인 메모는 비공개예요."))
                    }
                    Section {
                        Button(previous?.visible_to_followers == true
                               ? copy("Update shared place", "更新分享", "更新分享", "共有内容を更新", "공유 업데이트")
                               : copy("Share with followers", "分享給追蹤者", "分享给关注者", "フォロワーに共有", "팔로워와 공유")) {
                            submit(withdraw: false)
                        }
                        .disabled(!submission.isValid)
                        .accessibilityIdentifier("friends.share.publish")
                        if previous != nil {
                            Button(role: .destructive) { submit(withdraw: true) } label: {
                                Text(copy("Stop sharing", "停止分享", "停止分享", "共有を停止", "공유 중지"))
                            }
                            .accessibilityIdentifier("friends.share.withdraw")
                        }
                    }
                    .disabled(submitting)
                } else if !failed { ProgressView() }
                if failed {
                    Section {
                        Text(copy("Couldn’t confirm sharing. Check your connection and try again.", "無法確認分享狀態，請檢查網路後重試。", "无法确认分享状态，请检查网络后重试。", "共有状態を確認できません。再試行してください。", "공유 상태를 확인할 수 없어요. 다시 시도해 주세요."))
                        if !loaded {
                            Button(copy("Retry", "重試", "重试", "再試行", "다시 시도")) { Task { await load() } }
                        }
                    }
                }
            }
            .disabled(submitting)
            .navigationTitle(LiveExploreSourceFilter.friends.title(language: language.language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Cancel", "取消", "取消", "キャンセル", "취소")) { dismiss() }.disabled(submitting)
                }
            }
            .task { await load() }
            .interactiveDismissDisabled(submitting)
        }
        .tint(EditsPalette.ink)
    }

    private var submission: SharedPostDraft {
        var result = draft
        if result.status != .visited { result.stars = nil }
        if !keepPhotos { result.photos = [] }
        return result
    }

    private func load() async {
        guard !loaded else { return }
        failed = false
        do {
            let post = try await feed.request { try await $0.fetchSharedPost(id: place.id) }
            previous = post
            draft = SharedPostDraft(status: post.status, stars: post.stars, caption: post.caption ?? "", recommended: post.recommended == true)
        } catch SupabaseError.apiError(404, _) {
            let googleID = place.googlePlaceId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let providerID = place.providerPlaceId?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard googleID?.isEmpty == false || (place.locationProvider != nil && providerID?.isEmpty == false) else {
                unavailable = true
                return
            }
            draft.status = place.status
        } catch {
            failed = true
            return
        }
        loaded = true
    }

    private func submit(withdraw: Bool) {
        guard loaded, !submitting, feed.available else { return }
        submitting = true
        failed = false
        let value = submission
        Task {
            defer { submitting = false }
            do {
                if withdraw {
                    try await feed.request { try await $0.withdrawSharedPost(id: place.id) }
                } else {
                    _ = try await feed.request { try await $0.putSharedPost(id: place.id, draft: value) }
                }
                dismiss()
            } catch SupabaseError.apiError(404, _) {
                if withdraw { dismiss() } else { unavailable = true }
            } catch { failed = true }
        }
    }

    private func copy(_ en: String, _ tw: String, _ cn: String, _ ja: String, _ ko: String) -> String {
        language.localized(english: en, traditionalChinese: tw, simplifiedChinese: cn, japanese: ja, korean: ko)
    }
}
#endif
