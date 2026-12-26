//
//  RiskPeakArt.swift
//  GymLock · streak at risk, Ridge
//
//  "The peak": a storm behind one black mountain. The mountain's outline is the caution triangle, the
//  mark is a cleft that burns through the rock, its point is a coral lamp.
//  Approved prototype: docs/prototypes/streak-risk-card.html, variation 1.
//
//  Everything is drawn in the hero card's own 1000 x 488 space and scaled uniformly, and every rough
//  edge comes from a fixed-seed hash, so all devices show the same picture. The heavy layers (storm,
//  rock, lit rock) are painted once, off the main thread, and kept; a frame only composes them.
//

import SwiftUI

// MARK: - Deterministic noise (the prototype's, value for value)

nonisolated enum RiskMath {
    /// The hero card's design space (`MatrixCardGeometry`), readable off the main actor.
    static let cardWidth = 1000.0
    static let cardHeight = 488.0

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x - a) / (b - a))
        return t * t * (3 - 2 * t)
    }
    static func hash(_ n: Double) -> Double {
        let x = sin(n * 127.1 + 31.7) * 43758.5453
        return x - x.rounded(.down)
    }
    static func noise(_ x: Double) -> Double {
        let i = x.rounded(.down)
        let f = x - i
        let u = f * f * (3 - 2 * f)
        return lerp(hash(i), hash(i + 1), u)
    }
    static func fbm(_ x: Double, octaves: Int = 5) -> Double {
        var sum = 0.0, amp = 0.5, freq = 1.0
        for i in 0..<octaves {
            let v = noise(x * freq + Double(i) * 17.3)
            sum += (v - 0.5) * amp
            amp *= 0.5
            freq *= 2.07
        }
        return sum
    }
    static func noise2(_ x: Double, _ y: Double) -> Double {
        let i = x.rounded(.down), j = y.rounded(.down)
        let u = x - i, v = y - j
        let a = u * u * (3 - 2 * u), b = v * v * (3 - 2 * v)
        func at(_ p: Double, _ q: Double) -> Double { hash(p * 1.31 + q * 57.7) }
        let top = lerp(at(i, j), at(i + 1, j), a)
        let bottom = lerp(at(i, j + 1), at(i + 1, j + 1), a)
        return lerp(top, bottom, b)
    }
}

// MARK: - Painted layers

/// The three still layers. Immutable once made, so they can cross threads.
nonisolated struct RiskPeakLayers: @unchecked Sendable {
    var storm: CGImage
    var rock: CGImage
    /// The same rock as the burning mark lights it.
    var lit: CGImage
}

nonisolated enum RiskPeakPainter {
    static let apexX = 762.0
    static let apexY = 40.0
    static let baseY = 452.0
    static let halfWidth = 238.0

    static func paint(pixelWidth: Int) -> RiskPeakLayers? {
        guard let storm = storm(x: apexX, y: 170, radius: 520, strength: 1.5),
              let rock = layer(pixelWidth, paintRock),
              let lit = layer(pixelWidth, paintLit)
        else { return nil }
        return RiskPeakLayers(storm: storm, rock: rock, lit: lit)
    }

    /// A bitmap in card space, origin top left.
    static func layer(_ pixelWidth: Int, _ draw: (CGContext) -> Void) -> CGImage? {
        let scale = Double(pixelWidth) / RiskMath.cardWidth
        let height = Int((RiskMath.cardHeight * scale).rounded(.up))
        guard let g = C2D.makeBitmap(pixelWidth, height) else { return nil }
        g.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(g)
        return g.makeImage()
    }

    static func gray(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    static func gradient(_ stops: [(Double, CGColor)]) -> CGGradient? {
        CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: stops.map(\.1) as CFArray,
            locations: stops.map { CGFloat($0.0) }
        )
    }

    static let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

    /// The mountain's edge on one side (-1 left, 1 right), t from the apex (0) to the foot (1).
    private static func edge(_ side: Double, _ t: Double) -> CGPoint {
        let rough = RiskMath.fbm(t * 7 + (side > 0 ? 40 : 3)) * 28 * RiskMath.smooth(0, 0.25, t)
        return CGPoint(x: apexX + side * (halfWidth * t + rough), y: apexY + (baseY - apexY) * t)
    }

    private static func side(_ s: Double) -> [CGPoint] { (0...90).map { edge(s, Double($0) / 90) } }

    private static func outline() -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: side(-1) + side(1).reversed())
        path.closeSubpath()
        return path
    }

    /// Gullies falling away from the summit.
    private static func strokes(_ g: CGContext, count: Int, alpha: Double) {
        g.setLineCap(.round)
        for n in 0..<count {
            let i = Double(n)
            let s: Double = n % 2 == 1 ? 1 : -1
            let spread = pow(RiskMath.hash(i + 3), 0.8)
            let start = 0.04 + RiskMath.hash(i * 1.7) * 0.74
            let length = 0.08 + RiskMath.hash(i * 2.3) * 0.24
            let path = CGMutablePath()
            for j in 0...8 {
                let t = start + length * Double(j) / 8
                let wobble = RiskMath.fbm(t * 16 + i) * 9
                let p = CGPoint(x: apexX + s * halfWidth * t * spread + wobble, y: apexY + (baseY - apexY) * t)
                if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            g.addPath(path)
            g.setLineWidth(CGFloat(1 + RiskMath.hash(i * 3.1) * 3.6))
            g.setStrokeColor(gray(225, 225, 230, alpha * (0.35 + RiskMath.hash(i) * 0.65)))
            g.strokePath()
        }
    }

    /// The foot dissolves into the dark.
    private static func dissolveFoot(_ g: CGContext) {
        guard let fade = gradient([(0, gray(0, 0, 0, 0)), (1, gray(0, 0, 0, 1))]) else { return }
        g.saveGState()
        g.setBlendMode(.destinationOut)
        g.clip(to: CGRect(x: 0, y: baseY - 80, width: 1000, height: 200))
        g.drawLinearGradient(fade, start: CGPoint(x: 0, y: baseY - 80), end: CGPoint(x: 0, y: baseY + 6), options: extend)
        g.restoreGState()
    }

    private static func paintRock(_ g: CGContext) {
        g.saveGState()
        g.addPath(outline())
        g.clip()
        if let body = gradient([(0, gray(6, 6, 7, 1)), (1, gray(28, 28, 32, 1))]) {
            g.drawLinearGradient(body, start: CGPoint(x: 0, y: apexY), end: CGPoint(x: 0, y: baseY), options: extend)
        }
        strokes(g, count: 230, alpha: 0.085)
        g.restoreGState()

        // Rim light from the storm behind.
        for (s, strength) in [(-1.0, 0.85), (1.0, 0.6)] {
            guard let rim = gradient([(0, gray(235, 235, 240, strength)), (1, gray(235, 235, 240, 0.16))]) else { continue }
            let path = CGMutablePath()
            path.addLines(between: side(s))
            g.saveGState()
            g.setLineWidth(2.8)
            g.setLineJoin(.round)
            g.addPath(path)
            g.replacePathWithStrokedPath()
            g.clip()
            g.drawLinearGradient(rim, start: CGPoint(x: 0, y: apexY), end: CGPoint(x: 0, y: baseY - 60), options: extend)
            g.restoreGState()
        }
        dissolveFoot(g)
    }

    private static func paintLit(_ g: CGContext) {
        g.saveGState()
        g.addPath(outline())
        g.clip()
        strokes(g, count: 320, alpha: 0.42)
        if let reach = gradient([(0, gray(0, 0, 0, 0.95)), (0.45, gray(0, 0, 0, 0.4)), (1, gray(0, 0, 0, 0))]) {
            let c = CGPoint(x: apexX, y: 268)
            g.setBlendMode(.destinationIn)
            g.drawRadialGradient(reach, startCenter: c, startRadius: 6, endCenter: c, endRadius: 132, options: extend)
        }
        g.restoreGState()
        dissolveFoot(g)
    }

    /// Storm cloud, lit from (x, y). 300 x 122 is plenty: it is soft, and drawn enlarged.
    static func storm(x lightX: Double, y lightY: Double, radius: Double, strength: Double) -> CGImage? {
        let w = 300, h = 122
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let fx = Double(x), fy = Double(y)
                let warp = RiskMath.noise2(fx / 46 + 3, fy / 15) * 1.6
                var f = 0.0, amp = 0.5, z = 1.0
                for o in 0..<5 {
                    f += amp * RiskMath.noise2(fx / 40 * z + warp, fy / 17 * z + Double(o) * 9)
                    amp *= 0.5
                    z *= 2.1
                }
                let dx = (fx * 4 - lightX) / 1.15, dy = fy * 4 - lightY
                let light = max(0, 1 - (dx * dx + dy * dy).squareRoot() / radius)
                let v = RiskMath.clamp((f - 0.30) * 2.1) * light * light * strength
                let a = RiskMath.clamp(v) * RiskMath.smooth(330, 620, fx * 4)
                let i = (y * w + x) * 4
                px[i] = UInt8(215 * a)
                px[i + 1] = UInt8(215 * a)
                px[i + 2] = UInt8(222 * a)
                px[i + 3] = UInt8(255 * a)
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

/// Paints the layers once per pixel width and keeps the last set.
actor RiskPeakCache {
    static let shared = RiskPeakCache()
    private var kept: (width: Int, layers: RiskPeakLayers)?

    func layers(pixelWidth: Int) -> RiskPeakLayers? {
        if let kept, kept.width == pixelWidth { return kept.layers }
        guard let made = RiskPeakPainter.paint(pixelWidth: pixelWidth) else { return nil }
        kept = (pixelWidth, made)
        return made
    }

    func clear() { kept = nil }
}

// MARK: - One frame

enum RiskPeakArt {
    /// The mark ignites, the lamp answers with the system's warning, thunder follows the lightning.
    static let cues: [HapticCue] = [
        HapticCue(t: 0.62, kind: .heavy),
        HapticCue(t: 1.12, kind: .warning),
        HapticCue(t: 2.14, kind: .medium),
    ]

    private static let coral = Theme.accent

    /// Sheet lightning: two quick swells, then more than six seconds of dark.
    static func flash(_ T: Double) -> Double {
        guard T >= 1.7 else { return 0 }
        let u = (T - 1.7).truncatingRemainder(dividingBy: 6.5)
        let first = (u - 0.12) / 0.07, second = (u - 0.42) / 0.16
        return exp(-first * first) * 0.55 + exp(-second * second)
    }

    /// - Parameter T: seconds since the entrance began; nil draws the settled, still picture.
    static func draw(_ context: GraphicsContext, k: CGFloat, T: Double?, layers: RiskPeakLayers?) {
        var g = context
        g.scaleBy(x: k, y: k)
        let time = T ?? 0
        let still = T == nil
        let rise = still ? 1 : RiskMath.easeOut((time - 0.05) / 1)
        let burn = still ? 1 : RiskMath.easeOut((time - 0.6) / 0.55)
        let lamp = still ? 1 : RiskMath.easeOut((time - 1.1) / 0.4)
        let breath = still ? 0.6 : 0.6 + 0.4 * sin(time * 1.9) * sin(time * 0.7 + 1)
        let ax = CGFloat(RiskPeakPainter.apexX)
        let card = CGRect(x: 0, y: 0, width: RiskMath.cardWidth, height: RiskMath.cardHeight)

        // Sky
        if let layers {
            let sky = g.resolve(Image(decorative: layers.storm, scale: 1).interpolation(.high))
            let drift = still ? 0 : sin(time / 14) * 26
            let frame = CGRect(x: -20 + drift, y: -10, width: 1200, height: 488)
            var layer = g
            layer.opacity = rise * 0.8
            layer.draw(sky, in: frame)
            let f = still ? 0 : flash(time)
            if f > 0.02 {
                layer.blendMode = .plusLighter
                layer.opacity = min(1, f)
                layer.draw(sky, in: frame)
            }
        }
        glow(g, at: CGPoint(x: ax, y: 300), from: 60, to: 360, in: card, [
            (0, Color(red: 0.588, green: 0.588, blue: 0.62).opacity(0.42 * rise)),
            (1, Color(red: 0.588, green: 0.588, blue: 0.62).opacity(0)),
        ])

        // Mountain
        if let layers {
            var layer = g
            layer.opacity = rise
            layer.draw(Image(decorative: layers.rock, scale: 1), in: card.offsetBy(dx: 0, dy: (1 - rise) * 16))
            layer.opacity = burn * (0.75 + 0.25 * breath)
            layer.draw(Image(decorative: layers.lit, scale: 1), in: card)
        }

        // The mark
        if burn > 0.02 {
            let halo: [(Double, Double)] = [(34, 0.03), (25, 0.045), (17, 0.07), (10, 0.12), (5, 0.2)]
            for (grow, strength) in halo {
                g.fill(cleft(grow: grow, burn: burn), with: .color(.white.opacity(strength * burn * (0.7 + 0.3 * breath))))
            }
            g.fill(cleft(grow: 0, burn: burn), with: .color(.white))
        }

        // The lamp
        let foot = CGPoint(x: ax, y: 366)
        glow(g, at: foot, from: 4, to: 150, in: CGRect(x: ax - 150, y: 216, width: 300, height: 272), [
            (0, coral.opacity((0.6 + 0.2 * breath) * lamp)),
            (0.3, coral.opacity((0.2 + 0.1 * breath) * lamp)),
            (1, coral.opacity(0)),
        ])
        g.fill(Path(ellipseIn: CGRect(x: ax - 16.5, y: 349.5, width: 33, height: 33)), with: .color(coral.opacity(lamp)))

        // Mist at the foot
        let d = time * 6
        mist(g, x: 610 + sin(d / 60) * 34, y: 470, rx: 280, ry: 44)
        mist(g, x: 900 - sin(d / 52) * 36, y: 474, rx: 270, ry: 46)
    }

    private static func cleft(grow o: Double, burn: Double) -> Path {
        let ax = RiskPeakPainter.apexX, top = 164.0, bottom = 164 + 158 * burn
        var p = Path()
        p.move(to: CGPoint(x: ax - 15 - o, y: top))
        p.addQuadCurve(to: CGPoint(x: ax + 15 + o, y: top), control: CGPoint(x: ax, y: top - 10 - o))
        p.addLine(to: CGPoint(x: ax + 5.5 + o * 0.7, y: bottom))
        p.addQuadCurve(to: CGPoint(x: ax - 5.5 - o * 0.7, y: bottom), control: CGPoint(x: ax, y: bottom + 6 + o))
        p.closeSubpath()
        return p
    }

    static func glow(_ g: GraphicsContext, at c: CGPoint, from r0: CGFloat, to r1: CGFloat, in rect: CGRect, _ stops: [(Double, Color)]) {
        let gradient = Gradient(stops: stops.map { .init(color: $0.1, location: $0.0) })
        g.fill(Path(rect), with: .radialGradient(gradient, center: c, startRadius: r0, endRadius: r1))
    }

    static func mist(
        _ g: GraphicsContext, x: Double, y: Double, rx: Double, ry: Double,
        fog: Color = Color(red: 70 / 255, green: 70 / 255, blue: 75 / 255), strength: Double = 0.5
    ) {
        var layer = g
        layer.translateBy(x: x, y: y)
        layer.scaleBy(x: rx, y: ry)
        glow(layer, at: .zero, from: 0, to: 1, in: CGRect(x: -1, y: -1, width: 2, height: 2), [
            (0, fog.opacity(strength)), (0.55, fog.opacity(strength * 0.62)), (1, fog.opacity(0)),
        ])
    }
}
