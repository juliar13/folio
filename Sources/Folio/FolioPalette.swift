import FolioCore
import SwiftUI

struct FolioPalette {
    let paper, sidebar, list, ink, muted, faint, line: Color
    let accent, accentSoft, selected, buttonFill, buttonText, surface: Color
    let readRow, readRowSelected, readRowTitle, readRowDetail: Color
    let isDark: Bool

    init(_ scheme: ColorScheme) {
        isDark = scheme == .dark
        paper = Color(hex: isDark ? 0x1A241F : 0xFBFAF6)
        sidebar = Color(hex: isDark ? 0x202D26 : 0xF0F2E9)
        list = Color(hex: isDark ? 0x202A23 : 0xF7F7F0)
        ink = Color(hex: isDark ? 0xF0F2E9 : 0x172921)
        muted = Color(hex: isDark ? 0xBBC7BB : 0x53665B)
        faint = Color(hex: isDark ? 0xA7B6AA : 0x627367)
        line = Color(hex: isDark ? 0x36463B : 0xDBE2D7)
        accent = Color(hex: isDark ? 0xA8D5AE : 0x285D49)
        accentSoft = Color(hex: isDark ? 0x304939 : 0xE0EAE0)
        selected = Color(hex: isDark ? 0x30453A : 0xE5EDE2)
        buttonFill = Color(hex: isDark ? 0xA8D5AE : 0x204E3E)
        buttonText = Color(hex: isDark ? 0x13291C : 0xFFFFFF)
        surface = Color(hex: isDark ? 0x26332B : 0xFCFCF8)
        readRow = Color(hex: isDark ? 0x2C312E : 0xEEEFEA)
        readRowSelected = Color(hex: isDark ? 0x3A413C : 0xE0E4DF)
        readRowTitle = Color(hex: isDark ? 0xBEC7C0 : 0x56605A)
        readRowDetail = Color(hex: isDark ? 0xAEB9B0 : 0x5B655E)
    }

    func feedColors(_ tint: FeedTint) -> (foreground: Color, background: Color) {
        switch tint {
        case .green: (Color(hex: isDark ? 0xACD4A3 : 0x356146), Color(hex: isDark ? 0x354B39 : 0xDCE9D9))
        case .blue: (Color(hex: isDark ? 0xAED1E3 : 0x3E6175), Color(hex: isDark ? 0x334953 : 0xE1EBEF))
        case .orange: (Color(hex: isDark ? 0xF0BA88 : 0x8D5734), Color(hex: isDark ? 0x523C2D : 0xF2E5D7))
        case .purple: (Color(hex: isDark ? 0xD6C4EB : 0x69567E), Color(hex: isDark ? 0x483D56 : 0xECE5F2))
        case .rose: (Color(hex: isDark ? 0xE7B1B8 : 0x8C5161), Color(hex: isDark ? 0x543942 : 0xF1E2E5))
        case .gold: (Color(hex: isDark ? 0xE2CE91 : 0x766128), Color(hex: isDark ? 0x4C452D : 0xEFE9D3))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

struct FeedMark: View {
    @Environment(\.colorScheme) private var colorScheme
    let subscription: Subscription
    let size: CGFloat

    var body: some View {
        let colors = FolioPalette(colorScheme).feedColors(subscription.tint)
        Image(systemName: subscription.symbol)
            .font(.system(size: size * 0.49, weight: .semibold))
            .foregroundStyle(colors.foreground)
            .frame(width: size, height: size)
            .background(colors.background, in: RoundedRectangle(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

struct FolioMark: View {
    var body: some View {
        Image(systemName: "book.fill")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Color(hex: 0xEBF1DB))
            .frame(width: 36, height: 36)
            .background(Color(hex: 0x244E3E), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}
