import SwiftUI
import UIKit

/// One object, three beats: drag the moon to morning, then yourself to the gym.
struct OBDemoPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var model = OBDemoModel()
    @GestureState private var isTouching = false

    var body: some View {
        ZStack {
            sky
            OBPageBody {
                clock
                OBSay(text: model.headline, style: OBTextStyle(size: 3.25, maxLines: 2), height: 7.1)
                    .obItem(1)
                steps
                    .padding(.top, m.r(1.5))
                    .obItem(2)
                Spacer(minLength: 0)
                bigLock
                appRow
                    .padding(.top, m.r(1.5))
                hintLine
                    .padding(.top, m.r(1.5))
                Spacer(minLength: 0)
                map
                    .obItem(3)
                    .padding(.horizontal, -m.r(0.7))
                    .padding(.bottom, m.r(1.4))
            }
        }
        .onAppear { model.start(flow: flow, calm: calm) }
        .onDisappear { model.stop() }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { model.stop() }
        }
        .onChange(of: model.headline) { _, _ in announce() }
        .task {
            await flow.coach(
                "moon", after: 1.3, every: 1.1,
                isWanted: { model.isNudgeWanted && flow.page == .demo },
                move: { _ in model.nudge() }
            )
        }
        // The street is a new place and a new thing to move, so it is shown too.
        .task(id: model.phase == .street) {
            guard model.phase == .street else { return }
            await flow.coach(
                "you", after: 0.7, every: 1.5,
                isWanted: { model.isStreetNudgeWanted && flow.page == .demo },
                move: { _ in model.nudgeStreet() }
            )
        }
    }

    private func announce() {
        guard !layer.isLeaving else { return }
        let text = "\(model.headline) \(model.hint)".replacingOccurrences(of: "\n", with: " ")
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    // MARK: Sky

    /// Morning light from below.
    private var sky: some View {
        let night = min(max(model.a.value, 0), 1)
        let day = min(max(model.m.value, 0), 1)
        let tick = min(max(model.n.value, 0), 1)
        let strength = min(max((night - 0.45) * 1.8, 0), 1) * (1 - day) + tick * 0.8
        let glow = EllipticalGradient(
            stops: [
                Gradient.Stop(color: .white.opacity(0.2), location: 0),
                Gradient.Stop(color: .white.opacity(0), location: 0.7),
            ],
            center: .center,
            startRadiusFraction: 0,
            endRadiusFraction: 0.5
        )
        return Color.clear
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(glow)
                    .frame(width: m.size.width * 2.4, height: m.size.height * 1.24)
                    .offset(y: m.size.height * 0.62)
            }
            .clipped()
            .opacity(min(max(strength, 0), 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(OBLeave(layer: layer))
    }

    // MARK: Words

    private var clock: some View {
        Text(model.clockLine)
            .font(.ob(m.r(1.6), 400))
            .monospacedDigit()
            .foregroundStyle(tone.secondary)
            .lineLimit(1)
            .opacity(model.clockFade.value)
            .frame(height: m.r(2.2))
            .padding(.bottom, m.r(0.8))
            .obItem(0)
            .obAnchor(.hang)
    }

    private var steps: some View {
        HStack(alignment: .top, spacing: m.r(0.8)) {
            step(0, "Sleep on time", model.a.value)
            step(1, "Reach the gym", model.b.value)
            step(2, "Apps unlock", model.c.value)
        }
    }

    private func step(_ index: Int, _ title: String, _ progress: Double) -> some View {
        let done = model.isDone[index]
        return VStack(alignment: .leading, spacing: m.r(0.8)) {
            Rectangle()
                .fill(Color.white.opacity(0.17))
                .overlay {
                    Rectangle()
                        .fill(Color.white)
                        .scaleEffect(x: CGFloat(min(max(progress, 0), 1)), y: 1, anchor: .leading)
                }
                .frame(height: m.r(0.4))
                .clipShape(Capsule())
            Text(title)
                .font(.ob(m.r(1.35), done ? 650 : 550))
                .foregroundStyle(Color.white.opacity(done ? 1 : 0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .animation(.easeOut(duration: 0.3), value: done)
                .scaleEffect(CGFloat(model.labelKicks[index].value), anchor: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(done ? "Done" : "Not yet")
    }

    private var hintLine: some View {
        OBSayLine(text: model.hint, size: 1.55)
            .padding(.horizontal, -m.r(1))
            .opacity(model.hintFade.value)
    }

    // MARK: Lock and apps

    private var bigLock: some View {
        ZStack {
            wave
            OBLockView(isOpen: !model.isShut, size: m.r(7.6), color: tone.text)
                .scaleEffect(CGFloat(model.lockKick.value))
        }
        .frame(width: m.r(7.6), height: m.r(7.6))
        .frame(maxWidth: .infinity)
    }

    private var wave: some View {
        let t = min(max(model.wave.value, 0), 1)
        return Circle()
            .strokeBorder(Color.white, lineWidth: m.r(0.22))
            .scaleEffect(CGFloat(0.3 + 4.9 * t))
            .opacity(t > 0 ? 0.55 * (1 - t) : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var appRow: some View {
        let picked = Array(flow.system.apps.prefix(4))
        return HStack(spacing: m.r(1.4)) {
            if picked.isEmpty {
                ForEach(Array(OBStandInApp.all.prefix(3).enumerated()), id: \.element.id) { index, app in
                    locked(OBStandInIcon(app: app, size: m.r(5.4)), index)
                }
            } else {
                ForEach(Array(picked.enumerated()), id: \.element.id) { index, app in
                    locked(OBAppIcon(app: app, size: m.r(5.4)), index)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: m.r(5.4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.isShut ? "Your apps are locked" : "Your apps are open")
    }

    private func locked(_ icon: some View, _ index: Int) -> some View {
        let shut = model.isShut
        let won = model.phase == .won
        let order = Double(index)
        let spring: Animation = .ob(
            won ? 0.38 : 0.36,
            shut ? 1 : (won ? 0.55 : 0.62),
            delay: won ? 0.09 + order * 0.07 : order * 0.055,
            calm: calm
        )
        return icon
            .scaleEffect(shut && !calm ? 0.94 : 1)
            .opacity(shut ? 0.26 : 1)
            .animation(spring, value: shut)
            .scaleEffect(CGFloat(model.iconKicks[min(index, 3)].value))
    }

    // MARK: Map

    private var map: some View {
        let width = m.column - m.r(3.8)
        let unit = max(width / 334, 0.01)
        return OBDemoMap(model: model)
            .frame(maxWidth: .infinity)
            .frame(height: unit * 178)
            .background(Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255))
            .clipShape(.rect(cornerRadius: m.r(2.4), style: .continuous))
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, state, _ in state = true }
                    .onChanged { value in
                        guard !layer.isLeaving else { return }
                        model.touch(CGPoint(x: value.location.x / unit, y: value.location.y / unit))
                    }
                    .onEnded { _ in model.lift() }
            )
            .onChange(of: isTouching) { _, isDown in
                if !isDown { model.lift() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mapLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.auto() }
    }

    private var mapLabel: String {
        switch model.phase {
        case .night: "Sleep until morning"
        case .slept, .street: "Arrive at the gym"
        case .won: "Mission verified. Apps unlocked."
        }
    }
}

// MARK: - The drawing

/// The night arc and the streets, in a 334 x 178 space.
private struct OBDemoMap: View {
    let model: OBDemoModel

    @Environment(OBFlow.self) private var flow

    var body: some View {
        let frame = OBDemoFrame(
            a: clamp(model.a.value),
            m: clamp(model.m.value),
            b: clamp(model.b.value),
            c: clamp(model.c.value),
            n: clamp(model.n.value),
            halo: model.halo.value,
            isGripped: model.isGripped,
            bed: OnboardingAnswers.clock(flow.answers.bed),
            wake: OnboardingAnswers.clock(flow.answers.wake),
            sleep: model.sleepText
        )
        Canvas { context, size in
            context.scaleBy(x: size.width / 334, y: size.width / 334)
            frame.draw(in: context)
        }
    }

    private func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// Everything on the map at one moment.
private struct OBDemoFrame {
    let a: Double
    let m: Double
    let b: Double
    let c: Double
    let n: Double
    let halo: Double
    let isGripped: Bool
    let bed: String
    let wake: String
    let sleep: String

    private static let grey = Color(red: 165 / 255, green: 165 / 255, blue: 170 / 255)
    private static let dashes = Color(red: 109 / 255, green: 109 / 255, blue: 114 / 255)
    private static let dark = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    private static let grid = OBSVGPath.path("M-10 42H344M-10 96H344M-10 150H344M62-10V188M136-10V188M212-10V188M286-10V188")
    private static let horizon = OBSVGPath.path("M0 128H334")
    private static let tick = OBSVGPath.path("M277 42.500l6.500 6.500 12-13")
    private static let ray = OBSVGPath.path("M0-20.500V-25")

    /// The same scatter every time, from the prototype's own generator.
    private static let stars: [(x: CGFloat, y: CGFloat, r: CGFloat, o: Double)] = {
        var seed = 7
        func next() -> Double {
            seed = seed * 16807 % 2_147_483_647
            return Double(seed) / 2_147_483_647
        }
        var list: [(x: CGFloat, y: CGFloat, r: CGFloat, o: Double)] = []
        for _ in 0..<44 {
            let x = CGFloat(next() * 334)
            let y = CGFloat(next() * 116 + 4)
            let r = CGFloat(0.5 + next() * 1.1)
            let o = 0.25 + next() * 0.6
            list.append((x, y, r, o))
        }
        return list
    }()

    func draw(in context: GraphicsContext) {
        nightScene(context)
        streetScene(context)
        you(context)
        check(context)
    }

    private func nightScene(_ context: GraphicsContext) {
        let opacity = 1 - clamp(m * 1.8)
        guard opacity > 0 else { return }
        var scene = context
        scene.opacity = opacity
        scene.drawLayer { layer in
            let starlight = 1 - clamp((a - 0.5) * 2)
            for star in Self.stars {
                layer.fill(circle(star.x, star.y, star.r), with: .color(.white.opacity(star.o * starlight)))
            }
            layer.stroke(Self.horizon, with: .color(Color(red: 56 / 255, green: 56 / 255, blue: 60 / 255)), lineWidth: 1.5)
            let path = OBDemoModel.night.path
            layer.stroke(path, with: .color(Self.dashes), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 10]))
            if a > 0 {
                layer.stroke(path.trimmedPath(from: 0, to: CGFloat(a)), with: .color(.white), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            layer.fill(circle(294, 128, 8), with: .color(Self.dark))
            layer.stroke(circle(294, 128, 8), with: .color(Color(red: 139 / 255, green: 139 / 255, blue: 144 / 255)), lineWidth: 2.5)
            label(layer, bed, x: 42, baseline: 168, size: 12.5, weight: 600, color: Self.grey)
            label(layer, wake, x: 292, baseline: 168, size: 12.5, weight: 600, color: Self.grey)
            label(layer, sleep, x: 167, baseline: 101, size: 27, weight: 750, color: .white, tracking: -0.8)
            label(layer, "of sleep", x: 167, baseline: 119, size: 12.5, weight: 550, color: Self.grey)
        }
    }

    private func streetScene(_ context: GraphicsContext) {
        let opacity = clamp(m * 1.8 - 0.8)
        guard opacity > 0 else { return }
        var scene = context
        scene.opacity = opacity
        scene.drawLayer { layer in
            layer.stroke(Self.grid, with: .color(Color(red: 44 / 255, green: 44 / 255, blue: 47 / 255)), lineWidth: 7)
            let path = OBDemoModel.street.path
            layer.stroke(path, with: .color(Self.dashes), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 10]))
            if b > 0 {
                layer.stroke(path.trimmedPath(from: 0, to: CGFloat(b)), with: .color(.white), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            layer.fill(circle(286, 42, 21), with: .color(.white))
            var pin = layer
            pin.translateBy(x: 274, y: 30)
            for outline in OBIcon.pin.outlines {
                pin.stroke(outline.path, with: .color(OBTone.inkColor), style: StrokeStyle(lineWidth: OBIcon.pin.width, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// Where you are: along the night, hopping over, or along the streets.
    private var place: CGPoint {
        if m <= 0 { return OBDemoModel.night.point(at: a) }
        if m >= 1 { return OBDemoModel.street.point(at: b) }
        let from = OBDemoModel.night.point(at: 1)
        let to = OBDemoModel.street.point(at: 0)
        let t = CGFloat(m)
        let hop = CGFloat(sin(m * 3.1416)) * 46
        return CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t - hop)
    }

    private func you(_ context: GraphicsContext) {
        var me = context
        let spot = place
        me.translateBy(x: spot.x, y: spot.y)

        let glow = (isGripped ? 0.32 : 0.16) * (1 - c)
        me.fill(circle(0, 0, 26 * CGFloat(halo)), with: .color(.white.opacity(glow)))

        let rising = clamp((a - 0.86) / 0.14)
        let rays = rising * (1 - clamp(m * 3))
        if rays > 0 {
            var sun = me
            let scale = CGFloat(0.7 + 0.3 * rising)
            sun.scaleBy(x: scale, y: scale)
            sun.rotate(by: .degrees(a * 60))
            for index in 0..<12 {
                var one = sun
                one.rotate(by: .degrees(Double(index) * 30))
                one.stroke(Self.ray, with: .color(.white.opacity(rays)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
        }

        me.fill(circle(0, 0, CGFloat(15 - 2 * m)), with: .color(.white))

        // The dark disc slides off, and the moon becomes a sun.
        let dawn = CGFloat(clamp((a - 0.62) / 0.38))
        var moon = me
        moon.clip(to: circle(0, 0, 15))
        moon.fill(circle(7 + 24 * dawn, -5 - 15 * dawn, 14), with: .color(Self.dark))

        let dot = clamp(m * 2 - 1) * (1 - n)
        if dot > 0 { me.fill(circle(0, 0, 8), with: .color(OBTone.inkColor.opacity(dot))) }
    }

    private func check(_ context: GraphicsContext) {
        if c > 0 {
            var ring = Path()
            ring.addArc(
                center: CGPoint(x: 286, y: 42), radius: 31,
                startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * c), clockwise: false
            )
            context.stroke(ring, with: .color(.white), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
        }
        if n > 0.02 {
            context.stroke(
                Self.tick.trimmedPath(from: 0, to: CGFloat(n)),
                with: .color(OBTone.inkColor),
                style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    /// Centred text on a baseline, as the drawing places it.
    private func label(
        _ context: GraphicsContext,
        _ string: String,
        x: CGFloat,
        baseline: CGFloat,
        size: CGFloat,
        weight: CGFloat,
        color: Color,
        tracking: CGFloat = 0
    ) {
        let text: Text = Text(string)
            .font(.ob(size, weight))
            .monospacedDigit()
            .tracking(tracking)
            .foregroundStyle(color)
        let resolved = context.resolve(text)
        let box = resolved.measure(in: CGSize(width: 1000, height: 1000))
        let top = baseline - resolved.firstBaseline(in: box)
        context.draw(resolved, in: CGRect(x: x - box.width / 2, y: top, width: box.width, height: box.height))
    }
}
