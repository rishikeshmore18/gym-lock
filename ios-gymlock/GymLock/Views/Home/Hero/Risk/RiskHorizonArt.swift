//
//  RiskHorizonArt.swift
//  GymLock · streak at risk, "the horizon"
//
//  The second approved scene (docs/prototypes/streak-risk-card.html, variation 2). A caution sign rises
//  over the range like a sun, and the ground is the user's own week: it holds for the workouts that are
//  done and gives way where they are missing.
//    Ridge   one hill line per week of the streak (up to 6), a cliff that stops where the week stops,
//            a dashed contour for what is left, falling rocks.
//    Matrix  the same view in white dots; the missing part of the ground keeps falling away.
//
//  Same rules as RiskPeakArt: 1000 x 488 card space, fixed-seed roughness, still layers painted once.
//

import SwiftUI

/// The real week the ground is drawn from.
nonisolated struct RiskWeek: Hashable, Sendable {
    var goal: Int
    var needed: Int
    var streakWeeks: Int

    /// Where the done part of the week ends, in card space.
    var cut: Double {
        let goal = max(1, goal)
        let done = min(goal, max(0, goal - needed))
        return 430 + 570 * Double(done) / Double(goal)
    }

    /// The front ground line of the Ridge scene.
    static func ground(_ x: Double) -> Double {
        let rough = RiskMath.fbm(x / 130 + 4.2, octaves: 6) * 62
        return 404 - rough + RiskMath.smooth(0, 1, 1 - x / 420) * 46
    }
}

// MARK: - Ridge layers

nonisolated struct RiskHorizonLayers: @unchecked Sendable {
    var storm: CGImage
    var sign: CGImage
    /// Far to near, one per kept week.
    var hills: [CGImage]
    var front: CGImage
}

nonisolated enum RiskHorizonPainter {
    static let signX = 776.0
    static let signBase = 298.0
    static let signWidth = 312.0

    static func paint(pixelWidth: Int, week: RiskWeek) -> RiskHorizonLayers? {
        let count = min(6, max(1, week.streakWeeks))
        let hills = (0..<count).compactMap { i in
            RiskPeakPainter.layer(pixelWidth) { paintHill($0, index: i, of: count) }
        }
        guard hills.count == count,
              let storm = RiskPeakPainter.storm(x: signX, y: 150, radius: 470, strength: 1.05),
              let sign = RiskPeakPainter.layer(pixelWidth, paintSign),
              let front = RiskPeakPainter.layer(pixelWidth, { paintFront($0, cut: week.cut) })
        else { return nil }
        return RiskHorizonLayers(storm: storm, sign: sign, hills: hills, front: front)
    }

    private static func paintHill(_ g: CGContext, index: Int, of count: Int) {
        let i = Double(index)
        let u = count > 1 ? i / Double(count - 1) : 1
        let level = RiskMath.lerp(262, 344, u)
        let sag = RiskMath.lerp(190, 120, u)
        let stretch = RiskMath.lerp(210, 150, u)
        let height = RiskMath.lerp(150, 100, u)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 488))
        for x in stride(from: 0.0, through: 1000, by: 4) {
            let rough = RiskMath.fbm(x / stretch + i * 13.1, octaves: 6) * height
            path.addLine(to: CGPoint(x: x, y: level + pow(1 - x / 1000, 1.6) * sag - rough))
        }
        path.addLine(to: CGPoint(x: 1000, y: 488))
        path.closeSubpath()

        g.saveGState()
        g.addPath(path)
        g.clip()
        let q = RiskMath.lerp(104, 30, u)
        let near = RiskPeakPainter.gray(q, q, q + 4, 1)
        let haze = RiskPeakPainter.gray(RiskMath.lerp(q, 104, 0.62), RiskMath.lerp(q, 104, 0.62), RiskMath.lerp(q + 4, 110, 0.62), 1)
        if let body = RiskPeakPainter.gradient([(0, near), (1, haze)]) {
            let top = CGPoint(x: 0, y: RiskMath.lerp(180, 300, u)), bottom = CGPoint(x: 0, y: RiskMath.lerp(360, 450, u))
            g.drawLinearGradient(body, start: top, end: bottom, options: RiskPeakPainter.extend)
        }
        // Paper tooth
        for n in 0..<5200 {
            let k = Double(n)
            g.setFillColor(n % 2 == 1 ? RiskPeakPainter.gray(255, 255, 255, 0.03) : RiskPeakPainter.gray(0, 0, 0, 0.03))
            g.fill(CGRect(x: RiskMath.hash(k) * 1000, y: RiskMath.hash(k + 0.37) * 488, width: 2.2, height: 2.2))
        }
        g.restoreGState()

        // Clear under the words
        guard let fade = RiskPeakPainter.gradient([
            (0, RiskPeakPainter.gray(0, 0, 0, 1)),
            (0.25, RiskPeakPainter.gray(0, 0, 0, 0.985)),
            (0.5, RiskPeakPainter.gray(0, 0, 0, 0.86)),
            (0.75, RiskPeakPainter.gray(0, 0, 0, 0.4)),
            (1, RiskPeakPainter.gray(0, 0, 0, 0)),
        ]) else { return }
        g.saveGState()
        g.setBlendMode(.destinationOut)
        g.drawLinearGradient(fade, start: CGPoint(x: 380, y: 0), end: CGPoint(x: 640, y: 0), options: RiskPeakPainter.extend)
        g.restoreGState()
    }

    /// The ground up to where the week stops, with light catching the edge near the break.
    private static func paintFront(_ g: CGContext, cut: Double) {
        var crest: [CGPoint] = stride(from: 0.0, to: cut, by: 4).map { CGPoint(x: $0, y: RiskWeek.ground($0)) }
        crest.append(CGPoint(x: cut, y: RiskWeek.ground(cut)))

        let body = CGMutablePath()
        body.addLines(between: crest)
        for n in 1...9 {
            let j = Double(n)
            let x = cut + (RiskMath.hash(j * 3.3) - 0.35) * 14 - j * 2.6
            body.addLine(to: CGPoint(x: x, y: RiskMath.lerp(RiskWeek.ground(cut), 492, j / 9)))
        }
        body.addLine(to: CGPoint(x: 0, y: 492))
        body.closeSubpath()
        g.addPath(body)
        g.setFillColor(RiskPeakPainter.gray(3, 3, 4, 1))
        g.fillPath()

        guard let rim = RiskPeakPainter.gradient([
            (0, RiskPeakPainter.gray(240, 240, 245, 0)), (1, RiskPeakPainter.gray(240, 240, 245, 0.75)),
        ]) else { return }
        let line = CGMutablePath()
        line.addLines(between: crest)
        g.saveGState()
        g.setLineWidth(2.6)
        g.setLineJoin(.round)
        g.addPath(line)
        g.replacePathWithStrokedPath()
        g.clip()
        g.drawLinearGradient(rim, start: CGPoint(x: cut - 190, y: 0), end: CGPoint(x: cut, y: 0), options: RiskPeakPainter.extend)
        g.restoreGState()
    }

    /// The sign as a source of light, with an ink mark and the coral point.
    private static func paintSign(_ g: CGContext) {
        let x = signX, y = signBase, w = signWidth
        let h = w * 0.87
        let corners = [CGPoint(x: x, y: y - h), CGPoint(x: x + w / 2, y: y), CGPoint(x: x - w / 2, y: y)]
        let plate = CGMutablePath()
        plate.move(to: CGPoint(x: (corners[2].x + corners[0].x) / 2, y: (corners[2].y + corners[0].y) / 2))
        for i in 0..<3 {
            plate.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 3], radius: w * 0.085)
        }
        plate.closeSubpath()

        g.setLineJoin(.round)
        for spread in stride(from: 30.0, to: 0, by: -1.5) {
            g.addPath(plate)
            g.setLineWidth(spread * 2)
            g.setStrokeColor(RiskPeakPainter.gray(255, 255, 255, 0.022))
            g.strokePath()
        }
        g.addPath(plate)
        g.setFillColor(RiskPeakPainter.gray(255, 255, 255, 1))
        g.fillPath()

        let top = y - h * 0.69, bottom = y - h * 0.41
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: x - w * 0.045, y: top))
        mark.addQuadCurve(to: CGPoint(x: x + w * 0.045, y: top), control: CGPoint(x: x, y: top - w * 0.035))
        mark.addLine(to: CGPoint(x: x + w * 0.02, y: bottom))
        mark.addQuadCurve(to: CGPoint(x: x - w * 0.02, y: bottom), control: CGPoint(x: x, y: bottom + w * 0.022))
        mark.closeSubpath()
        g.addPath(mark)
        g.setFillColor(RiskPeakPainter.gray(11, 11, 13, 1))
        g.fillPath()

        // Theme.accent
        let r = w * 0.044
        g.setFillColor(RiskPeakPainter.gray(232, 93, 78, 1))
        g.fillEllipse(in: CGRect(x: x - r, y: y - h * 0.295 - r, width: r * 2, height: r * 2))
    }
}

/// Paints the layers once per pixel width and week, and keeps the last set.
actor RiskHorizonCache {
    static let shared = RiskHorizonCache()
    private var kept: (width: Int, week: RiskWeek, layers: RiskHorizonLayers)?

    func layers(pixelWidth: Int, week: RiskWeek) -> RiskHorizonLayers? {
        if let kept, kept.width == pixelWidth, kept.week == week { return kept.layers }
        guard let made = RiskHorizonPainter.paint(pixelWidth: pixelWidth, week: week) else { return nil }
        kept = (pixelWidth, week, made)
        return made
    }

    func clear() { kept = nil }
}

// MARK: - Ridge, one frame

enum RiskHorizonArt {
    /// The sign clears the range, the ground gives way, thunder follows the lightning.
    static let cues: [HapticCue] = [
        HapticCue(t: 0.80, kind: .heavy),
        HapticCue(t: 1.25, kind: .warning),
        HapticCue(t: 2.14, kind: .medium),
    ]

    static func draw(_ context: GraphicsContext, k: CGFloat, T: Double?, week: RiskWeek, layers: RiskHorizonLayers?) {
        var g = context
        g.scaleBy(x: k, y: k)
        let time = T ?? 0
        let still = T == nil
        let rise = still ? 1 : RiskMath.easeOut(time - 0.35)
        let breath = still ? 0.5 : 0.5 + 0.5 * sin(time * 1.6)
        let card = CGRect(x: 0, y: 0, width: RiskMath.cardWidth, height: RiskMath.cardHeight)
        let cut = week.cut

        if let layers {
            let drift = still ? 0 : sin(time / 14) * 26
            var sky = g
            sky.opacity = min(1, 0.75 * rise + (still ? 0 : 0.4 * RiskPeakArt.flash(time)))
            sky.draw(sky.resolve(Image(decorative: layers.storm, scale: 1).interpolation(.high)), in: CGRect(x: -20 + drift, y: -10, width: 1200, height: 488))
        }
        let cool = Color(red: 230 / 255, green: 230 / 255, blue: 236 / 255)
        RiskPeakArt.glow(g, at: CGPoint(x: 776, y: 190), from: 30, to: 330, in: CGRect(x: 420, y: 0, width: 580, height: 488), [
            (0, .white.opacity((0.46 + 0.08 * breath) * rise)), (0.4, cool.opacity(0.17 * rise)), (1, cool.opacity(0)),
        ])

        if let layers {
            var sign = g
            sign.opacity = still ? 1 : RiskMath.clamp((time - 0.3) * 3)
            sign.draw(Image(decorative: layers.sign, scale: 1), in: card.offsetBy(dx: 0, dy: (1 - rise) * 90))
            for (i, hill) in layers.hills.enumerated() {
                let e = still ? 1 : RiskMath.easeOut((time - 0.05 - Double(i) * 0.09) / 0.7)
                var layer = g
                layer.opacity = e
                layer.draw(Image(decorative: hill, scale: 1), in: card.offsetBy(dx: 0, dy: (1 - e) * 16))
            }
        }
        RiskPeakArt.mist(
            g, x: max(860, cut + 120) + (still ? 0 : sin(time / 11) * 30), y: 462, rx: 360, ry: 64,
            fog: Color(red: 150 / 255, green: 150 / 255, blue: 157 / 255), strength: 0.75
        )

        if !still, time > 1.6 { rocks(g, time: time, cut: cut) }
        if let layers {
            let e = still ? 1 : RiskMath.easeOut((time - 0.7) / 0.6)
            var layer = g
            layer.opacity = e
            layer.draw(Image(decorative: layers.front, scale: 1), in: card.offsetBy(dx: 0, dy: (1 - e) * 12))
        }

        // What is left of the week.
        let reveal = still ? 1 : RiskMath.easeOut((time - 1.2) / 0.8)
        let start = cut + 26
        let end = RiskMath.lerp(start, 1000, reveal)
        if end > start + 4 {
            var contour = Path()
            contour.move(to: CGPoint(x: start, y: RiskWeek.ground(start)))
            for x in stride(from: start + 4, through: end, by: 4) { contour.addLine(to: CGPoint(x: x, y: RiskWeek.ground(x))) }
            g.stroke(contour, with: .color(.white), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, dash: [10, 10]))
        }
    }

    /// The edge is crumbling.
    private static func rocks(_ g: GraphicsContext, time: Double, cut: Double) {
        let ink = Color(red: 5 / 255, green: 5 / 255, blue: 6 / 255)
        let edge = RiskWeek.ground(cut)
        for n in 0..<11 {
            let i = Double(n)
            let period = 1.7 + RiskMath.hash(i) * 1.6
            let phase: Double = (time + RiskMath.hash(i * 7) * 9).truncatingRemainder(dividingBy: period)
            let u: Double = phase / period * 1.25
            let z = 2.2 + RiskMath.hash(i * 9) * 5.5
            var rock = g
            let reach: Double = RiskMath.hash(i * 3.7) * 26 + 4
            let from: Double = edge + 4 + RiskMath.hash(i * 5) * 18
            let x: Double = cut - 3 + reach * u
            let y: Double = from + u * u * 150
            let spin: Double = u * 4 * (RiskMath.hash(i) - 0.3)
            rock.translateBy(x: CGFloat(x), y: CGFloat(y))
            rock.rotate(by: .radians(spin))
            var p = Path()
            p.addLines([CGPoint(x: -z, y: -z * 0.4), CGPoint(x: z * 0.3, y: -z), CGPoint(x: z, y: z * 0.3), CGPoint(x: -z * 0.2, y: z * 0.8)])
            p.closeSubpath()
            rock.fill(p, with: .color(ink))
        }
    }
}

// MARK: - Matrix

nonisolated enum RiskGroundField {
    static let signX = 776.0
    static let horizon = 300.0
    static let pointY = 300 - 312 * 0.866 * 0.30

    static let sign: [RiskDot] = {
        var dots: [RiskDot] = []
        let pitch = 8.6, height = 312 * 0.866, slope = 3.0.squareRoot() / 2
        let top = horizon - height
        for j in 0..<42 {
            for i in -24...24 {
                let x = signX + Double(i) * pitch + (j % 2 == 1 ? pitch / 2 : 0)
                let y = top + Double(j) * pitch * 0.9
                let depth = min(horizon - y, (y - top) * 0.5 - abs(x - signX) * slope)
                if depth < 6 || y > horizon - 6 { continue }
                let markTop = horizon - height * 0.68, markEnd = horizon - height * 0.41
                let half = RiskMath.lerp(15, 7, RiskMath.clamp((y - markTop) / (height * 0.26)))
                let gap = max(abs(x - signX) - half, markTop - y, y - markEnd)
                let reach = ((x - signX) * (x - signX) + (y - pointY) * (y - pointY)).squareRoot()
                let r = 3.9 * RiskMath.smooth(-2, 7, gap) * RiskMath.smooth(15, 24, reach)
                if r > 0.3 { dots.append(RiskDot(x: x, y: y, r: r, outside: 0, reach: reach)) }
            }
        }
        return dots
    }()
}

enum RiskGroundArt {
    /// The sign clears the horizon, then the ground starts to go.
    static let cues: [HapticCue] = [
        HapticCue(t: 0.80, kind: .heavy),
        HapticCue(t: 1.42, kind: .warning),
    ]

    static func draw(_ context: GraphicsContext, k: CGFloat, T: Double?, week: RiskWeek) {
        var g = context
        g.scaleBy(x: k, y: k)
        let time = T ?? 0
        let still = T == nil
        let rise = still ? 1 : RiskMath.easeOut(time - 0.35)
        let up = (1 - rise) * 80
        let breath = still ? 0.5 : 0.5 + 0.5 * sin(time * 1.9)
        let sx = CGFloat(RiskGroundField.signX)

        RiskPeakArt.glow(g, at: CGPoint(x: sx, y: 200), from: 30, to: 300, in: CGRect(x: 430, y: 0, width: 570, height: 488), [
            (0, .white.opacity((0.2 + 0.06 * breath) * rise)), (1, .white.opacity(0)),
        ])

        var sign = Path()
        for d in RiskGroundField.sign where d.y + up <= RiskGroundField.horizon - 6 { dot(d.x, d.y + up, d.r, &sign) }
        var lifted = g
        lifted.opacity = rise
        lifted.fill(sign, with: .color(.white))
        if RiskGroundField.pointY + up < RiskGroundField.horizon - 20 {
            var point = Path()
            dot(RiskGroundField.signX, RiskGroundField.pointY + up, 13, &point)
            lifted.fill(point, with: .color(Theme.accent))
        }

        let cut = week.cut
        var done = Path(), open = Path()
        var id = 0.0
        for z in 0..<15 {
            let p = Double(z) / 14
            let q = p * p * 0.75 + p * 0.25
            let level = RiskMath.lerp(314, 478, q) - RiskMath.lerp(8, 0, q)
            let step = RiskMath.lerp(9, 17, q)
            let size = RiskMath.lerp(1.6, 3.9, q)
            let swell = RiskMath.lerp(12, 15, q) * 2.1
            let stretch = RiskMath.lerp(150, 230, q)
            let e = still ? 1 : RiskMath.easeOut((time - 0.05 - p * 0.5) / 0.6)
            let fadeFrom = RiskMath.lerp(600, 250, p), fadeTo = RiskMath.lerp(760, 520, p)
            let edge = cut + (z % 2 == 1 ? 2 : -2)
            var x = 500 - (500 / step).rounded(.up) * step + (z % 2 == 1 ? step / 2 : 0)
            while x <= 1000 {
                defer { x += step }
                id += 1
                var r = size * RiskMath.smooth(fadeFrom, fadeTo, x) * e
                if r < 0.3 { continue }
                let wave = RiskMath.fbm(x / stretch + Double(z) * 0.21 + time * 0.035, octaves: 3)
                var y = level - swell * wave + (1 - e) * 26
                if x < edge {
                    if y < 484 { dot(x, y, r, &done) }
                    continue
                }
                r *= 0.72
                var fallX = x
                if !still, time > 1.4 {
                    let period = 3.2 + RiskMath.hash(id) * 3
                    let phase: Double = (time - 1.4 + RiskMath.hash(id * 1.9) * period).truncatingRemainder(dividingBy: period)
                    let u: Double = phase / period
                    let v = RiskMath.clamp((u - 0.45) / 0.55)
                    y += v * v * 120 * (0.4 + p)
                    fallX += (RiskMath.hash(id * 3.3) - 0.5) * 26 * v
                    r *= 1 - v
                }
                if r >= 0.2, y <= 486 { dot(fallX, y, r, &open) }
            }
        }
        g.fill(done, with: .color(.white))
        g.fill(open, with: .color(.white.opacity(0.45)))
    }

    private static func dot(_ x: Double, _ y: Double, _ r: Double, _ path: inout Path) {
        path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
}
