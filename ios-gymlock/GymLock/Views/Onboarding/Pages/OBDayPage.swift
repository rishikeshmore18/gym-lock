import Observation
import SwiftUI

/// "Same day. Two endings.": one line leaves bedtime, and splits. The ticks
/// between are the difference.
struct OBDayPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var day = OBDayModel()
    @State private var width: CGFloat = 0
    @GestureState private var isTouching = false

    var body: some View {
        OBPageBody {
            OBHeadline("Same day.\nTwo endings.", item: 0)
            graph
                .padding(.top, m.r(1.6))
                .obItem(1)
            captions
                .padding(.top, m.r(1.6))
                .padding(.bottom, m.r(1.2))
                .obItem(2)
        }
        .onAppear {
            day.configure(flow: flow, layer: layer, calm: calm)
            day.start()
        }
        .onDisappear { day.stop() }
    }

    private var rows: [OBDayRow] {
        let answers = flow.answers
        let excuse = answers.barrier?.excuse ?? "“I’ll go tomorrow.”"
        return [
            OBDayRow(time: OnboardingAnswers.clock(answers.bed), alone: "You scroll in bed.", locked: "Your apps rest. So do you."),
            OBDayRow(time: OnboardingAnswers.clock(answers.wake), alone: "You hit snooze.", locked: "The alarm gets you up."),
            OBDayRow(time: OnboardingAnswers.clock(answers.gym), alone: excuse, locked: flow.system.waitingText + "."),
            OBDayRow(time: OnboardingAnswers.clock(answers.gym + answers.session), alone: "Another day missed.", locked: "You showed up. Today counts."),
        ]
    }

    private var spoken: String {
        let all = rows
        guard all.indices.contains(day.index) else { return "" }
        let row = all[day.index]
        return "\(row.time). With GymLock: \(row.locked) On your own: \(row.alone)"
    }

    // MARK: The graph

    private var graph: some View {
        OBDayGraph(day: day, times: rows.map(\.time))
            .frame(maxWidth: .infinity, minHeight: m.r(20), maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(.rect)
            .gesture(drag)
            .onChange(of: isTouching) { _, isDown in
                if !isDown { day.lift() }
            }
            .accessibilityElement()
            .accessibilityLabel("Your day, two ways")
            .accessibilityValue(spoken)
            .accessibilityAdjustableAction { direction in
                day.step(by: direction == .increment ? 1 : -1)
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                guard !layer.isLeaving, width > 0 else { return }
                day.drag(to: Double(value.location.x / width), moved: abs(value.translation.width) >= m.px(8))
            }
            .onEnded { _ in day.lift() }
    }

    // MARK: The three lines

    private var captions: some View {
        let all = rows
        let row: OBDayRow? = all.indices.contains(day.index) ? all[day.index] : nil
        return ZStack(alignment: .topLeading) {
            Color.clear
            OBDaySwap(text: row?.time ?? "", size: 1.45, weight: 400, lineHeight: 1.42, color: tone.secondary)
                .offset(y: m.r(1.3))
            OBDaySwap(text: row?.locked ?? "", size: 2.35, weight: 700, lineHeight: 1.25, tracking: -0.022, color: tone.text)
                .offset(y: m.r(3.7))
            OBDaySwap(text: row?.alone ?? "", size: 1.8, weight: 500, lineHeight: 1.3, color: .white.opacity(0.55))
                .offset(y: m.r(7.2))
        }
        .frame(height: m.r(10.6))
        .overlay(alignment: .top) { tone.hairline.frame(height: 1) }
        .accessibilityHidden(true)
    }
}

private struct OBDayRow {
    let time: String
    let alone: String
    let locked: String
}

private struct OBDaySwap: View {
    let text: String
    let size: CGFloat
    let weight: CGFloat
    let lineHeight: CGFloat
    var tracking: CGFloat = 0
    let color: Color

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    private var swap: AnyTransition {
        guard !calm else { return .opacity }
        return .asymmetric(
            insertion: AnyTransition.offset(y: m.px(16)).combined(with: .opacity).animation(.ob(0.55, delay: 0.11)),
            removal: AnyTransition.offset(y: m.px(-12)).combined(with: .opacity).animation(.ob(0.3))
        )
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
            if !text.isEmpty {
                Text(text)
                    .font(.ob(m.r(size), weight))
                    .tracking(tracking * m.r(size))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .id(text)
                    .transition(swap)
            }
        }
        .frame(height: m.r(size * lineHeight))
        .animation(.ob(0.55), value: text)
    }
}

/// Where the line is, which moments were seen, and who is moving it.
@Observable
@MainActor
private final class OBDayModel {
    /// Where the four moments sit, as shares of the graph's width.
    nonisolated static let events: [Double] = [0.085, 0.36, 0.63, 0.892]

    /// The moment being told, -1 before the first.
    private(set) var index = -1
    let line = OBDriver(0)
    let pops: [OBDriver] = [OBDriver(0), OBDriver(0), OBDriver(0), OBDriver(0)]

    @ObservationIgnored private var seen: Set<Int> = []
    @ObservationIgnored private var auto = true
    @ObservationIgnored private var player: Task<Void, Never>?
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var hasMoved = false
    @ObservationIgnored private var notches = OBNotches(step: 0.04, bigEvery: 1000)
    @ObservationIgnored private weak var flow: OBFlow?
    @ObservationIgnored private weak var layer: OBLayer?
    @ObservationIgnored private var isCalm = false

    func configure(flow: OBFlow, layer: OBLayer, calm: Bool) {
        self.flow = flow
        self.layer = layer
        isCalm = calm
        line.isCalm = calm
        pops.forEach { $0.isCalm = calm }
    }

    private var isOn: Bool { layer?.isLeaving == false }

    func start() { play(after: 0.7) }

    func stop() {
        player?.cancel()
        line.stop()
        pops.forEach { $0.stop() }
    }

    private func play(after first: Double) {
        player?.cancel()
        auto = true
        player = Task { [weak self] in
            try? await Task.sleep(for: .seconds(first))
            while !Task.isCancelled {
                guard let self, auto, isOn, index < 3 else { return }
                move(to: index + 1)
                try? await Task.sleep(for: .seconds(isCalm ? 1.5 : 1.85))
            }
        }
    }

    private func halt() {
        auto = false
        player?.cancel()
    }

    /// Sends the line to a moment, and tells it when the line is nearly there.
    private func move(to k: Int) {
        if isCalm {
            line.set(Self.events[k])
            see(k)
            return
        }
        line.spring(to: Self.events[k], 0.95)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(430))
            guard let self, isOn else { return }
            see(k)
        }
    }

    private func see(_ k: Int) {
        guard k != index else { return }
        index = k
        for j in 0...k where !seen.contains(j) {
            seen.insert(j)
            pops[j].set(0)
            pops[j].spring(to: 1, j == 3 ? 0.5 : 0.36, 0.55, delay: j == 3 ? 0.12 : 0)
        }
        guard k == 3 else {
            OBFeedback.select()
            return
        }
        OBFeedback.success()
        Task { [weak self] in
            guard let calm = self?.isCalm else { return }
            try? await Task.sleep(for: .seconds(calm ? 0.3 : 0.9))
            guard let self, isOn else { return }
            flow?.ready(.day)
        }
    }

    // MARK: The finger

    func drag(to share: Double, moved: Bool) {
        if !isHeld {
            isHeld = true
            hasMoved = false
            halt()
            notches.reset()
            notches.move(to: line.value)
        }
        guard hasMoved || moved else { return }
        hasMoved = true
        let position = min(min(1, max(0, share)), Self.events[3])
        line.spring(to: position, 0.1)
        notches.move(to: position)
        if let k = Self.events.lastIndex(where: { position >= $0 - 0.03 }) { see(k) }
    }

    /// A tap goes on to the next moment, a drag settles on the closest one.
    func lift() {
        guard isHeld else { return }
        isHeld = false
        guard isOn else { return }
        if !hasMoved {
            move(to: index >= 3 ? 0 : index + 1)
        } else {
            var best = 0
            for j in Self.events.indices where abs(Self.events[j] - line.value) < abs(Self.events[best] - line.value) {
                best = j
            }
            move(to: best)
        }
        if index < 3, !seen.contains(3) { play(after: 2.6) }
    }

    func step(by amount: Int) {
        halt()
        move(to: min(3, max(0, index + amount)))
    }
}

/// Reads the moving numbers, so only the drawing is redone on each frame.
private struct OBDayGraph: View {
    let day: OBDayModel
    let times: [String]

    @Environment(\.ob) private var m

    var body: some View {
        let painter = OBDayPainter(
            z: m.unit,
            position: CGFloat(min(1, max(0, day.line.value))),
            pops: day.pops.map { CGFloat($0.value) },
            index: day.index,
            times: times
        )
        Canvas { context, size in
            painter.draw(&context, size)
        }
        .accessibilityHidden(true)
    }
}

/// The drawing, as the prototype's canvas. `z` is one unit in points.
private struct OBDayPainter {
    let z: CGFloat
    let position: CGFloat
    let pops: [CGFloat]
    let index: Int
    let times: [String]

    private static let events: [CGFloat] = OBDayModel.events.map { CGFloat($0) }
    private static let grey = Color(obHex: 0x77777C)

    private static let lockedIcons: [Path] = [
        "M19.500 14.500A8 8 0 0 1 9.500 4.500a8 8 0 1 0 10 10z",
        "M12 5.700a7.300 7.300 0 1 0 0 14.600 7.300 7.300 0 0 0 0-14.600zM12 9v4l2.500 1.700M4 6.500 6.800 4M20 6.500 17.200 4",
        "M7.500 10.500h9a2.500 2.500 0 0 1 2.500 2.500v5a2.500 2.500 0 0 1-2.500 2.500h-9A2.500 2.500 0 0 1 5 18v-5a2.500 2.500 0 0 1 2.500-2.500zM8 10.500V8a4 4 0 0 1 8 0v2.500",
        "m5 12.500 4.600 4.600L19.500 7",
    ].map { OBSVGPath.path($0) }

    private static let aloneIcons: [Path] = [
        "M9.500 2.800h5A2.500 2.500 0 0 1 17 5.300v13.400a2.500 2.500 0 0 1-2.500 2.500h-5A2.500 2.500 0 0 1 7 18.700V5.300a2.500 2.500 0 0 1 2.500-2.500zM11 18h2",
        "M4 12h7l-7 8h7M13.500 4h6.500l-6.500 7.500H20",
        "M3 18.500V6M3 15.500h18v3M21 15.500v-2.500a3 3 0 0 0-3-3h-7v5.500M7 9.700a1.800 1.800 0 1 0 0 3.600 1.800 1.800 0 0 0 0-3.600z",
        "M6.500 6.500l11 11M17.500 6.500l-11 11",
    ].map { OBSVGPath.path($0) }

    /// One prototype pixel.
    private var px: CGFloat { z / 10 }

    private func white(_ opacity: CGFloat) -> Color { .white.opacity(Double(opacity)) }

    private func spread(_ t: CGFloat) -> CGFloat {
        let start = Self.events[0] * 0.5
        let k = min(1, max(0, (t - start) / (1 - start)))
        return 0.2 * k + 0.8 * pow(k, 1.75)
    }

    private struct Frame {
        let size: CGSize
        let mid: CGFloat
        let half: CGFloat
        let top: CGFloat
        let bottom: CGFloat
    }

    private func upper(_ t: CGFloat, _ f: Frame) -> CGFloat { f.mid - f.half * spread(t) / spread(Self.events[3]) }
    private func lower(_ t: CGFloat, _ f: Frame) -> CGFloat { f.mid + f.half * spread(t) / spread(Self.events[3]) }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func segment(_ from: CGPoint, _ to: CGPoint) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        return path
    }

    func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let top = 3.9 * z
        let bottom = size.height - 5.2 * z
        let frame = Frame(size: size, mid: (top + bottom) / 2, half: (bottom - top) / 2, top: top, bottom: bottom)
        drawTicks(context, frame)
        drawLines(context, frame)
        drawHead(context, frame)
        drawLabels(context, frame)
        for k in 0..<4 { drawMoment(context, frame, k) }
    }

    private func drawTicks(_ context: GraphicsContext, _ f: Frame) {
        let count = 62
        for k in 0...count {
            let t = CGFloat(k) / CGFloat(count) * Self.events[3]
            if t < Self.events[0] { continue }
            let y0 = upper(t, f) + z * 0.55
            let y1 = lower(t, f) - z * 0.55
            if y1 - y0 < 2 * px { continue }
            let near = min(1, max(0, 1 - abs(t - position) * 9))
            let isLit = t <= position
            let first: CGFloat = isLit ? 0.44 + near * 0.5 : 0.075
            let second: CGFloat = isLit ? 0.05 : 0.03
            let x = t * f.size.width
            context.stroke(
                segment(CGPoint(x: x, y: y0), CGPoint(x: x, y: y1)),
                with: .linearGradient(
                    Gradient(colors: [white(first), white(second)]),
                    startPoint: CGPoint(x: x, y: y0),
                    endPoint: CGPoint(x: x, y: y1)
                ),
                style: StrokeStyle(lineWidth: (k % 8 == 0 ? 2 : 1.3) * px, lineCap: .round)
            )
        }
    }

    private func curve(_ f: Frame, to end: CGFloat, isUpper: Bool) -> Path {
        var path = Path()
        for k in 0...90 {
            let t = end * CGFloat(k) / 90
            let point = CGPoint(x: t * f.size.width, y: isUpper ? upper(t, f) : lower(t, f))
            if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func rounded(_ width: CGFloat, dash: [CGFloat] = []) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
    }

    private func drawLines(_ context: GraphicsContext, _ f: Frame) {
        let end = Self.events[3]
        let dash: [CGFloat] = [px, 8 * px]
        context.stroke(curve(f, to: end, isUpper: true), with: .color(white(0.3)), style: rounded(2 * px, dash: dash))
        context.stroke(curve(f, to: end, isUpper: false), with: .color(white(0.22)), style: rounded(2 * px, dash: dash))
        guard position > 0.002 else { return }
        let lit = min(position, end)
        context.stroke(curve(f, to: lit, isUpper: false), with: .color(Self.grey), style: rounded(0.42 * z))
        context.stroke(curve(f, to: lit, isUpper: true), with: .color(white(0.1)), style: rounded(1.7 * z))
        context.stroke(curve(f, to: lit, isUpper: true), with: .color(.white), style: rounded(0.6 * z))
    }

    private func drawHead(_ context: GraphicsContext, _ f: Frame) {
        let x = position * f.size.width
        let y = upper(position, f)
        if position < Self.events[3] - 0.01, position > 0.004 {
            context.fill(circle(CGPoint(x: x, y: y), z * 1.15), with: .color(white(0.2)))
            context.fill(circle(CGPoint(x: x, y: y), z * 0.6), with: .color(.white))
            context.fill(circle(CGPoint(x: x, y: lower(position, f)), z * 0.45), with: .color(Self.grey))
        }
        if position < Self.events[3] - 0.02 {
            let from = CGPoint(x: x, y: min(y, f.mid) + z * 1.6)
            context.stroke(segment(from, CGPoint(x: x, y: f.bottom + z * 1.7)), with: .color(white(0.26)), style: rounded(px))
        }
    }

    private func drawLabels(_ context: GraphicsContext, _ f: Frame) {
        let x = Self.events[3] * f.size.width - 4 * z
        let locked = Text(verbatim: "With GymLock").font(.ob(1.5 * z, 650)).foregroundStyle(Color.white)
        context.draw(locked, at: CGPoint(x: x, y: f.top), anchor: .trailing)
        let alone = Text(verbatim: "On your own").font(.ob(1.5 * z, 650)).foregroundStyle(white(0.58))
        context.draw(alone, at: CGPoint(x: x, y: f.bottom), anchor: .trailing)
    }

    /// The two discs of one moment, and its time under the graph.
    private func drawMoment(_ context: GraphicsContext, _ f: Frame, _ k: Int) {
        let e = Self.events[k]
        let s = pops.indices.contains(k) ? pops[k] : 0
        let isLast = k == 3
        if s >= 0.02 {
            for isUpper in [false, true] {
                let x = e * f.size.width
                var y = isUpper ? upper(e, f) : lower(e, f)
                if k == 0 { y += isUpper ? -1.75 * z : 1.75 * z }
                let size: CGFloat = isLast ? (isUpper ? 2.35 : 1.7) : 1.42
                let radius = size * z * s
                let center = CGPoint(x: x, y: y)
                if isUpper, isLast {
                    context.fill(circle(center, radius * 1.5), with: .color(white(0.12 * min(1, max(0, s)))))
                }
                context.fill(circle(center, radius), with: .color(isUpper ? .white : Color(obHex: 0x242427)))
                if !isUpper {
                    context.stroke(circle(center, radius), with: .color(Self.grey), style: rounded(1.5 * px))
                }
                var icon = context
                icon.translateBy(x: x, y: y)
                let q = radius * 1.28 / 24
                icon.scaleBy(x: q, y: q)
                icon.translateBy(x: -12, y: -12)
                icon.stroke(
                    isUpper ? Self.lockedIcons[k] : Self.aloneIcons[k],
                    with: .color(Color(obHex: isUpper ? 0x121213 : 0xB5B5BA)),
                    style: rounded(isLast && isUpper ? 3 : 2.3)
                )
            }
        }
        guard times.indices.contains(k) else { return }
        let time = Text(verbatim: times[k])
            .font(.ob(1.25 * z, k == index ? 650 : 500))
            .foregroundStyle(k == index ? Color.white : white(0.5))
        context.draw(
            time,
            at: CGPoint(x: k == 0 ? 0 : e * f.size.width, y: f.size.height - z * 0.9),
            anchor: k == 0 ? .leading : .center
        )
    }
}
