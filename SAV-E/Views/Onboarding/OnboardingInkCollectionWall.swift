import SwiftUI
import UIKit

/// Savvy Build 253 Monochrome Ink palette for first-run onboarding.
/// Pure crisp `#FFFFFF` light / `#000000` dark canvas, `#111111` ink chrome,
/// `#F4F4F5` soft gray secondary pills, and `#6E6E73` secondary text — letting
/// real venue photography and the Living Savvy Companion Avatar lead.
enum OnboardingV9Palette {
    nonisolated static let whiteCanvasHex = "FFFFFF"
    nonisolated static let darkCanvasHex = "000000"
    nonisolated static let inkBlackHex = "111111"
    nonisolated static let softGrayLightHex = "F4F4F5"
    nonisolated static let softGrayDarkHex = "1C1C1E"
    nonisolated static let mutedLightHex = "6E6E73"
    nonisolated static let mutedDarkHex = "98989D"
    nonisolated static let hairlineLightHex = "E5E5EA"
    nonisolated static let hairlineDarkHex = "2C2C2E"

    static let canvas = Color(light: whiteCanvasHex, dark: darkCanvasHex)
    static let surface = Color(light: softGrayLightHex, dark: softGrayDarkHex)
    static let elevatedSurface = Color(light: whiteCanvasHex, dark: softGrayDarkHex)
    static let soft = Color(light: softGrayLightHex, dark: softGrayDarkHex)
    static let ink = Color(light: inkBlackHex, dark: whiteCanvasHex)
    static let muted = Color(light: mutedLightHex, dark: mutedDarkHex)
    static let hairline = Color(light: hairlineLightHex, dark: hairlineDarkHex)

    /// Solid `#111111` primary pill in Light mode, crisp `#FFFFFF` in Dark mode.
    static let action = Color(light: inkBlackHex, dark: whiteCanvasHex)
    static let actionInk = Color(light: whiteCanvasHex, dark: inkBlackHex)
}

enum OnboardingSpotPhotoSource: Equatable, Sendable {
    case bundledVenuePhoto(String)
    case assetCatalog(String)
}

/// Renders a verified real venue photograph from either `BundledVenuePhotos/`
/// or a compressed real shop asset in `Assets.xcassets`.
struct OnboardingVerifiedSpotImage: View {
    let source: OnboardingSpotPhotoSource

    var body: some View {
        switch source {
        case .bundledVenuePhoto(let fileName):
            if let uiImage = SavvyLocalImageCache.bundledImage(named: fileName, subdirectory: "BundledVenuePhotos") {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(OnboardingV9Palette.surface)
            }
        case .assetCatalog(let assetName):
            Image(assetName)
                .resizable()
                .scaledToFill()
        }
    }
}

/// A single illustrative sequence. No location, network, saved records or timers after landing.
struct OnboardingPostDemo: View {
    enum Stage: CaseIterable {
        case post, finding, pin

        func caption(_ language: AppLanguage) -> String {
            switch self {
            case .post: return language.localized(english: "Shared post", traditionalChinese: "分享貼文", simplifiedChinese: "分享帖子", japanese: "投稿を共有", korean: "게시물 공유")
            case .finding: return language.localized(english: "Finding the place…", traditionalChinese: "正在辨識地點…", simplifiedChinese: "正在识别地点…", japanese: "場所を検索中…", korean: "장소 찾는 중…")
            case .pin: return language.localized(english: "Art museum", traditionalChinese: "美術館", simplifiedChinese: "美术馆", japanese: "美術館", korean: "미술관")
            }
        }
    }

    static let photos: [OnboardingSpotPhotoSource] = [
        .bundledVenuePhoto("fubon-museum.jpg"),
        .assetCatalog("OnboardingExampleNanxiang"),
        .assetCatalog("OnboardingExampleJiajia")
    ]

    let language: AppLanguage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: Stage = .post

    var body: some View {
        let current: Stage = reduceMotion ? .pin : stage
        let landed = current == .pin
        VStack(spacing: 14) {
            ZStack {
                OnboardingStreetSketch()
                VStack(spacing: 0) {
                    VStack(spacing: 10) {
                        Color.clear
                            .frame(width: landed ? 88 : 206, height: landed ? 72 : 158)
                            .overlay { OnboardingVerifiedSpotImage(source: Self.photos[0]) }
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                            .overlay {
                                if current == .finding {
                                    Image(systemName: "viewfinder")
                                        .font(.system(size: 58, weight: .light))
                                        .foregroundStyle(.white)
                                        .shadow(radius: 3)
                                }
                            }
                        Label(current.caption(language), systemImage: landed ? "bookmark.fill" :
                                current == .finding ? "magnifyingglass" : "square.and.arrow.up")
                            .font(.subheadline.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding.example.\(current)")
                    }
                    .padding(10)
                    .background(OnboardingV9Palette.canvas, in: RoundedRectangle(cornerRadius: 21))
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 6)
                    .rotationEffect(.degrees(current == .post ? -5 : 0))
                    if landed {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 36))
                            .background(OnboardingV9Palette.canvas, in: Circle())
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 24)
                .padding(.horizontal, 8)
            }
            .frame(minHeight: 280)
            .clipShape(RoundedRectangle(cornerRadius: 26))
            HStack(spacing: 12) {
                ForEach(["photo", "viewfinder", "mappin.and.ellipse"], id: \.self) { icon in
                    if icon != "photo" {
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(OnboardingV9Palette.muted)
                    }
                    Group {
                        if icon == "viewfinder" { SavvyBrandMark(size: 27, framed: false) }
                        else { Image(systemName: icon) }
                    }
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(OnboardingV9Palette.surface, in: Circle())
                }
            }
            .accessibilityHidden(true)
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            do {
                try await Task.sleep(for: .seconds(1))
                withAnimation(.easeInOut(duration: 0.32)) { stage = .finding }
                try await Task.sleep(for: .seconds(1.25))
                withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) { stage = .pin }
            } catch { return }
        }
    }
}

/// Offline illustration only. No location permission or network tiles during the demo.
private struct OnboardingStreetSketch: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for i in -1...8 {
                let x = CGFloat(i) * w / 7
                var street = Path()
                street.move(to: CGPoint(x: x, y: -4))
                street.addLine(to: CGPoint(x: x + 31, y: h + 4))
                context.stroke(street, with: .color(OnboardingV9Palette.canvas), lineWidth: i == 1 ? 14 : 5)
            }
            for i in 0...4 {
                let y = CGFloat(i) * h / 3
                var street = Path()
                street.move(to: CGPoint(x: 0, y: y + 24))
                street.addLine(to: CGPoint(x: w, y: y - 36))
                context.stroke(street, with: .color(OnboardingV9Palette.canvas), lineWidth: i == 1 ? 12 : 5)
            }
        }
        .background(OnboardingV9Palette.ink.opacity(0.10))
        .accessibilityHidden(true)
    }
}
