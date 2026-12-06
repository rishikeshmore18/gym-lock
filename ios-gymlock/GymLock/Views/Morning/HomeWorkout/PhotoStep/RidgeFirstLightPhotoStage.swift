//
//  RidgeFirstLightPhotoStage.swift
//  GymLock · the home workout photo step, Ridge style ("first light")
//
//  The sky dims into the camera and the coral sun drops into the shutter, then a centred message
//  sits under a hazard symbol. A pure function of `PhotoStepClock`: no timers, no @State clocks.
//
//  Start scene: the workout screen at its frozen frame (elapsed >= 20:00), drawn here without the
//  sun, so the sun can travel on its own. The drawing is copied privately from RidgeSunriseLook
//  (which draws its sun inside the scene and so cannot be reused).
//
//  Approved prototype: docs/prototypes/home-workout-photo-step.html (ridge, first light)
//

import SwiftUI

struct RidgeFirstLightPhotoStage: View {
    let clock: PhotoStepClock
    let message: PhotoStepMessage
    /// The frozen workout frame (phase .running, elapsed >= 20 min), for the opening scene.
    let workout: HomeWorkoutFrame

    @State private var world: CGImage?

    var body: some View {
        switch clock.beat {
        case .live:
            Color.clear
        case .art:
            art
        case .message, .opening:
            ZStack(alignment: .topLeading) {
                PhotoShutterGlyph()
                    .position(clock.shutterCenter)
                messageBlock
            }
            .frame(width: clock.size.width, height: clock.size.height, alignment: .topLeading)
        }
    }

    // MARK: - Art beat

    private var art: some View {
        let rm = clock.reduceMotion
        let a = clock.age
        let sky = skySunCenter
        let sunD: CGFloat = 52
        let disc = PhotoShutterMetrics.disc
        let target = clock.shutterCenter

        // Scene opacity: 1 to 0 over 0.5 s, ease-out (rm: over the whole 0.25 s cross-fade).
        let sceneAlpha = rm ? 1 - rflClamp(a / PhotoStepTiming.artReduceMotion)
                            : 1 - rflEaseOut(rflClamp(a / 0.5))

        return ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                RFLDraw.scene(&ctx, frame: workout, world: world)
            }
            .frame(width: workout.size.width, height: workout.size.height)
            .opacity(sceneAlpha)
            .accessibilityHidden(true)

            if rm {
                // Plain cross-fade: the sun fades out where it is, the shutter fades in.
                let k = rflClamp(a / PhotoStepTiming.artReduceMotion)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: sunD, height: sunD)
                    .position(sky)
                    .opacity(1 - k)
                PhotoShutterGlyph()
                    .position(target)
                    .opacity(k)
            } else {
                let travelStart = 0.15
                let travelDur = 0.7
                let landed = travelStart + travelDur
                if a < landed {
                    let q = rflSettle((a - travelStart) / travelDur)
                    let cx = rflLerp(sky.x, target.x, q)
                    let cy = rflLerp(sky.y, target.y, q)
                    let d = rflLerp(sunD, disc, q)
                    let white = rflClamp((a - 0.45) / 0.3)
                    ZStack {
                        Circle().fill(Theme.accent)
                        Circle().fill(Color.white).opacity(white)
                    }
                    .frame(width: disc, height: disc)
                    .scaleEffect(d / disc)
                    .position(x: cx, y: cy)
                } else {
                    let ring = rflEaseOut(rflClamp((a - landed) / 0.25))
                    PhotoShutterGlyph(ringProgress: ring)
                        .position(target)
                }
            }
        }
        .frame(width: clock.size.width, height: clock.size.height, alignment: .topLeading)
        .task { await loadWorld() }
    }

    /// Where the look's sun sits once elapsed >= 20:00 (apex x, 64.5 pt above the peak tip).
    private var skySunCenter: CGPoint {
        let fit = HomeWorkoutRidge.Fit(size: workout.size)
        let apex = fit.point(HomeWorkoutRidge.apex)
        return CGPoint(x: apex.x, y: apex.y - 64.5)
    }

    private func loadWorld() async {
        if world != nil { return }
        let cg = await Task.detached(priority: .userInitiated) { RidgeAssets.shared.image(.worldDawn) }.value
        world = cg
    }

    // MARK: - Message

    private var messageBlock: some View {
        let rm = clock.reduceMotion
        var alpha = 1.0
        var dy: CGFloat = 0
        if clock.beat == .message {
            let k = rflEaseOut(rflClamp(clock.age / 0.35))
            alpha = k
            dy = rm ? 0 : CGFloat(10 * (1 - k))
        } else {
            let dur = PhotoStepTiming.openingDuration(reduceMotion: rm)
            let k = rflEaseOut(rflClamp(clock.age / dur))
            alpha = 1 - k
            dy = rm ? 0 : CGFloat(-12 * k)
        }
        let fill = max(0.0001, rflClamp(clock.messageProgress))

        return VStack(spacing: 0) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Color.white)
                .accessibilityHidden(true)
            Text(message.title)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.top, 14)
            Text(message.body)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .padding(.top, 8)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(Color.white.opacity(0.55))
                    .scaleEffect(x: fill, y: 1, anchor: .leading)
            }
            .frame(width: 120, height: 2)
            .padding(.top, 18)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.pageMargin)
        .padding(.top, clock.safeTop + 108)
        .frame(width: clock.size.width, alignment: .top)
        .opacity(alpha)
        .offset(y: dy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message.title + " " + message.body)
    }
}

// MARK: - Maths

private func rflClamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { max(lo, min(hi, x)) }
private func rflLerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func rflLerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }
private func rflEaseOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }

/// cubic-bezier(.22, .9, .24, 1), the app's settle curve (UI-RULES), solved by bisection.
private func rflSettle(_ x: Double) -> Double {
    let x = rflClamp(x)
    func bez(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
    var lo = 0.0, hi = 1.0
    for _ in 0..<24 {
        let mid = (lo + hi) / 2
        if bez(mid, 0.22, 0.24) < x { lo = mid } else { hi = mid }
    }
    return bez((lo + hi) / 2, 0.9, 1)
}

private let rflNight = Color(red: 5 / 255, green: 8 / 255, blue: 22 / 255)
private let rflWarm = Color(red: 255 / 255, green: 236 / 255, blue: 214 / 255)
private let rflWarmHi = Color(red: 255 / 255, green: 240 / 255, blue: 222 / 255)

// MARK: - Scene (the look at elapsed >= 20:00, minus the sun)

private enum RFLDraw {
    static func scene(_ ctx: inout GraphicsContext, frame f: HomeWorkoutFrame, world: CGImage?) {
        let size = f.size
        let full = CGRect(origin: .zero, size: size)
        let rm = f.reduceMotion
        let t = max(0, f.elapsed)

        let fit = HomeWorkoutRidge.Fit(size: size)
        let apex = fit.point(HomeWorkoutRidge.apex)

        // World. At 20:00 the night overlay is fully lifted (p = 1), so it is not drawn.
        ctx.fill(Path(full), with: .color(Theme.logoBackdrop))
        if let world {
            let img = ctx.resolve(Image(decorative: world, scale: 1).interpolation(.medium))
            let r = CGRect(x: fit.ox, y: fit.oy,
                           width: HomeWorkoutRidge.worldW * fit.k, height: HomeWorkoutRidge.worldH * fit.k)
            ctx.draw(img, in: r)
        }

        // The look's anchors at p = 1: sun at apex - 64.5, clock baseline at apex - 250.5.
        let sun = CGPoint(x: apex.x, y: apex.y - 64.5)
        let cb0 = Double(apex.y) - 250.5
        let dt3 = t >= 1200 ? t - 1200 : -1
        let spurt = HomeWorkoutClock.spurt(t)

        ctx.drawLayer { s in
            if HomeWorkoutRidge.skyline.count == 91 {
                let xf = CGAffineTransform(translationX: fit.ox, y: fit.oy).scaledBy(x: fit.k, y: fit.k)
                s.clip(to: HomeWorkoutRidge.skyPath().applying(xf))
            }
            glow(&s, size: size, sun: sun, spurt: spurt, dt3: dt3, rm: rm)
            halo(&s, size: size, sun: sun)
            if dt3 >= 0 && dt3 < 1.5 { rays(&s, size: size, sun: sun, dt3: dt3, rm: rm) }
            clock(&s, str: HomeWorkoutClock.format(t), cx: size.width / 2, baseline: cb0,
                  alpha: rm ? 1 : 0.97)
        }

        // Soft shade under the buttons
        let shadeTop = size.height - 244
        ctx.fill(Path(CGRect(x: 0, y: shadeTop, width: size.width, height: size.height - shadeTop)),
                 with: .linearGradient(Gradient(colors: [rflNight.opacity(0), rflNight.opacity(0.6)]),
                                       startPoint: CGPoint(x: 0, y: shadeTop),
                                       endPoint: CGPoint(x: 0, y: size.height)))

        // Label and beat, as the look draws them at rest
        let top = (cb0 + 16).rounded()
        label(&ctx, text: HomeWorkoutClock.label(t), top: top, width: size.width)
        if let b = f.beat { beat(&ctx, b: b, top: top + 44, width: size.width, rm: rm) }
    }

    static func glow(_ s: inout GraphicsContext, size: CGSize, sun: CGPoint, spurt: Double, dt3: Double, rm: Bool) {
        var r = 300 + spurt * 70
        if dt3 >= 0 && dt3 < 1.5 && !rm { r += 90 * sin(Double.pi * rflClamp(dt3 / 1.5)) }
        let grad = Gradient(stops: [
            .init(color: rflWarm.opacity(0.55), location: 0),
            .init(color: rflWarm.opacity(0.2), location: 0.3),
            .init(color: Theme.accent.opacity(0.09), location: 0.6),
            .init(color: Theme.accent.opacity(0), location: 1),
        ])
        s.fill(Path(CGRect(origin: .zero, size: size)),
               with: .radialGradient(grad, center: sun, startRadius: 0, endRadius: r))
    }

    static func halo(_ s: inout GraphicsContext, size: CGSize, sun: CGPoint) {
        let grad = Gradient(colors: [rflWarmHi.opacity(0.2), rflWarmHi.opacity(0)])
        s.fill(Path(CGRect(origin: .zero, size: size)),
               with: .radialGradient(grad, center: sun, startRadius: 10, endRadius: 230))
    }

    static func rays(_ s: inout GraphicsContext, size: CGSize, sun: CGPoint, dt3: Double, rm: Bool) {
        let env = 0.2 * sin(Double.pi * rflClamp(dt3 / 1.5)) * (rm ? 0.6 : 1)
        let shading = GraphicsContext.Shading.radialGradient(
            Gradient(colors: [rflWarmHi.opacity(env), rflWarmHi.opacity(0)]),
            center: sun, startRadius: 20, endRadius: 460)
        for i in 0..<12 {
            let ang = -Double.pi * (0.04 + 0.92 * Double(i) / 11)
            let w = 0.06 + Double(i % 2) * 0.03
            var path = Path()
            path.move(to: sun)
            path.addLine(to: CGPoint(x: sun.x + cos(ang - w) * 480, y: sun.y + sin(ang - w) * 480))
            path.addLine(to: CGPoint(x: sun.x + cos(ang + w) * 480, y: sun.y + sin(ang + w) * 480))
            path.closeSubpath()
            s.fill(path, with: shading)
        }
    }

    static func clock(_ s: inout GraphicsContext, str: String, cx: CGFloat, baseline: Double, alpha: Double) {
        func resolved(_ ch: String, _ fs: CGFloat) -> GraphicsContext.ResolvedText {
            s.resolve(Text(ch).font(.system(size: fs, weight: .heavy)).monospacedDigit())
        }
        let probe = CGSize(width: 1000, height: 1000)
        var fs: CGFloat = 124
        var dw = resolved("0", fs).measure(in: probe).width
        var cw = resolved(":", fs).measure(in: probe).width * 0.9
        let tot = 4 * dw + cw
        if tot > 330 {
            fs = fs * 330 / tot
            dw = resolved("0", fs).measure(in: probe).width
            cw = resolved(":", fs).measure(in: probe).width * 0.9
        }
        var total: CGFloat = 0
        for ch in str { total += ch == ":" ? cw : dw }
        var x = cx - total / 2
        for ch in str {
            let w = ch == ":" ? cw : dw
            var r = resolved(String(ch), fs)
            r.shading = .color(.white.opacity(alpha))
            let base = r.firstBaseline(in: probe)
            s.draw(r, at: CGPoint(x: x + w / 2, y: baseline - Double(base)), anchor: .top)
            x += w
        }
    }

    static func label(_ c: inout GraphicsContext, text: String, top: Double, width: CGFloat) {
        var r = c.resolve(Text(text).font(.system(size: 22, weight: .semibold)).tracking(-0.22))
        r.shading = .color(.white.opacity(0.64))
        c.draw(r, at: CGPoint(x: width / 2, y: top + 15), anchor: .center)
    }

    static func beat(_ s: inout GraphicsContext, b: HomeWorkoutClock.Beat, top: Double, width: CGFloat, rm: Bool) {
        let soft = b.checkpointIndex == nil
        let dur = soft ? 1.2 : 1.6
        let hold = soft ? 0.75 : 0.8
        if b.age >= dur { return }
        let inEnd = 0.55 / dur
        let k = b.age / dur
        var alpha: Double
        var scale = 1.0
        if rm {
            if k < 0.25 { alpha = k / 0.25 } else if k < hold { alpha = 1 } else { alpha = 1 - (k - hold) / (1 - hold) }
        } else if k < inEnd {
            let q = rflSettle(k / inEnd)
            alpha = q
            scale = 1.3 - 0.3 * q
        } else if k < hold {
            alpha = 1
        } else {
            alpha = 1 - (k - hold) / (1 - hold)
        }
        if alpha <= 0.002 { return }

        var fs: CGFloat = soft ? 28 : 56
        func make(_ size: CGFloat) -> Text {
            Text(b.text).font(.system(size: size, weight: .heavy)).tracking(-0.04 * size)
        }
        let probe = CGSize(width: 2000, height: 200)
        let w0 = s.resolve(make(fs)).measure(in: probe).width
        if w0 > 334 { fs = fs * 334 / w0 }
        var r = s.resolve(make(fs))
        r.shading = .color(.white.opacity(0.96 * alpha))

        var c = s
        c.translateBy(x: width / 2, y: top + Double(fs) / 2)
        c.scaleBy(x: scale, y: scale)
        c.draw(r, at: .zero, anchor: .center)
    }
}
