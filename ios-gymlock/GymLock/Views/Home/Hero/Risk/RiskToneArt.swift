//
//  RiskToneArt.swift
//  GymLock · streak at risk, Matrix
//
//  An alarm in light: the caution sign blazes in white dots, its mark is the dots that are missing, and
//  shock rings run out from it through a faint field.
//  Approved prototype: docs/prototypes/streak-risk-card.html, variation 1, Matrix.
//
//  Card space is 1000 x 488, scaled uniformly; the dot table is fixed, so every device shows the same
//  dots. Once the entrance settles the sign and the field are two still images, and a frame only adds
//  the dots a ring is passing through.
//

import SwiftUI

nonisolated struct RiskDot: Sendable {
    var x: Double
    var y: Double
    var r: Double
    /// Field dots: how far outside the sign's edge.
    var outside: Double
    /// Distance from the coral point; the entrance spreads out from it.
    var reach: Double
}

nonisolated enum RiskToneField {
    static let centerX = 762.0
    static let markY = 344.0
    private static let top = 44.0
    private static let height = 364.0

    static let sign: [RiskDot] = table.sign
    static let field: [RiskDot] = table.field

    private static let table: (sign: [RiskDot], field: [RiskDot]) = {
        var sign: [RiskDot] = [], field: [RiskDot] = []
        let pitch = 8.6, slope = 3.0.squareRoot() / 2
        for j in 0..<57 {
            for i in 0..<72 {
                let x = centerX + Double(i - 38) * pitch + (j % 2 == 1 ? pitch / 2 : 0)
                let y = 6 + Double(j) * pitch * 0.985
                if x > 996 || x < 430 || y > 484 { continue }
                let down = (y - top) * 0.5
                let toLeft = down + (x - centerX) * slope, toRight = down - (x - centerX) * slope
                let depth = min(top + height - y, toLeft, toRight) - 5
                let reach = ((x - centerX) * (x - centerX) + (y - markY) * (y - markY)).squareRoot()
                var r: Double
                if depth > 0 {
                    r = RiskMath.lerp(2.6, 4.05, RiskMath.smooth(0, 26, depth))
                    let half = RiskMath.lerp(19, 9, RiskMath.clamp((y - 190) / 110))
                    let gap = max(abs(x - centerX) - half, 190 - y, y - 300)
                    r *= RiskMath.smooth(-3, 8, gap)
                    r *= RiskMath.smooth(20, 30, reach)
                } else {
                    r = 1.0 + 1.1 * exp(depth / 26)
                }
                r *= RiskMath.smooth(440, 590, x)
                if r <= 0.2 { continue }
                let dot = RiskDot(x: x, y: y, r: r, outside: max(0, -depth), reach: reach)
                if depth > 0 { sign.append(dot) } else { field.append(dot) }
            }
        }
        return (sign, field)
    }()
}

/// The settled sign and field, painted once per pixel width.
nonisolated struct RiskToneLayers: @unchecked Sendable {
    var sign: CGImage
    var field: CGImage

    static func paint(pixelWidth: Int) -> RiskToneLayers? {
        guard let sign = image(RiskToneField.sign, pixelWidth), let field = image(RiskToneField.field, pixelWidth) else { return nil }
        return RiskToneLayers(sign: sign, field: field)
    }

    private static func image(_ dots: [RiskDot], _ pixelWidth: Int) -> CGImage? {
        let scale = Double(pixelWidth) / RiskMath.cardWidth
        let height = Int((RiskMath.cardHeight * scale).rounded(.up))
        guard let g = C2D.makeBitmap(pixelWidth, height) else { return nil }
        g.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        g.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        for d in dots { g.addEllipse(in: CGRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)) }
        g.fillPath()
        return g.makeImage()
    }
}

actor RiskToneCache {
    static let shared = RiskToneCache()
    private var kept: (width: Int, layers: RiskToneLayers)?

    func layers(pixelWidth: Int) -> RiskToneLayers? {
        if let kept, kept.width == pixelWidth { return kept.layers }
        guard let made = RiskToneLayers.paint(pixelWidth: pixelWidth) else { return nil }
        kept = (pixelWidth, made)
        return made
    }

    func clear() { kept = nil }
}

enum RiskToneArt {
    /// The point lands, then the first shock ring leaves with the system's warning.
    static let cues: [HapticCue] = [
        HapticCue(t: 0.72, kind: .heavy),
        HapticCue(t: 1.04, kind: .warning),
    ]
    /// Every dot is at rest by now.
    private static let settled = 1.9

    static func draw(_ context: GraphicsContext, k: CGFloat, T: Double?, layers: RiskToneLayers?) {
        var g = context
        g.scaleBy(x: k, y: k)
        let time = T ?? 0
        let still = T == nil
        let breath = still ? 0.5 : 0.5 + 0.5 * sin(time * 2.1)
        let light = still ? 1 : RiskMath.easeOut((time - 0.2) / 0.9)
        let point = still ? 1 : RiskMath.easeOut((time - 0.7) / 0.4)
        let cx = CGFloat(RiskToneField.centerX), my = CGFloat(RiskToneField.markY)
        let coral = Theme.accent

        RiskPeakArt.glow(g, at: CGPoint(x: cx, y: 270), from: 40, to: 300, in: CGRect(x: 430, y: 0, width: 570, height: 488), [
            (0, .white.opacity((0.08 + 0.04 * breath) * light)), (1, .white.opacity(0)),
        ])
        RiskPeakArt.glow(g, at: CGPoint(x: cx, y: my), from: 4, to: 70, in: CGRect(x: cx - 70, y: my - 70, width: 140, height: 140), [
            (0, coral.opacity(0.55 * point)), (1, coral.opacity(0)),
        ])

        let card = CGRect(x: 0, y: 0, width: RiskMath.cardWidth, height: RiskMath.cardHeight)
        let atRest = still || time >= settled
        var faint = Path(), bright = Path()

        if atRest, let layers {
            var layer = g
            layer.opacity = 0.42
            layer.draw(Image(decorative: layers.field, scale: 1), in: card)
        } else {
            for d in RiskToneField.field { add(d, scale: arrival(d, time, delay: 0.4, still: still), to: &faint) }
        }
        if !still, time > 1 {
            for d in RiskToneField.field {
                let w = ring(d.outside, time)
                if w <= 0.02 { continue }
                let scale = arrival(d, time, delay: 0.4, still: false) * (1 + w * 1.9)
                if w > 0.35 { add(d, scale: scale, to: &bright) } else { add(d, scale: scale, to: &faint) }
            }
        }
        g.fill(faint, with: .color(.white.opacity(0.42)))

        if atRest, let layers {
            g.draw(Image(decorative: layers.sign, scale: 1), in: card)
        } else {
            for d in RiskToneField.sign { add(d, scale: arrival(d, time, delay: 0.05, still: still), to: &bright) }
        }
        g.fill(bright, with: .color(.white))

        let r = 16.5 * CGFloat(point)
        g.fill(Path(ellipseIn: CGRect(x: cx - r, y: my - r, width: r * 2, height: r * 2)), with: .color(coral))
    }

    private static func arrival(_ d: RiskDot, _ T: Double, delay: Double, still: Bool) -> Double {
        still ? 1 : RiskMath.easeOut((T - delay - d.reach / 900) / 0.5)
    }

    /// How strongly a shock ring is passing a dot this far outside the sign. A pair leaves every 3 s.
    static func ring(_ outside: Double, _ T: Double) -> Double {
        let cycle = (T - 1).truncatingRemainder(dividingBy: 3)
        var sum = 0.0
        for lag in [0, 0.28] {
            let front = (cycle - lag) * 150
            let off = (outside - front) / 13
            if front <= 0 || abs(off) > 3 { continue }
            sum += exp(-off * off) * max(0, 1 - front / 300)
        }
        return sum
    }

    private static func add(_ d: RiskDot, scale: Double, to path: inout Path) {
        let r = d.r * scale
        if r < 0.15 { return }
        path.addEllipse(in: CGRect(x: d.x - r, y: d.y - r, width: r * 2, height: r * 2))
    }
}
