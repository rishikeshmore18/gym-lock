import CoreText
import SwiftUI
import UIKit

/// How big everything is on this device.
///
/// The approved design is one picture, 390 wide and 792 tall between the notch
/// and the home bar. `unit` is one tenth of that picture's 100-point grid (the
/// prototype's `1rem`), so every size below is written as the prototype wrote
/// it: `m.r(3.25)` is the headline on every device.
///
/// The unit follows whichever side runs out first. That is what makes a small
/// phone, a tall phone and a tablet show the same page instead of three
/// different ones.
nonisolated struct OBMetrics: Equatable, Sendable {
    var size: CGSize
    var safeTop: CGFloat
    var safeBottom: CGFloat
    /// Points per design unit.
    var unit: CGFloat

    /// The design's own canvas, in units.
    static let designWidth: CGFloat = 39
    static let designHeight: CGFloat = 79.2
    /// Content never grows wider than this, in units. Close to the design's
    /// own width, so a sentence breaks in the same place on every device.
    static let contentWidth: CGFloat = 41

    init(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat) {
        self.size = size
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        let usable = max(1, size.height - safeTop - safeBottom)
        let fitted = min(size.width / Self.designWidth, usable / Self.designHeight)
        // The floor keeps a phone held sideways whole; the ceiling keeps a
        // large tablet from turning into a billboard.
        unit = min(max(fitted, 4.2), 17)
    }

    static let placeholder = OBMetrics(size: CGSize(width: 390, height: 844), safeTop: 54, safeBottom: 26)

    /// Design units to points.
    func r(_ units: CGFloat) -> CGFloat { units * unit }

    /// The prototype's plain pixels (1/10 of a unit) to points.
    func px(_ pixels: CGFloat) -> CGFloat { pixels * unit / 10 }

    /// The column all content lives in.
    var column: CGFloat { min(size.width, r(Self.contentWidth)) }
    /// Distance from the screen edge to the column.
    var columnInset: CGFloat { (size.width - column) / 2 }

    /// A control's height that never drops under a comfortable finger target.
    func touch(_ units: CGFloat) -> CGFloat { max(r(units), 44) }
}

extension EnvironmentValues {
    @Entry var ob: OBMetrics = .placeholder
}

// MARK: - Type

/// SF at the exact weights the design uses.
nonisolated enum OBType {
    /// CSS weights (400...900) to UIKit's scale, in between ones included.
    static func weight(_ css: CGFloat) -> UIFont.Weight {
        let stops: [(CGFloat, CGFloat)] = [(400, 0), (500, 0.23), (600, 0.3), (700, 0.4), (800, 0.56), (900, 0.62)]
        guard css > 400 else { return .regular }
        for index in 1..<stops.count where css <= stops[index].0 {
            let (c0, w0) = stops[index - 1]
            let (c1, w1) = stops[index]
            return UIFont.Weight(rawValue: w0 + (w1 - w0) * (css - c0) / (c1 - c0))
        }
        return .black
    }

    static func uiFont(_ size: CGFloat, _ css: CGFloat) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight(css))
    }

    /// The width of one line of text, tracking included.
    static func width(_ text: String, size: CGFloat, weight css: CGFloat, tracking: CGFloat = 0) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return ceil(
            (text as NSString).size(
                withAttributes: [.font: uiFont(size, css), .kern: tracking]
            ).width
        )
    }
}

extension Font {
    /// SF at `size` points and a CSS style weight.
    nonisolated static func ob(_ size: CGFloat, _ css: CGFloat = 500) -> Font {
        Font(OBType.uiFont(size, css) as CTFont)
    }
}

// MARK: - Colour

/// The two rooms of the onboarding, dark and light, on the app's own tokens.
nonisolated enum OBTone: Equatable, Sendable {
    case dark
    case light

    var isDark: Bool { self == .dark }

    var background: Color { isDark ? Color(red: 18 / 255, green: 18 / 255, blue: 19 / 255) : Color(red: 250 / 255, green: 249 / 255, blue: 246 / 255) }
    var text: Color { isDark ? .white : Self.inkColor }
    /// Supporting text.
    var secondary: Color { isDark ? .white.opacity(0.66) : Color(white: 107 / 255) }
    /// The quiet line above a headline.
    var tertiary: Color { isDark ? .white.opacity(0.5) : Color(white: 119 / 255) }
    var hairline: Color { isDark ? .white.opacity(0.17) : Color(red: 224 / 255, green: 223 / 255, blue: 219 / 255) }
    /// The fill of an answer, a field, a chip.
    var fill: Color { isDark ? .white.opacity(0.075) : .white }
    /// The fill of something chosen, and what is written on it.
    var on: Color { isDark ? .white : Self.inkColor }
    var onText: Color { isDark ? Self.inkColor : .white }

    static let inkColor = Color(red: 26 / 255, green: 26 / 255, blue: 26 / 255)
    static let coral = Color(red: 232 / 255, green: 93 / 255, blue: 78 / 255)
}

extension Color {
    /// `0xRRGGBB`, for the stand-in app icons only.
    nonisolated init(obHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Springs

extension Animation {
    /// The design's springs, by Apple's own two numbers.
    nonisolated static func ob(_ response: Double, _ damping: Double = 1, delay: Double = 0) -> Animation {
        .spring(response: response, dampingFraction: damping).delay(delay)
    }

    /// The same, or a short fade when motion is reduced.
    nonisolated static func ob(_ response: Double, _ damping: Double = 1, delay: Double = 0, calm: Bool) -> Animation {
        calm ? .easeOut(duration: 0.2).delay(min(delay, 0.2)) : .ob(response, damping, delay: delay)
    }
}
