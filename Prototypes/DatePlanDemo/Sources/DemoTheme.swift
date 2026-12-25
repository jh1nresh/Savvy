import SwiftUI

enum DemoDestination: String, CaseIterable {
    case trips = "旅程", mosey = "漫步", saved = "收藏", map = "地圖", friends = "朋友", passport = "Passport"
    var symbol: String {
        switch self {
        case .trips: "suitcase.fill"
        case .mosey: "figure.walk"
        case .saved: "tray.fill"
        case .map: "globe.asia.australia.fill"
        case .friends: "person.2.fill"
        case .passport: "book.closed.fill"
        }
    }
    var key: String {
        switch self {
        case .trips: "trips"
        case .mosey: "mosey"
        case .saved: "saved"
        case .map: "map"
        case .friends: "friends"
        case .passport: "passport"
        }
    }
}

enum DateTheme {
#if SAVVY_MAIN_APP
    static let ink = SaveBrandUI.ink
    static let muted = SaveBrandUI.muted
    static let canvas = SaveBrandUI.canvas
    static let surface = SaveBrandUI.surface
    static let soft = SaveBrandUI.soft
    static let blue = SaveBrandUI.accent
    static let coral = SaveBrandUI.accent
    static let green = SaveBrandUI.accent
    static let glow = SaveBrandUI.brand
    static let action = SaveBrandUI.action
    static let actionInk = SaveBrandUI.actionInk
#else
    static let ink = Color(red: 0.065, green: 0.075, blue: 0.10)
    static let muted = Color(red: 0.42, green: 0.43, blue: 0.46)
    static let canvas = Color(red: 0.965, green: 0.963, blue: 0.950)
    static let soft = Color(red: 0.947, green: 0.944, blue: 0.925)
    static let coral = Color(red: 0.953, green: 0.31, blue: 0.18)
    static let blue = Color(red: 0.20, green: 0.46, blue: 0.87)
    static let green = Color(red: 0.24, green: 0.44, blue: 0.34)
    static let surface = Color.white
    static let action = ink
    static let actionInk = Color.white
    static let glow = blue
#endif
}

struct DemoPrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 12)
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30).background(.white.opacity(0.15), in: Circle())
            }
            .padding(.horizontal, 18).frame(minHeight: 52)
            .foregroundStyle(DateTheme.actionInk)
            .background(enabled ? DateTheme.action : DateTheme.muted.opacity(0.45), in: Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled)
    }
}

extension View {
    func demoCard() -> some View {
        padding(18).background(DateTheme.surface, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(DateTheme.ink.opacity(0.04)))
            .shadow(color: .black.opacity(0.075), radius: 18, x: 0, y: 6)
    }
}
