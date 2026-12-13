import SwiftUI
import UIKit

extension Place {
    var sourceConfirmationLabel: String {
        if primarySourceURL?.host(percentEncoded: false)?.localizedCaseInsensitiveContains("maps.apple.com") == true {
            return "Found on Apple Maps"
        }
        if primarySourceURL?.host(percentEncoded: false)?.localizedCaseInsensitiveContains("google") == true ||
            sourcePlatform == .googleMaps {
            return googlePlaceId == nil ? "Found on Google Maps" : "Google Places details"
        }
        if sourcePlatform != .other {
            return "Found on \(sourcePlatform.displayName)"
        }
        if googlePlaceId != nil {
            return "Google Places details"
        }
        return "Source saved"
    }

    func sourceConfirmationLabel(language: AppLanguage) -> String {
        if primarySourceURL?.host(percentEncoded: false)?.localizedCaseInsensitiveContains("maps.apple.com") == true {
            return language.localized(
                english: "Found on Apple Maps",
                traditionalChinese: "來自 Apple Maps",
                simplifiedChinese: "来自 Apple Maps",
                japanese: "Apple マップで見つかりました",
                korean: "Apple 지도에서 찾음"
            )
        }
        if primarySourceURL?.host(percentEncoded: false)?.localizedCaseInsensitiveContains("google") == true ||
            sourcePlatform == .googleMaps {
            return googlePlaceId == nil
                ? language.localized(
                    english: "Found on Google Maps",
                    traditionalChinese: "來自 Google Maps",
                    simplifiedChinese: "来自 Google Maps",
                    japanese: "Google マップで見つかりました",
                    korean: "Google 지도에서 찾음"
                )
                : language.localized(
                    english: "Google Places details",
                    traditionalChinese: "Google Places 詳細資料",
                    simplifiedChinese: "Google Places 详细信息",
                    japanese: "Google Places の詳細情報",
                    korean: "Google Places 상세 정보"
                )
        }
        if sourcePlatform != .other {
            return language.localized(
                english: "Found on \(sourcePlatform.displayName)",
                traditionalChinese: "來自 \(sourcePlatform.displayName)",
                simplifiedChinese: "来自 \(sourcePlatform.displayName)",
                japanese: "\(sourcePlatform.displayName) から",
                korean: "\(sourcePlatform.displayName)에서 찾음"
            )
        }
        if googlePlaceId != nil {
            return language.localized(
                english: "Google Places details",
                traditionalChinese: "Google Places 詳細資料",
                simplifiedChinese: "Google Places 详细信息",
                japanese: "Google Places の詳細情報",
                korean: "Google Places 상세 정보"
            )
        }
        return language.localized(
            english: "Source saved",
            traditionalChinese: "已保存來源",
            simplifiedChinese: "已保存来源",
            japanese: "出典を保存済み",
            korean: "출처 저장됨"
        )
    }

    var cleanMemoryNote: String? {
        guard let note = userFacingNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else {
            return nil
        }
        // `places.note` is unclassified user memory. Strip only lines Savvy
        // itself marked; do not hide user-authored Recommender:/Source handle:
        // /Analysis method: text by prefix.
        let cleanedLines = note
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { line in
                let normalizedLine = line.normalizedSummaryText
                return !SavvyGeneratedLine.isMarked(line) &&
                !Place.isPipelineDiagnosticLine(line) &&
                normalizedLine != name.normalizedSummaryText &&
                normalizedLine != address.normalizedSummaryText
            }
        guard !cleanedLines.isEmpty else { return nil }
        return cleanedLines.joined(separator: "\n")
    }

    var memorySummary: String {
        if let note = cleanMemoryNote {
            return note
        }
        if let dishes = extractedDishes, !dishes.isEmpty {
            return "Saved for \(dishes.prefix(3).joined(separator: ", "))."
        }
        if let recommender = recommender?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recommender.isEmpty {
            return "Recommended by \(recommender)."
        }
        switch status {
        case .visited:
            return "Marked visited in Savvy."
        case .wantToGo:
            return "Saved as a place to try."
        }
    }

    func memorySummary(language: AppLanguage) -> String {
        if let note = cleanMemoryNote {
            return note
        }
        if let dishes = extractedDishes, !dishes.isEmpty {
            return language.localized(
                english: "Saved for \(dishes.prefix(3).joined(separator: ", ")).",
                traditionalChinese: "為了 \(dishes.prefix(3).joined(separator: "、")) 存下。",
                simplifiedChinese: "为了 \(dishes.prefix(3).joined(separator: "、")) 存下。",
                japanese: "\(dishes.prefix(3).joined(separator: "・")) を目当てに保存。",
                korean: "\(dishes.prefix(3).joined(separator: ", ")) 때문에 저장함."
            )
        }
        if let recommender = recommender?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recommender.isEmpty {
            return language.localized(
                english: "Recommended by \(recommender).",
                traditionalChinese: "\(recommender) 推薦。",
                simplifiedChinese: "\(recommender) 推荐。",
                japanese: "\(recommender) のおすすめ。",
                korean: "\(recommender) 추천."
            )
        }
        switch status {
        case .visited:
            return language.localized(
                english: "Marked visited in Savvy.",
                traditionalChinese: "已在 Savvy 標記為去過。",
                simplifiedChinese: "已在 Savvy 标记为去过。",
                japanese: "Savvy で訪問済みに記録。",
                korean: "Savvy에서 방문함으로 표시됨."
            )
        case .wantToGo:
            return language.localized(
                english: "Saved as a place to try.",
                traditionalChinese: "已存成想找時間去的地點。",
                simplifiedChinese: "已存为想找时间去的地点。",
                japanese: "行ってみたい場所として保存。",
                korean: "가보고 싶은 장소로 저장됨."
            )
        }
    }
}

private extension String {
    var normalizedSummaryText: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }
}

// MARK: - Simple Flow Layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = layout(subviews: subviews, proposal: proposal)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(subviews: subviews, proposal: proposal)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func layout(subviews: Subviews, proposal: ProposedViewSize) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        let totalHeight = y + rowHeight
        return (CGSize(width: maxWidth, height: totalHeight), frames)
    }
}

struct PlaceBusinessPhotoCarousel: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    @Environment(\.useSaveBrandDetailStyle) private var useBrandStyle
    var imageURLs: [String]
    var isSearching = false
    var googlePlaceId: String? = nil
    var googleMapsURI: URL? = nil

    @State private var expandedPhoto: PlacePhotoPage?

    var body: some View {
        Group {
            if useBrandStyle && photoPages.isEmpty {
                compactEmptyState
            } else {
                carousel
            }
        }
        .fullScreenCover(item: $expandedPhoto) { page in
            GooglePlacesPhotoViewer(
                page: page,
                onClose: { expandedPhoto = nil }
            )
        }
    }

    private var compactEmptyState: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isSearching ? "hourglass" : "photo")
                .font(.body).foregroundStyle(SaveBrandUI.muted)
                .frame(width: 32, height: 32)
                .background(SaveBrandUI.soft, in: Circle())
                .accessibilityHidden(true)
            Text(emptyPhotoLabel)
                .font(.subheadline).foregroundStyle(SaveBrandUI.muted)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(SaveBrandUI.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SaveBrandUI.ink.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("place.photo.carousel.empty")
    }

    private var carousel: some View {
        ZStack(alignment: showsGoogleAttribution ? .topLeading : .bottomLeading) {
            if photoPages.isEmpty {
                fallbackVisual
                    .frame(height: GoogleMapsAttributionMetrics.carouselHeight)
                    .accessibilityIdentifier("place.photo.carousel.empty")
            } else {
                TabView {
                    ForEach(Array(photoPages.enumerated()), id: \.offset) { index, page in
                        GooglePlacesPhotoCardLayout.overlayCard {
                            photoImage(page.url)
                                .onTapGesture {
                                    if page.isGooglePlacesPhoto {
                                        expandedPhoto = page
                                    }
                                }
                                .accessibilityIdentifier("place.photo.carousel.page")
                        } overlay: {
                            if page.isGooglePlacesPhoto {
                                GooglePlacesPhotoAttributionBar(
                                    authors: page.authors,
                                    mapsURI: page.mapsURI,
                                    compact: true,
                                    onCompactTap: { expandedPhoto = page }
                                )
                            }
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: photoPages.count > 1 ? .automatic : .never))
                .frame(height: GoogleMapsAttributionMetrics.carouselHeight)
            }

            HStack(spacing: 6) {
                Image(systemName: photoPages.isEmpty ? (isSearching ? "hourglass" : "photo") : "camera.fill")
                    .font(.caption2.weight(.bold))
                Text(photoPages.isEmpty ? emptyPhotoLabel : photoLabel)
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .foregroundColor(useBrandStyle ? SaveBrandUI.ink : .saveInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(useBrandStyle ? SaveBrandUI.surface.opacity(0.94) : Color.saveNotebookPage.opacity(0.66))
            .overlay(Capsule().stroke(useBrandStyle ? SaveBrandUI.ink.opacity(0.1) : Color.saveNotebookLine, lineWidth: 1))
            .clipShape(Capsule())
            .padding(8)
        }
        .background {
            if useBrandStyle { SaveBrandUI.surface }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(useBrandStyle ? SaveBrandUI.ink.opacity(0.08) : Color.saveNotebookLine.opacity(0.35), lineWidth: 1)
        )
    }

    private var photoPages: [PlacePhotoPage] {
        PlacePhotoPage.pages(
            imageURLs: imageURLs,
            googlePlaceId: googlePlaceId,
            googleMapsURI: googleMapsURI
        )
    }

    private var showsGoogleAttribution: Bool {
        photoPages.contains(where: \.isGooglePlacesPhoto)
    }

    private var photoLabel: String {
        photoPages.count > 1
            ? languageSettings.localized(
                english: "\(photoPages.count) business photos",
                traditionalChinese: "\(photoPages.count) 張商家照片",
                simplifiedChinese: "\(photoPages.count) 张商家照片",
                japanese: "店舗写真 \(photoPages.count) 枚",
                korean: "매장 사진 \(photoPages.count)장"
            )
            : languageSettings.localized(
                english: "Business photo",
                traditionalChinese: "商家照片",
                simplifiedChinese: "商家照片",
                japanese: "店舗写真",
                korean: "매장 사진"
            )
    }

    private var emptyPhotoLabel: String {
        isSearching
            ? languageSettings.localized(
                english: "Finding business photo",
                traditionalChinese: "正在尋找商家照片",
                simplifiedChinese: "正在查找商家照片",
                japanese: "店舗写真を探しています",
                korean: "매장 사진을 찾는 중"
            )
            : languageSettings.localized(
                english: "No business photo available",
                traditionalChinese: "尚無商家照片",
                simplifiedChinese: "暂无商家照片",
                japanese: "店舗写真はありません",
                korean: "매장 사진이 없어요"
            )
    }

    private var fallbackVisual: some View {
        Rectangle()
            .fill(useBrandStyle ? SaveBrandUI.soft : SaveAtlasPalette.coral)
            .overlay {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(useBrandStyle ? SaveBrandUI.muted : SaveTheme.Colors.cream)
            }
    }

    @ViewBuilder
    private func photoImage(_ url: URL) -> some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure:
                fallbackVisual
            case .empty:
                ProgressView()
                    .tint(.saveInk)
            @unknown default:
                fallbackVisual
            }
        }
    }
}

struct PlacePhotoPage: Identifiable, Hashable {
    let id: String
    let url: URL
    let isGooglePlacesPhoto: Bool
    let authors: [GooglePlacePhotoAuthor]
    let mapsURI: URL?

    static func pages(
        imageURLs: [String],
        googlePlaceId: String?,
        googleMapsURI: URL?
    ) -> [PlacePhotoPage] {
        imageURLs.compactMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
            let isGoogle = GooglePlacesPhotoURL.isGooglePlacesPhotoURL(url)
            let record = GooglePlacePhotoSessionStore.record(for: url)
            let authors = record?.authors ?? []
            // G1: a Google photo without author data must not render as an
            // unattributed image. Drop it so the coral placeholder can show.
            if isGoogle && authors.isEmpty { return nil }
            let mapsURI = record?.googleMapsURI
                ?? googleMapsURI
                ?? GooglePlacesHTMLAttribution.mapsURL(placeId: googlePlaceId)
            return PlacePhotoPage(
                id: trimmed,
                url: url,
                isGooglePlacesPhoto: isGoogle,
                authors: authors,
                mapsURI: isGoogle ? mapsURI : nil
            )
        }
    }
}

/// Sized photo first, then the attribution overlay. A `scaledToFill` image
/// must not expand the ZStack or `.clipped()` on the outer frame drops the
/// author + Google Maps logo off the bottom of the card.
enum GooglePlacesPhotoCardLayout {
    @ViewBuilder
    static func overlayCard<Photo: View, Overlay: View>(
        @ViewBuilder photo: () -> Photo,
        @ViewBuilder overlay: () -> Overlay
    ) -> some View {
        ZStack(alignment: .bottom) {
            photo()
                .frame(maxWidth: .infinity)
                .frame(height: GoogleMapsAttributionMetrics.carouselHeight)
                .clipped()
            overlay()
        }
        .frame(maxWidth: .infinity)
        .frame(height: GoogleMapsAttributionMetrics.carouselHeight)
        .clipped()
    }
}

struct GooglePlacesPhotoAttributionBar: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguageSettings) private var languageSettings
    var authors: [GooglePlacePhotoAuthor]
    var mapsURI: URL?
    var compact = false
    var onCompactTap: (() -> Void)? = nil

    var body: some View {
        Group {
            if compact {
                compactRow
            } else {
                expandedStack
            }
        }
        .padding(.leading, GoogleMapsAttributionMetrics.clearSpaceLeading)
        .padding(.trailing, GoogleMapsAttributionMetrics.clearSpaceTrailing)
        .padding(.top, GoogleMapsAttributionMetrics.clearSpaceTop)
        .padding(.bottom, GoogleMapsAttributionMetrics.clearSpaceBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    .black.opacity(GoogleMapsAttributionMetrics.gradientTopOpacity),
                    .black.opacity(GoogleMapsAttributionMetrics.gradientBottomOpacity),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    /// P1-1 / P1-5: one 44pt row (author left, logo right) opens the viewer.
    /// The visual row is the Button label so XCTest's tap hits real content.
    /// A clear overlay Button was visible to `app.buttons` but swallowed the
    /// tap without running `onCompactTap`.
    private var compactRow: some View {
        Button {
            onCompactTap?()
        } label: {
            compactVisualRow
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityIdentifier("place.photo.attribution.row")
        .accessibilityLabel(compactAccessibilityLabel)
    }

    /// No accessibility identifiers or hidden flags — those steal the Button
    /// identifier in XCTest when they sit inside the label.
    private var compactVisualRow: some View {
        HStack(alignment: .center, spacing: 8) {
            if let author = authors.first {
                attributionText(author.displayName, style: .caption, weight: .semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image("GoogleMapsLogoOnImage")
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(height: GoogleMapsAttributionMetrics.logoHeight)
        }
        .frame(maxWidth: .infinity, minHeight: GoogleMapsAttributionMetrics.minimumTapTarget, alignment: .center)
        .contentShape(Rectangle())
    }

    private var expandedStack: some View {
        VStack(alignment: .leading, spacing: 8) {
            authorButtons

            HStack(alignment: .center, spacing: 8) {
                if let mapsURI {
                    Button {
                        openURL(mapsURI)
                    } label: {
                        attributionText(
                            languageSettings.localized(
                                english: "View on Google Maps",
                                traditionalChinese: "在 Google Maps 查看",
                                simplifiedChinese: "在 Google Maps 查看",
                                japanese: "Google マップで見る",
                                korean: "Google 지도에서 보기"
                            ),
                            style: .footnote,
                            weight: .regular
                        )
                        .frame(maxWidth: .infinity, minHeight: GoogleMapsAttributionMetrics.minimumTapTarget, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("place.photo.attribution.viewOnMaps")
                }

                Spacer(minLength: 8)
                GoogleMapsAttributionLogo()
            }
        }
    }

    /// P1-3: every author is shown, joined with 「、」, each tappable.
    private var authorButtons: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(authors.enumerated()), id: \.offset) { index, author in
                if index > 0 {
                    attributionText("、", style: .footnote, weight: .regular)
                }
                Button {
                    if let uri = author.uri { openURL(uri) }
                } label: {
                    attributionText(author.displayName, style: .footnote, weight: .semibold)
                        .underline(author.uri != nil)
                        .frame(minHeight: GoogleMapsAttributionMetrics.minimumTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(author.uri == nil)
                .accessibilityIdentifier(
                    index == 0
                        ? "place.photo.attribution.author"
                        : "place.photo.attribution.author.\(index)"
                )
                .accessibilityLabel(
                    languageSettings.localized(
                        english: "Photo by \(author.displayName)",
                        traditionalChinese: "照片作者 \(author.displayName)",
                        simplifiedChinese: "照片作者 \(author.displayName)",
                        japanese: "写真提供：\(author.displayName)",
                        korean: "사진 제공: \(author.displayName)"
                    )
                )
            }
        }
    }

    private var compactAccessibilityLabel: String {
        guard let author = authors.first else {
            return languageSettings.localized(
                english: "Open Google photo",
                traditionalChinese: "開啟 Google 照片",
                simplifiedChinese: "打开 Google 照片",
                japanese: "Google の写真を開く",
                korean: "Google 사진 열기"
            )
        }
        return languageSettings.localized(
            english: "Photo by \(author.displayName)",
            traditionalChinese: "照片作者 \(author.displayName)",
            simplifiedChinese: "照片作者 \(author.displayName)",
            japanese: "写真提供：\(author.displayName)",
            korean: "사진 제공: \(author.displayName)"
        )
    }

    private func attributionText(_ text: String, style: Font, weight: Font.Weight) -> some View {
        Text(text)
            .font(style.weight(weight))
            .foregroundStyle(.white)
            .shadow(
                color: .black.opacity(GoogleMapsAttributionMetrics.authorShadowOpacity),
                radius: 2
            )
            .lineLimit(1)
    }
}

struct GoogleMapsAttributionLogo: View {
    /// Official on-imagery logo (light outline). Used on photos and the
    /// black viewer; a separate white wordmark is not in the shipped assets.
    var body: some View {
        Image("GoogleMapsLogoOnImage")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(height: GoogleMapsAttributionMetrics.logoHeight)
            .accessibilityLabel("Google Maps")
            .accessibilityIdentifier("place.photo.attribution.logo")
    }
}

struct GooglePlacesPhotoViewer: View {
    @Environment(\.appLanguageSettings) private var languageSettings
    let page: PlacePhotoPage
    var fixtureImage: Image? = nil
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                Group {
                    if let fixtureImage {
                        fixtureImage
                            .resizable()
                            .scaledToFit()
                    } else {
                        CachedAsyncImage(url: page.url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                            case .empty:
                                ProgressView().tint(.white)
                            default:
                                Image(systemName: "photo")
                                    .font(.largeTitle)
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("place.photo.viewer.image")

                if page.isGooglePlacesPhoto {
                    GooglePlacesPhotoAttributionBar(
                        authors: page.authors,
                        mapsURI: page.mapsURI,
                        compact: false
                    )
                }
            }

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: GoogleMapsAttributionMetrics.minimumTapTarget, height: GoogleMapsAttributionMetrics.minimumTapTarget)
            }
            .padding(16)
            .accessibilityIdentifier("place.photo.viewer.close")
            .accessibilityLabel(languageSettings.localized(
                english: "Close",
                traditionalChinese: "關閉",
                simplifiedChinese: "关闭",
                japanese: "閉じる",
                korean: "닫기"
            ))
        }
    }
}
