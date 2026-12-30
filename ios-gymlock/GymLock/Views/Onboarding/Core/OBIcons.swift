import SwiftUI

/// The onboarding's icons, taken stroke for stroke from the approved prototype.
/// Every icon is drawn in a 24 x 24 box and scales with the page.
nonisolated struct OBIcon: Hashable, Sendable {
    nonisolated enum Part: Hashable, Sendable {
        case path(String, filled: Bool = false)
        case circle(CGFloat, CGFloat, CGFloat, filled: Bool = false)
        case rect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, filled: Bool = false)
    }

    var width: CGFloat
    var parts: [Part]

    init(width: CGFloat = 1.8, _ parts: [Part]) {
        self.width = width
        self.parts = parts
    }

    init(filledPath: String) {
        width = 0
        parts = [.path(filledPath, filled: true)]
    }

    /// The stroked and the filled outlines, in the 24 x 24 box.
    var outlines: [(path: Path, filled: Bool)] {
        parts.map { part in
            switch part {
            case let .path(data, filled):
                (OBSVGPath.path(data), filled)
            case let .circle(x, y, r, filled):
                (Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), filled)
            case let .rect(x, y, w, h, r, filled):
                (Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .circular), filled)
            }
        }
    }

    /// Every outline as one shape, for drawing filled icons by hand.
    var combined: Path {
        outlines.reduce(into: Path()) { $0.addPath($1.path) }
    }

    static let zz = OBIcon(width: 1.8, [.path("M4 12h7l-7 8h7M13.500 4h6.500l-6.500 7.500H20")])
    static let cross = OBIcon(width: 2.4, [.path("m6.500 6.500 11 11M17.500 6.500l-11 11")])
    static let back = OBIcon(width: 2.3, [.path("M15 4.5 7.5 12l7.5 7.5")])
    static let go = OBIcon(width: 1.8, [.path("m9 5 7 7-7 7")])
    static let tick = OBIcon(width: 2.4, [.path("m5 12.5 4.6 4.6L19.5 7")])
    static let bag = OBIcon(width: 1.8, [.rect(3, 7.5, 18, 12.5, 2.5), .path("M8.5 7.5V6a2 2 0 0 1 2-2h3a2 2 0 0 1 2 2v1.5M3 12.5h18")])
    static let cap = OBIcon(width: 1.8, [.path("m2.5 9.5 9.500-4.500 9.500 4.500-9.500 4.500z"), .path("M6.500 11.700v4.300c2.800 2.300 8.200 2.300 11 0v-4.300M21.500 9.500v5")])
    static let cal = OBIcon(width: 1.8, [.rect(3.5, 5, 17, 15.5, 2.5), .path("M3.500 10h17M8 3v4M16 3v4")])
    static let fam = OBIcon(width: 1.8, [.circle(8.5, 8, 3.2), .path("M2.500 19.500c.4-3.600 2.900-5.500 6-5.500s5.600 1.900 6 5.500M15.500 5.200a3.200 3.200 0 0 1 0 5.800M18 14.600c2 .8 3.200 2.400 3.500 4.900")])
    static let dots = OBIcon(width: 3, [.path("M5 12h.01M12 12h.01M19 12h.01")])
    static let trend = OBIcon(width: 1.8, [.path("m3 16 5-7 4.500 5L20 5.500M15 5.500h5v5")])
    static let clock = OBIcon(width: 1.8, [.circle(12, 12, 8.7), .path("M12 7v5l3.300 2")])
    static let bars = OBIcon(width: 1.8, [.path("M5 19v-4M10 19v-7M15 19V9M20 19V5")])
    static let bell = OBIcon(width: 1.8, [.path("M3 9.500v5M6 7v10M18 7v10M21 9.500v5M6 12h12")])
    static let bed = OBIcon(width: 1.8, [.path("M3 18.500V6M3 15.500h18v3M21 15.500v-2.500a3 3 0 0 0-3-3h-7v5.500"), .circle(7, 11.5, 1.8)])
    static let alarm = OBIcon(width: 1.8, [.circle(12, 13, 7.3), .path("M12 9v4l2.500 1.700M4 6.500 6.800 4M20 6.500 17.200 4")])
    static let phone = OBIcon(width: 1.8, [.rect(7, 2.8, 10, 18.4, 2.5), .path("M11 18h2")])
    static let list = OBIcon(width: 1.8, [.path("M10 6.500h10M10 12h10M10 17.500h10M4.500 6.500h.01M4.500 12h.01M4.500 17.500h.01")])
    static let hand = OBIcon(width: 1.8, [.path("M12 20s-7.500-4.300-7.500-10A4.200 4.200 0 0 1 12 7.500 4.200 4.200 0 0 1 19.500 10c0 5.700-7.500 10-7.500 10z")])
    static let shield = OBIcon(width: 1.8, [.path("M12 3.500 5 6v5.500c0 4.300 2.900 7.400 7 9 4.100-1.600 7-4.700 7-9V6z")])
    static let star = OBIcon(width: 1.8, [.path("m12 4 2.400 5.100 5.600.7-4.100 3.800 1.100 5.500-5-2.700-5 2.700 1.100-5.500L4 9.800l5.600-.7z")])
    static let pin = OBIcon(width: 1.8, [.path("M12 21s-6.500-5.700-6.500-11a6.500 6.500 0 0 1 13 0c0 5.300-6.500 11-6.500 11z"), .circle(12, 10, 2.3)])
    static let lock = OBIcon(width: 1.8, [.rect(5, 10.5, 14, 10, 2.5), .path("M8 10.500V8a4 4 0 0 1 8 0v2.500")])
    static let moon = OBIcon(width: 1.8, [.path("M19.500 14.500A8 8 0 0 1 9.500 4.500a8 8 0 1 0 10 10z")])
    static let sun = OBIcon(width: 1.8, [.circle(12, 12, 3.8), .path("M12 3v2M12 19v2M3 12h2M19 12h2M5.700 5.700l1.400 1.400M16.900 16.900l1.400 1.400M18.300 5.700l-1.400 1.400M7.100 16.900l-1.400 1.400")])
    static let vid = OBIcon(width: 1.8, [.rect(3, 6.5, 12.5, 11, 2.5), .path("m15.500 11 5-3v8l-5-3")])
    static let find = OBIcon(width: 1.8, [.circle(10.5, 10.5, 6), .path("m15 15 5 5")])
    static let note = OBIcon(width: 1.8, [.path("M6 16.500V11a6 6 0 0 1 12 0v5.500l1.500 1.500h-15zM10 20.500h4")])
    static let play = OBIcon(width: 1.8, [.path("M7 4.500v15l12-7.500z", filled: true)])

    // Filled marks used on the dial and the Alarm page card.
    static let bedFill = OBIcon(filledPath: "M4 10V7.500A2.500 2.500 0 0 1 6.500 5h11A2.500 2.500 0 0 1 20 7.500V10h-1.200v-.4c0-.9-.7-1.600-1.600-1.600h-2.600c-.9 0-1.600.7-1.600 1.600v.4h-2v-.4c0-.9-.7-1.600-1.600-1.600H6.800c-.9 0-1.600.7-1.600 1.600v.4zM2 13.200C2 12 3 11 4.200 11h15.600c1.200 0 2.200 1 2.200 2.200V19h-2v-2H4v2H2z")
    static let alarmFill = OBIcon(filledPath: "M12 5.200a7.800 7.800 0 1 1 0 15.600 7.800 7.800 0 0 1 0-15.600zM11.300 8.600v3.700H8.600v1.600h4.400V8.600zM2.800 8.200a2.900 2.900 0 0 1 4.300-3.900zM21.200 8.200a2.900 2.900 0 0 0-4.300-3.900zM6 19.200l1.400 1.200-1.300 1.300-1.300-1.200zM18 19.200l-1.400 1.200 1.300 1.300 1.300-1.200z")
    static let gymFill = OBIcon(filledPath: "M12 2.200a2.050 2.050 0 1 1 0 4.100 2.050 2.050 0 0 1 0-4.100zM8.600 7.200h6.800c1.100 0 1.900.6 2.300 1.600l1.200 3.100h-1.900l-1-2.200v2.200H8v-2.200l-1 2.200H5.100l1.200-3.100c.4-1 1.200-1.600 2.300-1.600zM1.200 12.500h1.200v-1.700h.9V9.300h1.700v3.200h14V9.300h1.700v1.500h.9v1.700h1.200v1.300h-1.200v1.700h-.9V17H19v-3.200H5V17H3.300v-1.500h-.9v-1.700H1.200zM8 14.700h8l1.300 7.100h-2.400L12 17l-2.900 4.800H6.700z")
    static let moonFill = OBIcon(filledPath: "M20 14.600A8.300 8.300 0 1 1 9.400 4a8.300 8.300 0 0 0 10.600 10.600z")
    static let doneFill = OBIcon(filledPath: "M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18zM10.700 16l6-6.600-1.400-1.300-4.700 5.200-2-2-1.300 1.400z")
    static let alarmSmallFill = OBIcon(filledPath: "M12 5.200a7.800 7.800 0 1 1 0 15.600 7.800 7.800 0 0 1 0-15.600zM11.300 8.600v3.700H8.600v1.600h4.400V8.600z")
}

/// Draws an icon in the current foreground colour.
struct OBIconView: View {
    let icon: OBIcon
    var size: CGFloat

    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 24, y: canvas.height / 24)
            for outline in icon.outlines {
                if outline.filled {
                    context.fill(outline.path, with: .foreground, style: FillStyle(eoFill: true))
                } else {
                    context.stroke(
                        outline.path,
                        with: .foreground,
                        style: StrokeStyle(lineWidth: icon.width, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Generic app icons, shown only before the user has picked real apps. After
/// that iOS draws the real icons itself. No brand is copied here.
nonisolated struct OBStandInApp: Hashable, Identifiable, Sendable {
    var name: String
    var top: UInt32
    var bottom: UInt32
    var icon: OBIcon
    var id: String { name }

    static let all: [OBStandInApp] = [
        OBStandInApp(name: "Photo feed", top: 0x35B8A6, bottom: 0x14788A, icon: OBIcon(width: 1.7, [.rect(3.5, 5, 17, 14, 3), .path("m4 16.500 4.600-4.600 3.600 3.600 2.800-2.700 5 4.700"), .circle(15.5, 9.3, 1.3)])),
        OBStandInApp(name: "Short videos", top: 0xFF9F45, bottom: 0xEE5A2B, icon: OBIcon(width: 1.7, [.rect(6.5, 3, 11, 18, 3), .path("M10.500 9v6l4.700-3z", filled: true)])),
        OBStandInApp(name: "TV shows", top: 0x7373F7, bottom: 0x3D39C4, icon: OBIcon(width: 1.7, [.rect(3, 7, 18, 12, 3), .path("m8.500 3 3.500 4 3.500-4")])),
        OBStandInApp(name: "Forums", top: 0xF5C243, bottom: 0xDB9112, icon: OBIcon(width: 1.7, [.path("M4 5.500h10.500a2 2 0 0 1 2 2V12a2 2 0 0 1-2 2H9l-3.500 3v-3H4a2 2 0 0 1-2-2V7.500a2 2 0 0 1 2-2z"), .path("M19.500 9.500a2 2 0 0 1 2 2v4.500a2 2 0 0 1-2 2v2.500l-3-2.500H12")])),
        OBStandInApp(name: "Live streams", top: 0xF36C9E, bottom: 0xC2326F, icon: OBIcon(width: 1.7, [.circle(12, 12, 2.2, filled: true), .path("M7.800 16.200a6 6 0 0 1 0-8.400M16.200 7.800a6 6 0 0 1 0 8.400M5 19a10 10 0 0 1 0-14M19 5a10 10 0 0 1 0 14")])),
        OBStandInApp(name: "Games", top: 0x5CCB70, bottom: 0x278647, icon: OBIcon(width: 1.7, [.path("M7.500 7h9a5 5 0 0 1 4.900 4l.6 3.600a2.900 2.900 0 0 1-5.200 2.100L15.500 15h-7l-1.300 1.700A2.900 2.900 0 0 1 2 14.600L2.600 11a5 5 0 0 1 4.900-4z"), .path("M8.500 9.500v3M7 11h3M15.300 10h.01M17 12h.01")])),
        OBStandInApp(name: "News", top: 0x8792A0, bottom: 0x465160, icon: OBIcon(width: 1.7, [.path("M4 5h12.500v12a2.500 2.500 0 0 0 2.500 2.500H6.500A2.500 2.500 0 0 1 4 17zM16.500 9H20v8.500a2 2 0 0 1-1.500 2M7 9h6.500M7 12.500h6.500M7 16h4")])),
    ]
}
