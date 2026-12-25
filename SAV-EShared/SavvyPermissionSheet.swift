import SwiftUI

/// The host owns consent and side effects. This view only presents the choice.
struct SavvyPermissionSheet: View {
    struct Action {
        let title: String
        let id: String
        let perform: () -> Void
    }

    struct Privacy {
        let title: String
        let url: URL
        let id: String
        var open: ((URL) -> Void)? = nil
    }

    struct DetailItem: Identifiable, Equatable {
        let id: String
        let systemImage: String
        let title: String
        let detail: String
    }

    nonisolated static let defaultHeight: CGFloat = 370
    nonisolated static let minimumHeight: CGFloat = 200

    nonisolated static func clampedContentHeight(_ measured: CGFloat, maxHeight: CGFloat? = nil) -> CGFloat {
        guard measured.isFinite, measured > 0 else { return defaultHeight }
        let floored = max(minimumHeight, ceil(measured))
        if let maxHeight, maxHeight.isFinite, maxHeight > 0 {
            return min(floored, max(minimumHeight, floor(maxHeight)))
        }
        return floored
    }

    let title: String
    var spokenTitle: String? = nil
    let message: String
    var showsAssistantAvatar = false
    var details: [DetailItem] = []
    var note: String? = nil
    var privacy: Privacy? = nil
    let primary: Action
    let secondary: Action
    var maxCardHeight: CGFloat? = nil
    @State private var contentHeight: CGFloat = SavvyPermissionSheet.defaultHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder
    private func privacyLinkLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
        }
        .font(.footnote.weight(.semibold))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(details.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(white: 0.14))
                        .frame(width: 22, height: 22, alignment: .center)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(white: 0.07))
                        Text(item.detail)
                            .font(.footnote)
                            .foregroundStyle(Color(white: 0.36))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                if index < details.count - 1 {
                    Rectangle()
                        .fill(Color(white: 0.89))
                        .frame(height: 1)
                        .padding(.leading, 48)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(red: 0.957, green: 0.957, blue: 0.969),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(white: 0.91), lineWidth: 1)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
#if SAVVY_MAIN_APP
                if showsAssistantAvatar {
                    SavvyAIAvatar(size: 54, mood: .idle)
                } else {
                    SavvyMiniCompanionEyes(size: 54, mood: .idle)
                }
#else
                ShareSavvyCompanionEyes(size: 54)
#endif
                Text(title)
                    .font(.title2.bold())
                    .accessibilityLabel(spokenTitle ?? title)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.28))
                    .lineSpacing(2)
                    .padding(.top, 8)
                if !details.isEmpty {
                    detailsCard
                        .padding(.top, 14)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Color(white: 0.42))
                        .padding(.top, details.isEmpty ? 8 : 12)
                }
                if let privacy {
                    if let open = privacy.open {
                        Button {
                            open(privacy.url)
                        } label: {
                            privacyLinkLabel(privacy.title)
                                .foregroundStyle(Color(white: 0.07))
                        }
                        .accessibilityIdentifier(privacy.id)
                    } else {
                        Link(destination: privacy.url) {
                            privacyLinkLabel(privacy.title)
                        }
                        .tint(Color(white: 0.07))
                        .accessibilityIdentifier(privacy.id)
                    }
                }
                Button(action: primary.perform) {
                    Text(primary.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .accessibilityIdentifier(primary.id)
                .padding(.top, privacy == nil ? 24 : 6)
                Button(action: secondary.perform) {
                    Text(secondary.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(white: 0.32))
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(secondary.id)
                .padding(.top, 4)
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color(white: 0.07))
            .padding(.horizontal, 26)
            .padding(.top, 28)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                guard measured.isFinite, measured > 0 else { return }
                contentHeight = Self.clampedContentHeight(measured)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
#if !SAVVY_MAIN_APP
        .frame(maxHeight: Self.clampedContentHeight(contentHeight, maxHeight: maxCardHeight))
#endif
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(Self.clampedContentHeight(contentHeight))])
        .presentationBackground(.white)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .preferredColorScheme(.light)
    }
}

/// One grant is shared by the app and its extension. Both must disclose the same data.
struct SavvyAISharingDisclosure {
    let language: ShareExtensionLanguage

    var leadMessage: String {
        language.localized(
            english: "To answer questions and find places, Savvy sends the following to Google Gemini:",
            traditionalChinese: "為了回答提問與尋找地點，Savvy 會將以下內容傳送給 Google Gemini：",
            simplifiedChinese: "为了回答提问与查找地点，Savvy 会将以下内容发送给 Google Gemini：",
            japanese: "質問への回答や場所探しのため、Savvy は以下を Google Gemini に送信します：",
            korean: "질문에 답하고 장소를 찾기 위해 Savvy는 다음 정보를 Google Gemini에 전송해요:"
        )
    }

    var detailItems: [SavvyPermissionSheet.DetailItem] {
        [
            .init(
                id: "ai.disclosure.prompts",
                systemImage: "bubble.left.and.bubble.right",
                title: language.localized(
                    english: "Questions & chat",
                    traditionalChinese: "提問與對話",
                    simplifiedChinese: "提问与对话",
                    japanese: "質問と会話",
                    korean: "질문과 대화"
                ),
                detail: language.localized(
                    english: "Your prompts and chat history",
                    traditionalChinese: "你的提問與對話紀錄",
                    simplifiedChinese: "你的提问与对话记录",
                    japanese: "質問内容と会話履歴",
                    korean: "질문 내용과 대화 기록"
                )
            ),
            .init(
                id: "ai.disclosure.savedPlaces",
                systemImage: "mappin.and.ellipse",
                title: language.localized(
                    english: "Relevant saved places",
                    traditionalChinese: "相關收藏地點",
                    simplifiedChinese: "相关收藏地点",
                    japanese: "関連する保存スポット",
                    korean: "관련 저장 장소"
                ),
                detail: language.localized(
                    english: "Names, addresses, coordinates & notes",
                    traditionalChinese: "名稱、地址、座標與筆記",
                    simplifiedChinese: "名称、地址、坐标与笔记",
                    japanese: "名称・住所・座標・メモ",
                    korean: "이름·주소·좌표·메모"
                )
            ),
            .init(
                id: "ai.disclosure.sharedContent",
                systemImage: "link",
                title: language.localized(
                    english: "Shared items",
                    traditionalChinese: "分享的內容",
                    simplifiedChinese: "分享的内容",
                    japanese: "共有したコンテンツ",
                    korean: "공유한 항목"
                ),
                detail: language.localized(
                    english: "Links, captions & screenshots you send",
                    traditionalChinese: "你傳送的連結、貼文與截圖",
                    simplifiedChinese: "你发送的链接、帖子与截图",
                    japanese: "送信したリンク・投稿文・スクリーンショット",
                    korean: "보낸 링크·게시글·스크린샷"
                )
            ),
        ]
    }

    var summary: String {
        let data = sharedDataPoints.joined(separator: language.localized(
            english: ", ", traditionalChinese: "、", simplifiedChinese: "、", japanese: "、", korean: ", "
        ))
        return language.localized(
            english: "To answer questions and find places, Savvy may send Google Gemini \(data).",
            traditionalChinese: "為了回答問題和找地點，Savvy 可能會將\(data)傳給 Google Gemini。",
            simplifiedChinese: "为了回答问题和查找地点，Savvy 可能会将\(data)发送给 Google Gemini。",
            japanese: "質問への回答や場所探しのため、Savvy は\(data)を Google Gemini に送信することがあります。",
            korean: "답변과 장소 검색을 위해 Savvy는 \(data) 등을 Google Gemini에 전송할 수 있어요."
        )
    }

    var sharedDataPoints: [String] {
        [
            language.localized(
                english: "your questions and chat history", traditionalChinese: "你的提問與對話紀錄", simplifiedChinese: "你的提问与对话记录",
                japanese: "質問と会話履歴", korean: "질문과 대화 기록"
            ),
            language.localized(
                english: "relevant saved place details (names, addresses, coordinates and notes)",
                traditionalChinese: "相關收藏地點的名稱、地址、座標和筆記",
                simplifiedChinese: "相关收藏地点的名称、地址、坐标和笔记",
                japanese: "関連する保存スポットの名称・住所・座標・メモ", korean: "관련 저장 장소의 이름·주소·좌표·메모"
            ),
            language.localized(
                english: "and links, captions or screenshots you share",
                traditionalChinese: "你提供的連結、貼文或截圖",
                simplifiedChinese: "你提供的链接、帖子或截图",
                japanese: "共有したリンク・投稿文・スクリーンショット", korean: "공유한 링크·게시글·스크린샷"
            ),
        ]
    }

    var controlNote: String {
        language.localized(
            english: "You can turn off AI sharing anytime in Profile.",
            traditionalChinese: "隨時可在「個人檔案」關閉 AI 資料分享。",
            simplifiedChinese: "随时可在“个人资料”关闭 AI 数据共享。",
            japanese: "AI への共有はプロフィールでいつでもオフにできます。",
            korean: "프로필에서 언제든 AI 데이터 공유를 끌 수 있어요."
        )
    }

    var privacyPolicyLinkTitle: String {
        language.localized(
            english: "Privacy Policy", traditionalChinese: "隱私政策", simplifiedChinese: "隐私政策",
            japanese: "プライバシーポリシー", korean: "개인정보 처리방침"
        )
    }
}
