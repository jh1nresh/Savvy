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
    }

    let title: String
    var spokenTitle: String? = nil
    let message: String
    var note: String? = nil
    var privacy: Privacy? = nil
    let primary: Action
    let secondary: Action
    @State private var contentHeight: CGFloat = 370
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
#if SAVVY_MAIN_APP
                SavvyMiniCompanionEyes(size: 54, mood: .idle)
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
                    .foregroundStyle(Color(white: 0.24))
                    .lineSpacing(2)
                    .padding(.top, 10)
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Color(white: 0.39))
                        .padding(.top, 8)
                }
                if let privacy {
                    Link(destination: privacy.url) {
                        HStack(spacing: 4) {
                            Text(privacy.title)
                            Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .tint(Color(white: 0.07))
                    .accessibilityIdentifier(privacy.id)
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
                .padding(.top, privacy == nil ? 24 : 8)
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
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
#if !SAVVY_MAIN_APP
        .frame(maxHeight: contentHeight)
#endif
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(contentHeight)])
        .presentationBackground(.white)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .preferredColorScheme(.light)
    }
}

/// One grant is shared by the app and its extension. Both must disclose the same data.
struct SavvyAISharingDisclosure {
    let language: ShareExtensionLanguage

    var summary: String {
        let data = sharedDataPoints.joined(separator: language.localized(
            english: ", ", traditionalChinese: "、", simplifiedChinese: "、", japanese: "、", korean: ", "
        ))
        return language.localized(
            english: "To answer questions, find places and plan trips, Savvy may send Google Gemini \(data).",
            traditionalChinese: "為了回答問題、找地點和規劃行程，Savvy 可能會將\(data)傳給 Google Gemini。",
            simplifiedChinese: "为了回答问题、查找地点和规划行程，Savvy 可能会将\(data)发送给 Google Gemini。",
            japanese: "質問への回答や場所探し、旅行の計画のため、Savvy は\(data)を Google Gemini に送信することがあります。",
            korean: "답변, 장소 검색, 여행 계획을 위해 Savvy는 \(data) 등을 Google Gemini에 전송할 수 있어요."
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
