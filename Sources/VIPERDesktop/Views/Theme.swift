import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    /// A colour that follows the system's light or dark appearance.
    init(light: UInt32, dark: UInt32, alpha: Double = 1, darkAlpha: Double? = nil) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: CGFloat(isDark ? (darkAlpha ?? alpha) : alpha))
        })
    }
}

/// Monochrome, hairlines, one weight of emphasis. Colour is kept for state only.
enum Palette {
    static let bg = Color(light: 0xF7F7F5, dark: 0x0F0F10)
    static let panel = Color(light: 0xFFFFFF, dark: 0x18181A)
    static let sunken = Color(light: 0xF0F0EE, dark: 0x1F1F22)
    static let stage = Color(light: 0x151516, dark: 0x0A0A0B)
    static let line = Color(light: 0x000000, dark: 0xFFFFFF, alpha: 0.09, darkAlpha: 0.1)
    static let ink = Color(light: 0x111111, dark: 0xEDEDED)
    static let ink2 = Color(light: 0x111111, dark: 0xEDEDED, alpha: 0.58, darkAlpha: 0.6)
    static let ink3 = Color(light: 0x111111, dark: 0xEDEDED, alpha: 0.36, darkAlpha: 0.38)
    static let onInk = Color(light: 0xFFFFFF, dark: 0x111111)

    static let green = Color(light: 0x1F9D5C, dark: 0x3DD68C)
    static let amber = Color(light: 0xB7791F, dark: 0xF0B357)
    static let red = Color(light: 0xD93036, dark: 0xFF6369)
    static let blue = Color(light: 0x2563EB, dark: 0x60A5FA)
}

extension View {
    func panel(_ radius: CGFloat = 12) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    func field(_ radius: CGFloat = 10, focused: Bool = false) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(focused ? Palette.ink.opacity(0.5) : Palette.line, lineWidth: 1))
    }
}

/// Solid ink: the one action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Palette.ink
    var height: CGFloat = 40
    var full = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, tint: tint, height: height, full: full)
    }

    private struct Label: View {
        let configuration: Configuration
        let tint: Color
        let height: CGFloat
        let full: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint == Palette.ink ? Palette.onInk : .white)
                .padding(.horizontal, 18)
                .frame(maxWidth: full ? .infinity : nil)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint))
                .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : 0.3)
                .contentShape(Rectangle())
        }
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 32
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(configuration.isPressed ? Palette.sunken : Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

struct PlainIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(Palette.ink2)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(configuration.isPressed ? Palette.sunken : .clear))
            .contentShape(Rectangle())
    }
}

struct StatusDot: View {
    var color: Color
    var size: CGFloat = 7
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

/// The mark: a chevron in a rounded square, ink on paper.
struct LogoMark: View {
    var size: CGFloat = 28
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Palette.ink)
            Chevron()
                .stroke(Palette.onInk, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.44, height: size * 0.34)
                .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
    }
}

struct Chevron: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Palette.ink3)
    }
}

/// The strip across the top: room for the window buttons, then the screen's own items.
struct TopBar<Center: View, Trailing: View>: View {
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 70, height: 1)
            center
            Spacer(minLength: 10)
            trailing
        }
        .frame(height: 48)
        .padding(.trailing, 14)
    }
}
