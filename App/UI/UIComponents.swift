import SwiftUI
import UIKit

// Shared look: colors, fonts, chunky buttons, haptics.

extension RGB {
    var color: Color { Color(red: Double(r), green: Double(g), blue: Double(b)) }
}

enum UITheme {
    static let bg = Color(red: 0.06, green: 0.055, blue: 0.09)
    static let card = Color(red: 0.12, green: 0.11, blue: 0.17)
    static let cardHi = Color(red: 0.17, green: 0.15, blue: 0.24)
    static let purple = Palette.uiPurple.color
    static let pink = Palette.uiPink.color
    static let orange = Palette.uiOrange.color
    static let red = Color(red: 0.90, green: 0.22, blue: 0.27)
    static let green = Color(red: 0.30, green: 0.89, blue: 0.48)
    static let yellow = Color(red: 1.0, green: 0.79, blue: 0.24)
    static let mainGradient = LinearGradient(colors: [purple, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let orangeGradient = LinearGradient(colors: [orange, Color(red: 1, green: 0.35, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let greenGradient = LinearGradient(colors: [Color(red: 0.2, green: 0.8, blue: 0.4), Color(red: 0.1, green: 0.6, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let redGradient = LinearGradient(colors: [Color(red: 0.95, green: 0.3, blue: 0.3), Color(red: 0.75, green: 0.1, blue: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let grayGradient = LinearGradient(colors: [Color(white: 0.28), Color(white: 0.2)], startPoint: .top, endPoint: .bottom)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .black) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func roleColor(_ r: Role) -> Color {
        switch r {
        case .cook: return orange
        case .cashier: return green
        case .janitor: return Color(red: 0.33, green: 0.8, blue: 0.95)
        case .security: return Color(red: 0.55, green: 0.5, blue: 1.0)
        }
    }
    static func roleIcon(_ r: Role) -> String {
        switch r {
        case .cook: return "flame.fill"
        case .cashier: return "dollarsign.circle.fill"
        case .janitor: return "bubbles.and.sparkles.fill"
        case .security: return "shield.lefthalf.filled"
        }
    }
    static func slotColor(_ slot: Int) -> Color {
        let cols = Palette.playerColors
        guard slot >= 0 && slot < cols.count else { return .white }
        return cols[slot].color
    }
}

enum UIHaptic {
    static func tap() {
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.impactOccurred()
    }
    static func heavy() {
        let g = UIImpactFeedbackGenerator(style: .heavy)
        g.impactOccurred()
    }
    static func light() {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.impactOccurred()
    }
    static func success() {
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(.success)
    }
    static func error() {
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(.error)
    }
}

/// Press-scale button style for chunky menu buttons.
struct UIPressStyle: ButtonStyle {
    var scale: CGFloat = 0.93
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/// Big rounded button with a gradient fill, a thick bottom edge and a label.
struct UIBigButton: View {
    var title: String
    var icon: String? = nil
    var gradient: LinearGradient = UITheme.mainGradient
    var height: CGFloat = 60
    var fontSize: CGFloat = 24
    var enabled: Bool = true
    var sound: UISound = .tap
    var action: () -> Void

    var body: some View {
        Button {
            if enabled {
                UIHaptic.tap()
                AudioManager.shared.ui(sound)
                action()
            } else {
                UIHaptic.error()
                AudioManager.shared.ui(.error)
            }
        } label: {
            HStack(spacing: 10) {
                if let icon = icon { Image(systemName: icon).font(UITheme.font(fontSize * 0.9)) }
                Text(title).font(UITheme.font(fontSize)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: height * 0.34, style: .continuous)
                    .fill(enabled ? gradient : UITheme.grayGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: height * 0.34, style: .continuous)
                    .stroke(Color.white.opacity(enabled ? 0.28 : 0.1), lineWidth: 2)
            )
            .shadow(color: Color.black.opacity(0.45), radius: 0, x: 0, y: 4)
            .opacity(enabled ? 1 : 0.6)
        }
        .buttonStyle(UIPressStyle())
    }
}

/// Small round-rect icon button (back, pause).
struct UIIconButton: View {
    var icon: String
    var size: CGFloat = 44
    var action: () -> Void
    var body: some View {
        Button {
            UIHaptic.light()
            AudioManager.shared.ui(.back)
            action()
        } label: {
            Image(systemName: icon)
                .font(UITheme.font(size * 0.42))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.black.opacity(0.5)))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 2))
        }
        .buttonStyle(UIPressStyle(scale: 0.88))
    }
}

/// Selectable pill (option chips, tabs).
struct UIChip: View {
    var text: String
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button {
            UIHaptic.light()
            AudioManager.shared.ui(.tap)
            action()
        } label: {
            Text(text)
                .font(UITheme.font(14))
                .foregroundColor(selected ? .white : Color.white.opacity(0.75))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Capsule().fill(selected ? AnyShapeStyle(UITheme.mainGradient) : AnyShapeStyle(UITheme.cardHi)))
                .overlay(Capsule().stroke(Color.white.opacity(selected ? 0.35 : 0.08), lineWidth: 1.5))
        }
        .buttonStyle(UIPressStyle(scale: 0.9))
    }
}

/// Color swatch picker item.
struct UISwatch: View {
    var color: Color
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button {
            UIHaptic.light()
            AudioManager.shared.ui(.tap)
            action()
        } label: {
            Circle().fill(color)
                .frame(width: 34, height: 34)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5))
                .padding(4)
                .overlay(Circle().stroke(selected ? Color.white : Color.clear, lineWidth: 3))
                .scaleEffect(selected ? 1.1 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: selected)
        }
        .buttonStyle(UIPressStyle(scale: 0.85))
    }
}

/// Text with a thick outline + drop shadow (logo style).
struct UIStrokedText: View {
    var text: String
    var size: CGFloat
    var fill: LinearGradient = LinearGradient(colors: [Color(red: 1, green: 0.9, blue: 0.3), UITheme.orange], startPoint: .top, endPoint: .bottom)
    var stroke: Color = Color(red: 0.25, green: 0.05, blue: 0.35)
    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                Text(text).font(UITheme.font(size)).foregroundColor(stroke)
                    .offset(x: CGFloat(cos(a)) * size * 0.06, y: CGFloat(sin(a)) * size * 0.06)
            }
            Text(text).font(UITheme.font(size)).foregroundColor(stroke)
                .offset(y: size * 0.1)
            Text(text).font(UITheme.font(size)).foregroundStyle(fill)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// Status toast at the top of any screen.
struct UIToast: View {
    var text: String
    var body: some View {
        Text(text)
            .font(UITheme.font(15))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black.opacity(0.85)))
            .overlay(Capsule().stroke(UITheme.pink.opacity(0.8), lineWidth: 2))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
    }
}

/// Section title used on dark cards.
struct UISectionLabel: View {
    var text: String
    var body: some View {
        Text(text.uppercased())
            .font(UITheme.font(12, .heavy))
            .tracking(1.2)
            .foregroundColor(Color.white.opacity(0.5))
    }
}

/// Look preview that hides the 3D view's black background on dark screens.
struct UIPreviewBox: View {
    var look: CharacterLook
    var role: Role = .cook
    var body: some View {
        CharacterPreview(look: look, role: role)
    }
}
