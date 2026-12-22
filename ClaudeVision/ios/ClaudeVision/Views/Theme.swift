import SwiftUI

enum Theme {
    static let ink = Color(red: 0.035, green: 0.125, blue: 0.145)
    static let lens = Color(red: 0.075, green: 0.225, blue: 0.255)
    static let rim = Color(red: 0.22, green: 0.40, blue: 0.43)
    static let mist = Color(red: 0.91, green: 0.95, blue: 0.94)
    static let sky = Color(red: 0.56, green: 0.83, blue: 0.91)
    static let marigold = Color(red: 1.0, green: 0.76, blue: 0.29)
    static let coral = Color(red: 0.96, green: 0.44, blue: 0.39)
}

/// Ilovaning belgisi: chap linza ko'rishni, o'ng linza ovozni bildiradi.
struct LensShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.height
        return UnevenRoundedRectangle(
            topLeadingRadius: r * 0.26, bottomLeadingRadius: r * 0.46,
            bottomTrailingRadius: r * 0.46, topTrailingRadius: r * 0.26,
            style: .continuous).path(in: rect)
    }
}

struct GlassesMark: View {
    var seeing: Bool
    var voice: Color
    var level: Double
    var height: CGFloat = 22

    var body: some View {
        HStack(spacing: 0) {
            lens(fill: seeing ? Theme.sky : .clear, opacity: 0.9)
            Rectangle().fill(Theme.mist).frame(width: height * 0.22, height: height * 0.1)
                .offset(y: -height * 0.18)
            lens(fill: voice, opacity: 0.35 + level * 0.65)
        }
        .accessibilityHidden(true)
    }

    private func lens(fill: Color, opacity: Double) -> some View {
        LensShape()
            .fill(fill.opacity(opacity))
            .overlay(LensShape().stroke(Theme.mist, lineWidth: max(1.5, height * 0.08)))
            .frame(width: height * 1.25, height: height)
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Theme.marigold.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

struct RoundButton: ButtonStyle {
    var active = false
    var size: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(active ? Theme.ink : Theme.mist)
            .frame(width: size, height: size)
            .background(active ? Theme.marigold : Theme.lens.opacity(0.9), in: Circle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Circle())
    }
}
