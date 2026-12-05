import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    static let paper = Color(hex: 0xFAF8F3)
    static let card = Color(hex: 0xFFFFFF)
    static let ink = Color(hex: 0x1A1917)
    static let inkSoft = Color(hex: 0x454139)
    static let muted = Color(hex: 0x746F64)
    static let line = Color(hex: 0xE6DFD2)
    static let accent = Color(hex: 0xB0472B)
    static let darkPaper = Color(hex: 0x141312)
    static let darkSurface = Color(hex: 0x1B1A18)
    static let darkLine = Color(hex: 0x2C2925)
    static let darkInk = Color(hex: 0xECE7DD)
    static let darkMuted = Color(hex: 0x9A9488)
}

enum Theme {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .darkPaper : .paper
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .darkSurface : .card
    }

    static func text(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .darkInk : .ink
    }

    static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .darkMuted : .muted
    }

    static func divider(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .darkLine : .line
    }
}

/// 统一的卡片外观：暖纸底色、细边框、轻阴影。
struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.divider(scheme), lineWidth: 0.8)
            )
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding))
    }
}
