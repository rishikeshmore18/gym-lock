import SwiftUI

/// How many gym days they miss: a dial turned with the finger, 1 to 6.
struct OBMissedPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var driver = OBDriver(0.6)
    @State private var notches = OBNotches(step: 0.25, bigEvery: 4)
    /// The number on screen. 0 until the first frame.
    @State private var shown = 0
    /// Where the dial's turn is measured from.
    @State private var baseAngle: Double = 0
    @State private var isTouched = false
    @State private var isDragging = false
    @State private var lastAngle: Double = 0
    @State private var raw: Double = 0
    @State private var isPastEdge = false
    /// The day the ghost finger started from.
    @State private var coachStart = 2
    @State private var hintOpacity: Double = 1

    /// Degrees of turn for one day.
    private static let step: Double = 51.43

    var body: some View {
        OBPageBody {
            OBHeadline("How many gym days do you miss in a normal week?", item: 0)
            gap
            gap
            ring
                .padding(.top, m.r(1.6))
                .padding(.bottom, m.r(1))
            gap
            gap
            OBParagraph("Turn the dial with your finger.", item: 3, alignment: .center)
                .opacity(hintOpacity)
            gap
        }
        .onAppear { arrive() }
        .onDisappear { driver.onFrame = nil }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { driver.stop() }
        }
        .task {
            await flow.coach(
                "dial", after: 1.5, every: 1.15,
                isWanted: { !isTouched && flow.page == .miss },
                move: { turn in Task { await show(turn) } }
            )
        }
    }

    private var gap: some View { Spacer(minLength: 0) }

    private var ring: some View {
        VStack(spacing: m.r(0.4)) {
            Text("\(max(shown, 1))")
                .font(.ob(m.r(9.6), 750))
                .tracking(-0.05 * m.r(9.6))
                .monospacedDigit()
                .foregroundStyle(tone.text)
                .frame(height: m.r(9.6))
                .obItem(1)
            Text(shown <= 1 ? "day a week" : "days a week")
                .font(.ob(m.r(1.6), 400))
                .foregroundStyle(tone.secondary)
                .obItem(2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: m.r(27))
        .contentShape(.rect)
        .gesture(turning)
        .obAnchor(.missRing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gym days missed in a week")
        .accessibilityValue("\(max(shown, 1))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(1)
            case .decrement: adjust(-1)
            @unknown default: break
            }
        }
    }

    // MARK: The value

    private func arrive() {
        baseAngle = (flow.dial[.angle] / 360).rounded() * 360
        coachStart = flow.answers.missedDays
        driver.isCalm = calm
        driver.onFrame = { value in apply(value) }
        driver.set(0.6)
        driver.spring(to: Double(flow.answers.missedDays), 0.8, 0.7, delay: 0.26)
    }

    private func apply(_ value: Double) {
        guard flow.page == .miss, !layer.isLeaving else { return }
        flow.dial.set(.fill, value / 7)
        flow.dial.spring([.angle: baseAngle + value * Self.step], 0.12, 1)
        notches.move(to: value, isAudible: isDragging)
        let day = min(max(Int(value.rounded()), 1), 6)
        if day != shown {
            // Under the finger the notches already speak.
            if shown != 0, !isDragging { OBFeedback.tap() }
            shown = day
            // The arrival sweep is not an answer.
            if isTouched { flow.answers.missedDays = day }
        }
        if !isTouched, flow.finger != nil { point(at: value) }
    }

    private func adjust(_ by: Int) {
        own()
        let next = min(max(Int(driver.target.rounded()) + by, 1), 6)
        flow.answers.missedDays = next
        driver.spring(to: Double(next), 0.36, 0.6)
    }

    /// The first touch ends the showing.
    private func own() {
        guard !isTouched else { return }
        isTouched = true
        flow.teach("dial")
        flow.finger = nil
    }

    // MARK: Turning

    private var turning: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(OBStageSpace.name))
            .onChanged { value in turn(value.location) }
            .onEnded { _ in letGo() }
    }

    private func turn(_ location: CGPoint) {
        guard let frame = flow.anchors[.missRing] else { return }
        let angle = atan2(Double(location.y - frame.midY), Double(location.x - frame.midX)) * 180 / Double.pi
        if !isDragging {
            own()
            driver.stop()
            isDragging = true
            isPastEdge = false
            lastAngle = angle
            raw = driver.value
            notches.reset()
            notches.move(to: raw, isAudible: false)
            OBFeedback.grab()
            return
        }
        var change = angle - lastAngle
        change -= (change / 360).rounded() * 360
        lastAngle = angle
        raw += change / Self.step

        var value = raw
        if raw < 1 {
            value = 1 - (1 - 1 / ((1 - raw) * 0.55 + 1)) * 0.6
        } else if raw > 6 {
            value = 6 + (1 - 1 / ((raw - 6) * 0.55 + 1)) * 0.6
        }
        let isOver = raw < 1 || raw > 6
        if isOver, !isPastEdge { OBFeedback.boundary() }
        isPastEdge = isOver
        driver.set(value)
    }

    private func letGo() {
        guard isDragging else { return }
        isDragging = false
        driver.spring(to: Double(max(shown, 1)), 0.36, 0.6)
        OBFeedback.release()
    }

    // MARK: Showing how

    private var isStillWanted: Bool { !isTouched && flow.page == .miss && !layer.isLeaving }

    /// The ghost finger's place on the ring for a value.
    private func point(at value: Double) {
        guard let frame = flow.anchors[.missRing] else { return }
        let radius = Double(frame.height / 2 - m.r(0.2))
        let angle = (-58 + (value - Double(coachStart)) * Self.step) * Double.pi / 180
        flow.finger = OBFinger(point: CGPoint(
            x: frame.midX + CGFloat(radius * cos(angle)),
            y: frame.midY + CGFloat(radius * sin(angle))
        ))
    }

    /// Two small moves: out and back.
    private func show(_ turn: Int) async {
        if calm {
            await flash()
            return
        }
        coachStart = max(shown, 1)
        let start = Double(coachStart)
        let out = start + (coachStart < 6 ? 0.44 : -0.44)
        point(at: start)
        if turn == 0 {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard isStillWanted else { return }
        OBFeedback.soft()
        driver.spring(to: out, 0.5, 0.9)
        try? await Task.sleep(for: .milliseconds(480))
        guard isStillWanted else { return }
        driver.spring(to: start, 0.48, 0.8)
        guard turn > 0 else { return }
        try? await Task.sleep(for: .milliseconds(470))
        if isStillWanted { flow.finger = nil }
    }

    private func flash() async {
        withAnimation(.ob(0.2)) { hintOpacity = 0.3 }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(.ob(0.3)) { hintOpacity = 1 }
    }
}
