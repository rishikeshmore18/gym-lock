import FamilyControls
import ManagedSettings
import SwiftUI

/// Everything that can be pressed gives a little under the finger.
struct OBPressStyle: ButtonStyle {
    var scale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(configuration.isPressed ? .ob(0.14) : .ob(0.3, 0.7), value: configuration.isPressed)
    }
}

// MARK: - The lock

/// The padlock of the whole onboarding: drawn, never cut off, and its shackle
/// really opens.
struct OBLockView: View {
    var isOpen: Bool
    var size: CGFloat
    var color: Color

    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let unit = size / 48
        ZStack {
            Self.shackle
                .applying(CGAffineTransform(scaleX: unit, y: unit))
                .stroke(color, style: StrokeStyle(lineWidth: 4.4 * unit, lineCap: .round, lineJoin: .round))
                // Turns around the foot that stays in the body.
                .rotationEffect(.degrees(isOpen ? 26 : 0), anchor: UnitPoint(x: 32.5 / 48, y: 24 / 48))
                .offset(y: isOpen ? -3.5 * unit : 0)
                .animation(.ob(0.36, isOpen ? 0.62 : 1, calm: calm), value: isOpen)
            Self.shell
                .applying(CGAffineTransform(scaleX: unit, y: unit))
                .fill(color, style: FillStyle(eoFill: true))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let shackle = OBSVGPath.path("M15.500 25v-9a8.500 8.500 0 0 1 17 0v9")
    private static let shell = OBSVGPath.path("M13.500 22h21a5.500 5.500 0 0 1 5.500 5.500v11a5.500 5.500 0 0 1-5.500 5.500h-21A5.500 5.500 0 0 1 8 38.500v-11A5.500 5.500 0 0 1 13.500 22zM24 28.300a3.100 3.100 0 0 0-1.500 5.800V37.500a1.500 1.500 0 0 0 3 0V34.100A3.100 3.100 0 0 0 24 28.300z")
}

// MARK: - App icons

/// A generic app icon, shown until the user has picked real apps.
struct OBStandInIcon: View {
    let app: OBStandInApp
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(LinearGradient(colors: [Color(obHex: app.top), Color(obHex: app.bottom)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay { OBIconView(icon: app.icon, size: size * 0.58).foregroundStyle(.white) }
            .accessibilityHidden(true)
    }
}

/// The real icon of an app the user picked. iOS draws it; the app never learns
/// which app it is.
struct OBAppIcon: View {
    let app: OBChosenApp
    var size: CGFloat

    @State private var natural: CGFloat = 0

    var body: some View {
        switch app {
        case let .standIn(standIn):
            OBStandInIcon(app: standIn, size: size)
        case let .app(token):
            fitted(Label(token))
        case let .category(token):
            fitted(Label(token))
        case let .site(token):
            fitted(Label(token))
        }
    }

    /// iOS gives the icon one fixed size, so it is measured and scaled.
    private func fitted(_ label: some View) -> some View {
        label
            .labelStyle(.iconOnly)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { max($0.size.width, $0.size.height) } action: { natural = $0 }
            .scaleEffect(natural > 1 ? size / natural : 1)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The name of a picked app, also drawn by iOS.
struct OBAppName: View {
    let app: OBChosenApp

    var body: some View {
        switch app {
        case let .standIn(standIn): Text(standIn.name)
        case let .app(token): Label(token).labelStyle(.titleOnly)
        case let .category(token): Label(token).labelStyle(.titleOnly)
        case let .site(token): Label(token).labelStyle(.titleOnly)
        }
    }
}

// MARK: - A list row

/// A hairline above, an icon, and what it says.
struct OBRow<Content: View, Trailing: View>: View {
    var icon: OBIcon?
    var padding: CGFloat = 1.7
    var minHeight: CGFloat = 6
    var isLast = false
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    var body: some View {
        HStack(spacing: m.r(1.4)) {
            if let icon { OBIconView(icon: icon, size: m.r(2.2)) }
            content.frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, m.r(padding))
        .frame(minHeight: m.r(minHeight))
        .overlay(alignment: .top) { tone.hairline.frame(height: 1) }
        .overlay(alignment: .bottom) { if isLast { tone.hairline.frame(height: 1) } }
        .contentShape(.rect)
    }
}

// MARK: - The filled button used on sheets

struct OBSheetButton: View {
    var title: String
    var isBusy = false
    var isQuiet = false
    var action: () -> Void

    @Environment(\.ob) private var m

    var body: some View {
        Button {
            OBFeedback.tap()
            action()
        } label: {
            ZStack {
                Text(title).opacity(isBusy ? 0 : 1)
                if isBusy { ProgressView().tint(isQuiet ? OBTone.inkColor : .white) }
            }
            .font(.ob(m.r(1.7), isQuiet ? 550 : 650))
            .foregroundStyle(isQuiet ? Color(white: 0.42) : .white)
            .frame(maxWidth: .infinity)
            .frame(height: isQuiet ? m.touch(4.4) : max(m.r(5.6), 48))
            .background {
                if !isQuiet { RoundedRectangle(cornerRadius: m.r(1.6), style: .continuous).fill(OBTone.inkColor) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(OBPressStyle())
        .disabled(isBusy)
    }
}
