//
//  MatrixSwarmPhotoStage.swift
//  GymLock · the home workout photo step, Matrix "swarm" stage
//
//  The swarm clock's 1600 dots rush into three dotted rings (the iris) while the light canvas fades
//  away over the host's dark, blurred camera. A banner drops in with the message. When it leaves the
//  rings open past the screen edges and the dots settle into a faint dotted rule-of-thirds grid that
//  stays over the live camera as the framing guide.
//
//  Pure function of `PhotoStepClock`: no timers, no withAnimation, no gestures. The only state is a
//  cache of the dot field (rebuilt when the size or the frozen clock text changes).
//
//  Approved prototype: docs/prototypes/home-workout-photo-step.html (look "ma").
//  UI-RULES §14 item 9 is this screen's approved exception.
//

import SwiftUI

// MARK: - Constants

private enum MSP {
    // Same dot field as MatrixSwarmLook.
    static let pitch: Double = 7.5
    static let np = 1600
    static let designW: Double = 390
    static let designSafeTop: Double = 54
    static let bigDot: Double = 2.6
    static let looseDot: Double = 1.5

    // The iris: three dotted rings around the screen centre.
    static let ringRadii: [Double] = [100, 124, 148]
    static let ringSpacing: Double = 9
    static let ringTwist: Double = 0.35
    static let breatheAmplitude: Double = 2
    static let breathePeriod: Double = 3

    // Art beat.
    static let canvasFade: Double = 0.5
    static let travel: Double = 0.65
    static let maxDelay: Double = 0.25
    static let colourSpan: Double = 0.9

    // Grid.
    static let gridStep: Double = 12
    static let gridAlpha: Double = 0.16

    // Banner.
    static let bannerIn: Double = 0.35
    static let bannerOut: Double = 0.35
    static let bannerRadius: CGFloat = 24
}

// MARK: - Easing

private func mspClamp(_ x: Double) -> Double { max(0, min(1, x)) }

private func mspEaseOut(_ p: Double) -> Double {
    let u = 1 - mspClamp(p)
    return 1 - u * u * u
}

private func mspEaseInOut(_ p: Double) -> Double {
    let q = mspClamp(p)
    if q < 0.5 { return 4 * q * q * q }
    let u = -2 * q + 2
    return 1 - u * u * u / 2
}

// MARK: - 5x7 font (same glyphs as MatrixSwarmLook)

private enum MSPFont {
    static let rows: [Character: [String]] = [
        "0": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".###."]
    ]
    static let on: [Character: [[Bool]]] = rows.mapValues { $0.map { $0.map { $0 == "#" } } }
}

// MARK: - The dot field (cache)

@MainActor
private final class MSPField {
    let n = MSP.np
    var key = ""

    /// Start position of each dot (the frozen swarm clock), and whether it belongs to a digit.
    var sx: [Double] = [], sy: [Double] = []
    var isClock: [Bool] = []
    var ph1: [Double] = [], ph2: [Double] = []
    /// Per-dot launch delay in seconds (0...maxDelay).
    var delay: [Double] = []
    /// Each dot's ring: radius and unit direction (spare dots share a point with their neighbours).
    var ringR: [Double] = [], cosA: [Double] = [], sinA: [Double] = []

    /// The dim dot field of the light canvas (fades with the canvas).
    var dimGrid = Path()

    /// The rule-of-thirds grid points, and where each flies in from (off screen, along its bearing).
    var grid: [CGPoint] = []
    var gridStart: [CGPoint] = []

    func ensure(size: CGSize, workoutSize: CGSize, safeTop: CGFloat, elapsed: Double) {
        let text = HomeWorkoutClock.format(min(max(0, elapsed), 99 * 60 + 59))
        let k = "\(Int(size.width * 10))x\(Int(size.height * 10))|\(Int(workoutSize.width * 10))x\(Int(workoutSize.height * 10))|\(Int(safeTop * 10))|\(text)"
        if k == key { return }
        key = k
        build(size: size, workoutSize: workoutSize, safeTop: safeTop, text: text)
    }

    private func build(size: CGSize, workoutSize: CGSize, safeTop: CGFloat, text: String) {
        let cw = Double(size.width), ch = Double(size.height)
        let ww = workoutSize.width > 0 ? Double(workoutSize.width) : cw
        let wh = workoutSize.height > 0 ? Double(workoutSize.height) : ch
        let pitch = MSP.pitch

        // Same layout maths as MatrixSwarmLook (MSWLayout): centred 390 pt design, shifted by the safe top.
        let ox = (ww - MSP.designW) / 2
        let dy = safeTop > 20 ? Double(safeTop) - MSP.designSafeTop : 0
        func px(_ c: Int) -> Double { (Double(c) + 0.5) * pitch }
        let cMin = Int((-ox / pitch - 0.5).rounded(.up))
        let cMax = max(cMin, Int(((ww - ox) / pitch - 0.5).rounded(.down)))
        let rMin = Int((-dy / pitch - 0.5).rounded(.up))
        let rMax = max(rMin, Int(((wh - dy) / pitch - 0.5).rounded(.down)))

        // Seeded, so the same screen always gets the same swarm.
        var seed: UInt64 = 7
        func rnd() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / 9007199254740992.0
        }

        // The clock digit cells (setup of the running clock: kx 2, ky 4, row 20).
        var cells: [(c: Int, r: Int)] = []
        func glyph(_ chr: Character, kx: Int, ky: Int, c0: Int, r0: Int) {
            guard let gl = MSPFont.on[chr] else { return }
            for r in 0..<7 {
                for q in 0..<5 where gl[r][q] {
                    for a in 0..<kx {
                        for b in 0..<ky {
                            cells.append((c: c0 + q * kx + a, r: r0 + r * ky + b))
                        }
                    }
                }
            }
        }
        let chars = Array(text)
        if chars.count == 5 {
            let c0 = [2, 13, 29, 40]
            let ds = [chars[0], chars[1], chars[3], chars[4]]
            for i in 0..<4 { glyph(ds[i], kx: 2, ky: 4, c0: c0[i], r0: 20) }
            for r in [2, 4] {
                for a in 0..<2 {
                    for b in 0..<4 {
                        cells.append((c: 25 + a, r: 20 + r * 4 + b))
                    }
                }
            }
        }

        let np = n
        let m = min(cells.count, np)
        sx = [Double](repeating: 0, count: np)
        sy = [Double](repeating: 0, count: np)
        isClock = [Bool](repeating: false, count: np)
        ph1 = [Double](repeating: 0, count: np)
        ph2 = [Double](repeating: 0, count: np)
        delay = [Double](repeating: 0, count: np)
        ringR = [Double](repeating: 0, count: np)
        cosA = [Double](repeating: 1, count: np)
        sinA = [Double](repeating: 0, count: np)

        for i in 0..<m {
            sx[i] = ox + px(cells[i].c)
            sy[i] = dy + px(cells[i].r)
            isClock[i] = true
        }
        for i in m..<np {
            let c = min(cMax, cMin + Int(rnd() * Double(cMax - cMin + 1)))
            let r = min(rMax, rMin + Int(rnd() * Double(rMax - rMin + 1)))
            sx[i] = ox + px(c)
            sy[i] = dy + px(r)
        }
        for i in 0..<np {
            ph1[i] = rnd() * 6.28
            ph2[i] = rnd() * 6.28
            delay[i] = rnd() * MSP.maxDelay
        }

        // The ring points (prototype ringCells): dots every ~9 pt, each ring twisted a little.
        var rr: [Double] = [], aa: [Double] = []
        for (i, r) in MSP.ringRadii.enumerated() {
            let count = max(1, Int((2 * Double.pi * r / MSP.ringSpacing).rounded()))
            for q in 0..<count {
                rr.append(r)
                aa.append(Double(q) / Double(count) * 2 * Double.pi + Double(i) * MSP.ringTwist)
            }
        }
        let pc = rr.count
        let ringOrder = (0..<pc).sorted { atan2(sin(aa[$0]), cos(aa[$0])) < atan2(sin(aa[$1]), cos(aa[$1])) }

        // Deal dots to ring points by bearing around the centre: dots that start on the same side land
        // on the same side, and the spare dots stack on neighbouring points.
        let cx = cw / 2, cy = ch / 2
        let dotOrder = (0..<np).sorted { atan2(sy[$0] - cy, sx[$0] - cx) < atan2(sy[$1] - cy, sx[$1] - cx) }
        for (rank, i) in dotOrder.enumerated() {
            let p = ringOrder[min(pc - 1, rank * pc / np)]
            ringR[i] = rr[p]
            cosA[i] = cos(aa[p])
            sinA[i] = sin(aa[p])
        }

        // The dim field of the light canvas.
        var dim = Path()
        for r in rMin...rMax {
            for c in cMin...cMax {
                let X = ox + px(c), Y = dy + px(r)
                dim.addEllipse(in: CGRect(x: X - 1.2, y: Y - 1.2, width: 2.4, height: 2.4))
            }
        }
        dimGrid = dim

        // The dotted rule-of-thirds grid.
        var pts: [CGPoint] = []
        let step = MSP.gridStep
        for gx in [cw / 3, 2 * cw / 3] {
            var y = 4.0
            while y < ch { pts.append(CGPoint(x: gx, y: y)); y += step }
        }
        for gy in [ch / 3, 2 * ch / 3] {
            var x = 4.0
            while x < cw { pts.append(CGPoint(x: x, y: gy)); x += step }
        }
        grid = pts
        let far = (cw * cw + ch * ch).squareRoot() * 0.6 + 60
        gridStart = pts.map { p in
            let dx = Double(p.x) - cx, dyy = Double(p.y) - cy
            let d = max(0.001, (dx * dx + dyy * dyy).squareRoot())
            return CGPoint(x: cx + dx / d * far, y: cy + dyy / d * far)
        }
    }
}

// MARK: - The stage

struct MatrixSwarmPhotoStage: View {
    let clock: PhotoStepClock
    let message: PhotoStepMessage
    /// The frozen workout frame (phase .running, elapsed >= 20 min), for the opening scene.
    let workout: HomeWorkoutFrame

    @State private var field = MSPField()

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { ctx, size in
                render(&ctx, size: size)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if let b = bannerState {
                banner
                    .padding(.horizontal, 12)
                    .padding(.top, clock.safeTop + 8)
                    .offset(y: b.y)
                    .opacity(b.opacity)
            }
        }
        .frame(width: clock.size.width, height: clock.size.height, alignment: .top)
        .ignoresSafeArea()
    }

    // MARK: banner

    private var bannerState: (y: CGFloat, opacity: Double)? {
        let age = clock.age
        let away = clock.safeTop + 8 + 160
        switch clock.beat {
        case .message:
            if clock.reduceMotion {
                return (0, mspEaseOut(age / PhotoStepTiming.artReduceMotion))
            }
            let p = mspEaseOut(age / MSP.bannerIn)
            return (-away * CGFloat(1 - p), 1)
        case .opening:
            if clock.reduceMotion {
                let p = mspEaseInOut(age / PhotoStepTiming.openingReduceMotion)
                if p >= 1 { return nil }
                return (y: 0, opacity: 1 - p)
            }
            let q = mspClamp(age / MSP.bannerOut)
            if q >= 1 { return nil }
            return (y: -away * CGFloat(mspEaseInOut(q)), opacity: 1)
        case .art, .live:
            return nil
        }
    }

    private var banner: some View {
        let shape = RoundedRectangle(cornerRadius: MSP.bannerRadius, style: .continuous)
        let progress = CGFloat(mspClamp(clock.messageProgress))
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.surfaceMuted)
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(message.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(message.body)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 14)
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .background(Theme.surface)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { geo in
                Rectangle()
                    .fill(Theme.ink)
                    .frame(width: geo.size.width * progress, height: 2)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Theme.border, lineWidth: 1) }
        .shadow(color: Color.black.opacity(0.05), radius: 18, x: 0, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message.title + " " + message.body)
    }

    // MARK: drawing

    private func render(_ ctx: inout GraphicsContext, size: CGSize) {
        field.ensure(size: size, workoutSize: workout.size, safeTop: workout.safeTop, elapsed: workout.elapsed)
        switch clock.beat {
        case .art: drawArt(&ctx, size: size)
        case .message: drawMessage(&ctx, size: size)
        case .opening: drawOpening(&ctx, size: size)
        case .live: drawGrid(&ctx, points: field.grid, alpha: MSP.gridAlpha)
        }
    }

    /// The light canvas and its dim dot field, at `alpha`.
    private func drawCanvas(_ ctx: inout GraphicsContext, size: CGSize, alpha: Double) {
        guard alpha > 0.003 else { return }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.canvas.opacity(alpha)))
        ctx.fill(field.dimGrid, with: .color(Theme.ink.opacity(0.07 * alpha)))
    }

    private func drawArt(_ ctx: inout GraphicsContext, size: CGSize) {
        let f = field
        let age = clock.age
        let cx = Double(size.width) / 2, cy = Double(size.height) / 2

        if clock.reduceMotion {
            // Cross-fade: the clock dots go, the ring dots appear in place.
            let p = mspEaseInOut(age / PhotoStepTiming.artReduceMotion)
            drawCanvas(&ctx, size: size, alpha: 1 - p)
            var a = Path(), b = Path()
            for i in 0..<f.n {
                let r = f.isClock[i] ? MSP.bigDot : MSP.looseDot
                let rect = CGRect(x: f.sx[i] - r, y: f.sy[i] - r, width: r * 2, height: r * 2)
                if f.isClock[i] { a.addEllipse(in: rect) } else { b.addEllipse(in: rect) }
            }
            ctx.fill(a, with: .color(Theme.ink.opacity(1 - p)))
            ctx.fill(b, with: .color(Theme.ink.opacity(0.11 * (1 - p))))
            drawRings(&ctx, cx: cx, cy: cy, add: 0, alpha: p)
            return
        }

        drawCanvas(&ctx, size: size, alpha: 1 - mspEaseOut(age / MSP.canvasFade))

        let now = clock.now
        let pg = mspEaseOut(age / MSP.colourSpan)
        var digits = Path(), loose = Path()
        for i in 0..<f.n {
            let t = mspEaseOut((age - f.delay[i]) / MSP.travel)
            var x0 = f.sx[i], y0 = f.sy[i]
            if !f.isClock[i] {
                // the swarm's idle drift, handed over as the dot leaves
                let w = 1 - t
                x0 += sin(now * 0.7 + f.ph1[i]) * 3 * w
                y0 += cos(now * 0.6 + f.ph2[i]) * 3 * w
            }
            let tx = cx + f.ringR[i] * f.cosA[i]
            let ty = cy + f.ringR[i] * f.sinA[i]
            let x = x0 + (tx - x0) * t
            let y = y0 + (ty - y0) * t
            if f.isClock[i] {
                digits.addEllipse(in: CGRect(x: x - MSP.bigDot, y: y - MSP.bigDot, width: MSP.bigDot * 2, height: MSP.bigDot * 2))
            } else {
                let r = MSP.looseDot + (MSP.bigDot - MSP.looseDot) * t
                loose.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
        // ink (0.102) to white
        let g = 0.102 + (1 - 0.102) * pg
        ctx.fill(digits, with: .color(Color(.sRGB, white: g, opacity: 1)))
        ctx.fill(loose, with: .color(Color(.sRGB, white: g, opacity: 0.11 + 0.89 * pg)))
    }

    /// Radius offset of the slow breathe (±2 pt, 3 s period), eased in by `amp` (0...1).
    private func breathe(_ amp: Double) -> Double {
        if clock.reduceMotion { return 0 }
        return MSP.breatheAmplitude * amp * sin(2 * Double.pi * clock.now / MSP.breathePeriod)
    }

    private func drawMessage(_ ctx: inout GraphicsContext, size: CGSize) {
        let amp = mspClamp(clock.age / 0.6)
        drawRings(&ctx, cx: Double(size.width) / 2, cy: Double(size.height) / 2, add: breathe(amp), alpha: 1)
    }

    private func drawOpening(_ ctx: inout GraphicsContext, size: CGSize) {
        let f = field
        if clock.reduceMotion {
            let p = mspEaseInOut(clock.progress(PhotoStepTiming.openingReduceMotion))
            drawRings(&ctx, cx: Double(size.width) / 2, cy: Double(size.height) / 2, add: 0, alpha: 1 - p)
            drawGrid(&ctx, points: f.grid, alpha: MSP.gridAlpha * p)
            return
        }

        let p = clock.progress(PhotoStepTiming.opening)
        let w = Double(size.width), h = Double(size.height)
        let diag = (w * w + h * h).squareRoot()

        // the rings expand past the screen edges
        let e = mspEaseInOut(p / 0.7)
        if e < 1 {
            let amp = max(0, 1 - clock.age / 0.15)
            drawRings(&ctx, cx: w / 2, cy: h / 2, add: breathe(amp) + e * diag, alpha: 1)
        }

        // the dots come back in from beyond the edges and settle into the grid, fading to 16%
        let q = mspClamp((p - 0.35) / 0.65)
        if q > 0 {
            let t = mspEaseOut(q)
            var path = Path()
            for i in 0..<f.grid.count {
                let a = f.gridStart[i], b = f.grid[i]
                let x = Double(a.x) + Double(b.x - a.x) * t
                let y = Double(a.y) + Double(b.y - a.y) * t
                path.addEllipse(in: CGRect(x: x - MSP.bigDot, y: y - MSP.bigDot, width: MSP.bigDot * 2, height: MSP.bigDot * 2))
            }
            ctx.fill(path, with: .color(Color.white.opacity(MSP.gridAlpha * t)))
        }
    }

    /// All 1600 dots on the three rings, white, one fill.
    private func drawRings(_ ctx: inout GraphicsContext, cx: Double, cy: Double, add: Double, alpha: Double) {
        guard alpha > 0.003 else { return }
        let f = field
        var path = Path()
        let r = MSP.bigDot
        for i in 0..<f.n {
            let rad = f.ringR[i] + add
            let x = cx + rad * f.cosA[i]
            let y = cy + rad * f.sinA[i]
            path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        ctx.fill(path, with: .color(Color.white.opacity(alpha)))
    }

    /// The dotted rule-of-thirds grid at its resting place, white at `alpha`.
    private func drawGrid(_ ctx: inout GraphicsContext, points: [CGPoint], alpha: Double) {
        guard alpha > 0.003 else { return }
        var path = Path()
        let r = MSP.bigDot
        for p in points {
            path.addEllipse(in: CGRect(x: Double(p.x) - r, y: Double(p.y) - r, width: r * 2, height: r * 2))
        }
        ctx.fill(path, with: .color(Color.white.opacity(alpha)))
    }
}
